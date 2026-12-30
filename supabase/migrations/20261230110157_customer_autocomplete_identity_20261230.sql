-- Customer autocomplete identity and duplicate-name resolution.
-- Additive schema/RPC migration: no customer or invoice rows are rewritten.
-- The existing advisory-lock trigger remains the race-safe uniqueness guard so
-- historical duplicate rows can be preserved without a destructive dedupe.

create or replace function public.customer_name_key(p_name text)
returns text
language sql immutable
set search_path = public, pg_temp
as $function$
  select lower(regexp_replace(
    regexp_replace(
      translate(
        regexp_replace(coalesce(p_name, ''), '[ـً-ْٰ]', '', 'g'),
        'أإآٱ', 'اااا'
      ),
      '^\s+|\s+$', '', 'g'
    ),
    '\s+', ' ', 'g'
  ));
$function$;

revoke all on function public.customer_name_key(text) from public, anon;
grant execute on function public.customer_name_key(text) to authenticated;

-- Every direct customer write and every RPC insert/update passes through this
-- trigger. The lock is taken before the duplicate check, so two concurrent
-- inserts cannot both pass a check-then-insert race. Existing duplicate rows
-- may keep their normalized name while their non-name fields are edited.
create or replace function public.guard_customer_name()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_key text := public.customer_name_key(new.name);
begin
  if v_key = '' then
    raise exception 'اسم الزبون مطلوب' using errcode = '23514';
  end if;

  if tg_op = 'UPDATE'
     and new.store_id is not distinct from old.store_id
     and v_key = public.customer_name_key(old.name) then
    return new;
  end if;

  perform pg_advisory_xact_lock(
    hashtext('representative_customer_name')::bigint
  );
  if exists (
    select 1
    from public.customers c
    where c.store_id is not distinct from new.store_id
      and c.id <> new.id
      and public.customer_name_key(c.name) = v_key
  ) then
    raise exception 'الاسم موجود' using errcode = '23505';
  end if;
  return new;
end;
$function$;

-- Read-only lookup used by the invoice form. It returns all matches, including
-- historical duplicates; it never chooses one for the user.
create or replace function public.find_customers_by_name(p_name text)
returns setof public.customers
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
begin
  if v_uid is null or v_store is null then
    raise exception 'حساب غير نشط أو غير مرتبط بمتجر' using errcode = '42501';
  end if;
  select * into v_profile
  from public.profiles
  where id = v_uid and is_active = true and deleted_at is null;
  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
  if v_profile.role <> 'main'
     and not (
       coalesce((v_profile.permissions ->> 'can_view_customers')::boolean, false)
       or coalesce((v_profile.permissions ->> 'can_create_order')::boolean, false)
       or coalesce((v_profile.permissions ->> 'can_edit_customers')::boolean, false)
       or coalesce((v_profile.permissions ->> 'can_delete_customers')::boolean, false)
       or coalesce((v_profile.permissions ->> 'can_edit_orders')::boolean, false)
     ) then
    raise exception 'لا تملك صلاحية عرض الزبائن' using errcode = '42501';
  end if;
  if public.customer_name_key(p_name) = '' then
    return;
  end if;

  return query
    select c.*
    from public.customers c
    where c.store_id = v_store
      and public.customer_name_key(c.name) = public.customer_name_key(p_name)
    order by c.created_at, c.id;
end;
$function$;

revoke all on function public.find_customers_by_name(text) from public, anon;
grant execute on function public.find_customers_by_name(text) to authenticated;

-- Versioned order creation accepts an optional customer UUID. The selected
-- UUID is authoritative; a null UUID means new input and must create a linked
-- customer, never a temporary/null-customer invoice.
create or replace function public.create_order_v2(
  p_customer_name text,
  p_customer_phone text default '',
  p_customer_location text default '',
  p_notes text default '',
  p_items jsonb default '[]'::jsonb,
  p_customer_id uuid default null
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
  v_customer public.customers%rowtype;
  v_customer_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_total numeric := 0;
  v_item jsonb;
  v_product public.products%rowtype;
  v_product_id uuid;
  v_qty_numeric numeric;
  v_qty integer;
  v_subtotal numeric;
  v_phone text := coalesce(btrim(p_customer_phone), '');
  v_location text := coalesce(btrim(p_customer_location), '');
  v_name text := coalesce(btrim(p_customer_name), '');
begin
  if v_uid is null or v_store is null then
    raise exception 'حساب غير نشط أو غير مرتبط بمتجر' using errcode = '42501';
  end if;
  select * into v_profile
  from public.profiles
  where id = v_uid and is_active = true and deleted_at is null;
  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
  if v_profile.role <> 'main'
     and not coalesce((v_profile.permissions ->> 'can_create_order')::boolean, false) then
    raise exception 'لا تملك صلاحية إنشاء الفواتير' using errcode = '42501';
  end if;
  if v_name = '' or char_length(v_name) > 200 then
    raise exception 'اسم الزبون مطلوب ولا يزيد عن 200 حرف';
  end if;
  if char_length(v_phone) > 50 or char_length(v_location) > 500
     or char_length(coalesce(p_notes, '')) > 2000 then
    raise exception 'أحد حقول الزبون أو الملاحظات طويل جداً';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 200 then
    raise exception 'أضف من مادة واحدة إلى 200 مادة';
  end if;

  if p_customer_id is not null then
    -- The selected customer is authoritative, including when two historical
    -- rows happen to have the same name. UUID and current store are mandatory.
    select * into v_customer
    from public.customers
    where id = p_customer_id and store_id = v_store
    for update;
    if not found then
      raise exception 'الزبون غير موجود في هذا المتجر' using errcode = '42501';
    end if;
    v_customer_id := v_customer.id;
    v_name := v_customer.name;
    v_phone := coalesce(v_customer.phone, '');
    v_location := coalesce(v_customer.location, '');
  else
    -- Serialize the read/check/insert sequence as well as the row trigger.
    -- The trigger is still required for direct API writes and other RPCs.
    perform pg_advisory_xact_lock(
      hashtext('representative_customer_name')::bigint
    );
    if exists (
      select 1 from public.customers
      where store_id = v_store
        and public.customer_name_key(name) = public.customer_name_key(v_name)
    ) then
      raise exception 'الاسم موجود' using errcode = '23505';
    end if;
    insert into public.customers
      (name, phone, location, notes, created_by, store_id)
    values (v_name, v_phone, v_location, '', v_uid, v_store)
    returning id into v_customer_id;
  end if;

  insert into public.orders
    (customer_id, customer_name, customer_phone, customer_location,
     created_by, created_by_name, status, total, notes, store_id)
  values
    (v_customer_id, v_name, v_phone, v_location, v_uid,
     coalesce(v_profile.display_name, 'موظف'), 'pending', 0,
     coalesce(p_notes, ''), v_store)
  returning id, order_number into v_order_id, v_order_number;

  for v_item in select * from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'بيانات مادة غير صالحة';
    end if;
    begin
      v_product_id := nullif(v_item ->> 'product_id', '')::uuid;
      v_qty_numeric := (v_item ->> 'quantity')::numeric;
    exception when others then
      raise exception 'معرّف المادة أو الكمية غير صالح';
    end;
    if v_product_id is null or v_qty_numeric is null
       or v_qty_numeric <= 0 or v_qty_numeric > 1000000
       or trunc(v_qty_numeric) <> v_qty_numeric then
      raise exception 'بيانات مادة أو كمية غير صالحة';
    end if;
    v_qty := v_qty_numeric::integer;

    select * into v_product
    from public.products
    where id = v_product_id and is_active = true and store_id = v_store
    limit 1
    for update;
    if not found then
      raise exception 'المادة غير متاحة في هذا المتجر';
    end if;
    if v_product.stock < v_qty then
      raise exception 'المخزون غير كافٍ للمادة: %', v_product.name;
    end if;

    v_subtotal := v_product.price * v_qty;
    insert into public.order_items
      (order_id, product_id, product_name, quantity, unit_price, subtotal, store_id)
    values
      (v_order_id, v_product.id, v_product.name, v_qty,
       v_product.price, v_subtotal, v_store);
    update public.products set stock = stock - v_qty where id = v_product.id;
    v_total := v_total + v_subtotal;
  end loop;

  update public.orders set total = v_total where id = v_order_id;
  insert into public.notifications
    (user_id, order_id, store_id, title, body, type)
  values
    (v_store, v_order_id, v_store,
     'فاتورة جديدة #' || v_order_number,
     'الزبون: ' || v_name ||
       ' | المبلغ: ' || trim(to_char(v_total, 'FM999999999990.00')) ||
       ' | بواسطة: ' || coalesce(v_profile.display_name, 'موظف'),
     'order');
  return v_order_id;
end;
$function$;

-- Edit invoice details/items without ever clearing an existing customer link
-- through a null fallback. An unchanged linked name keeps its UUID and master
-- details. Changed/new input is checked and inserted as a new customer; an
-- explicitly supplied UUID remains authoritative and is store-checked.
create or replace function public.update_order(
  p_order_id uuid,
  p_customer_name text,
  p_customer_phone text default '',
  p_customer_location text default '',
  p_notes text default '',
  p_items jsonb default '[]'::jsonb,
  p_customer_id uuid default null
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
  v_order public.orders%rowtype;
  v_customer public.customers%rowtype;
  v_customer_id uuid;
  v_name text;
  v_phone text;
  v_location text;
  v_old_item_ids uuid[];
  v_total numeric := 0;
  v_item jsonb;
  v_product public.products%rowtype;
  v_product_id uuid;
  v_qty_numeric numeric;
  v_qty integer;
  v_subtotal numeric;
begin
  if v_uid is null or v_store is null then
    raise exception 'حساب غير نشط أو غير مرتبط بمتجر' using errcode = '42501';
  end if;
  select * into v_profile
  from public.profiles
  where id = v_uid and is_active = true and deleted_at is null;
  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
  if v_profile.role <> 'main'
     and not coalesce((v_profile.permissions ->> 'can_edit_orders')::boolean, false) then
    raise exception 'لا تملك صلاحية تعديل الفواتير' using errcode = '42501';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and store_id = v_store
  for update;
  if not found then
    raise exception 'الفاتورة غير موجودة في هذا المتجر' using errcode = '42501';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 200 then
    raise exception 'أضف من مادة واحدة إلى 200 مادة';
  end if;

  v_customer_id := null;
  v_name := coalesce(btrim(p_customer_name), '');
  v_phone := coalesce(btrim(p_customer_phone), '');
  v_location := coalesce(btrim(p_customer_location), '');

  if p_customer_id is not null then
    select * into v_customer
    from public.customers
    where id = p_customer_id and store_id = v_store
    for update;
    if not found then
      raise exception 'الزبون غير موجود في هذا المتجر' using errcode = '42501';
    end if;
    v_customer_id := v_customer.id;
    v_name := v_customer.name;
    v_phone := coalesce(v_customer.phone, '');
    v_location := coalesce(v_customer.location, '');
  else
    -- Validate manual input before any new customer insert. The final checks
    -- below still validate authoritative master data for explicit UUID edits.
    if v_name = '' or char_length(v_name) > 200 then
      raise exception 'اسم الزبون مطلوب ولا يزيد عن 200 حرف';
    end if;
    if char_length(v_phone) > 50 or char_length(v_location) > 500
       or char_length(coalesce(p_notes, '')) > 2000 then
      raise exception 'أحد حقول الزبون أو الملاحظات طويل جداً';
    end if;

    -- Preserve an already-linked identity only when the trimmed name is
    -- unchanged. A variant with the same normalized key is not silently
    -- accepted: it must be explicitly resolved as an existing customer or a
    -- genuinely different name.
    if v_order.customer_id is not null then
      select * into v_customer
      from public.customers
      where id = v_order.customer_id and store_id = v_store
      for update;
      if not found then
        raise exception 'الزبون غير موجود في هذا المتجر' using errcode = '42501';
      end if;
      if v_name = btrim(v_customer.name) then
        v_customer_id := v_customer.id;
        v_name := v_customer.name;
        v_phone := coalesce(v_customer.phone, '');
        v_location := coalesce(v_customer.location, '');
      end if;
    end if;

    if v_customer_id is null then
      -- New input, including an edit of a legacy unlinked invoice. Never leave
      -- the invoice with a null customer after this path.
      perform pg_advisory_xact_lock(
        hashtext('representative_customer_name')::bigint
      );
      if exists (
        select 1 from public.customers c
        where c.store_id = v_store
          and public.customer_name_key(c.name) = public.customer_name_key(v_name)
      ) then
        raise exception 'الاسم موجود' using errcode = '23505';
      end if;
      insert into public.customers
        (name, phone, location, notes, created_by, store_id)
      values (v_name, v_phone, v_location, '', v_uid, v_store)
      returning id into v_customer_id;
    end if;
  end if;

  if v_name = '' or char_length(v_name) > 200 then
    raise exception 'اسم الزبون مطلوب ولا يزيد عن 200 حرف';
  end if;
  if char_length(v_phone) > 50 or char_length(v_location) > 500
     or char_length(coalesce(p_notes, '')) > 2000 then
    raise exception 'أحد حقول الزبون أو الملاحظات طويل جداً';
  end if;

  select coalesce(array_agg(id), '{}'::uuid[])
  into v_old_item_ids
  from public.order_items
  where order_id = p_order_id;

  perform public.restore_order_stock(p_order_id);

  for v_item in select * from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'بيانات مادة غير صالحة';
    end if;
    begin
      v_product_id := nullif(v_item ->> 'product_id', '')::uuid;
      v_qty_numeric := (v_item ->> 'quantity')::numeric;
    exception when others then
      raise exception 'معرّف المادة أو الكمية غير صالح';
    end;
    if v_product_id is null or v_qty_numeric is null
       or v_qty_numeric <= 0 or v_qty_numeric > 1000000
       or trunc(v_qty_numeric) <> v_qty_numeric then
      raise exception 'بيانات مادة أو كمية غير صالحة';
    end if;
    v_qty := v_qty_numeric::integer;

    select * into v_product
    from public.products
    where id = v_product_id and store_id = v_store
    limit 1
    for update;
    if not found then
      raise exception 'المادة غير متاحة في هذا المتجر';
    end if;
    -- An inactive product already present on this invoice may be retained;
    -- introducing a different inactive product is not allowed.
    if not v_product.is_active and not exists (
      select 1 from public.order_items
      where order_id = p_order_id and product_id = v_product_id
    ) then
      raise exception 'المادة غير متاحة في هذا المتجر';
    end if;
    if v_product.stock < v_qty then
      raise exception 'المخزون غير كافٍ للمادة: %', v_product.name;
    end if;

    v_subtotal := v_product.price * v_qty;
    insert into public.order_items
      (order_id, product_id, product_name, quantity, unit_price, subtotal, store_id)
    values
      (p_order_id, v_product.id, v_product.name, v_qty,
       v_product.price, v_subtotal, v_store);
    update public.products set stock = stock - v_qty where id = v_product.id;
    v_total := v_total + v_subtotal;
  end loop;

  if coalesce(cardinality(v_old_item_ids), 0) > 0 then
    delete from public.order_items where id = any(v_old_item_ids);
  end if;

  update public.orders
  set customer_id = v_customer_id,
      customer_name = v_name,
      customer_phone = v_phone,
      customer_location = v_location,
      notes = coalesce(p_notes, ''),
      total = v_total
  where id = p_order_id;
  return p_order_id;
end;
$function$;

-- CREATE OR REPLACE preserves existing function privileges. Repeat the intended
-- grants explicitly so this migration is safe to review and apply independently.
revoke all on function public.save_customer(text, text, text, text, uuid) from public, anon;
revoke all on function public.create_order_v2(text, text, text, text, jsonb, uuid) from public, anon;
revoke all on function public.create_order(text, text, text, text, jsonb) from public, anon;
revoke all on function public.update_order(uuid, text, text, text, text, jsonb, uuid) from public, anon;
grant execute on function public.save_customer(text, text, text, text, uuid) to authenticated;
grant execute on function public.create_order_v2(text, text, text, text, jsonb, uuid) to authenticated;
grant execute on function public.create_order(text, text, text, text, jsonb) to authenticated;
grant execute on function public.update_order(uuid, text, text, text, text, jsonb, uuid) to authenticated;
