-- Customer identity, invoice editing/deletion, and least-privilege controls.
-- Additive migration: existing business rows are not merged or deleted.

-- A single normalized key is shared by the trigger and transactional RPCs.
create or replace function public.customer_name_key(p_name text)
returns text
language sql immutable
set search_path = public, pg_temp
as $function$
  select lower(regexp_replace(coalesce(btrim(p_name), ''), '\s+', ' ', 'g'));
$function$;

revoke all on function public.customer_name_key(text) from public, anon;
grant execute on function public.customer_name_key(text) to authenticated;

-- Enforce name uniqueness for every customer write path, including direct API
-- writes and service-role maintenance. The advisory lock closes concurrent
-- insert races without requiring a destructive dedupe of historical rows.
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

  -- Let an existing duplicate keep its phone/location/notes editable. A name
  -- change still has to pass the duplicate check below.
  if tg_op = 'UPDATE'
     and new.store_id is not distinct from old.store_id
     and v_key = public.customer_name_key(old.name) then
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtext('representative_customer_name'));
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

drop trigger if exists customers_unique_name_guard on public.customers;
create trigger customers_unique_name_guard
before insert or update of name, store_id on public.customers
for each row execute function public.guard_customer_name();

-- Internal stock helper. It is intentionally not executable by API roles;
-- only the security-definer invoice/customer transactions call it.
create or replace function public.restore_order_stock(p_order_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid;
  v_item record;
begin
  select store_id into v_store from public.orders where id = p_order_id;
  if v_store is null then
    return;
  end if;
  for v_item in
    select product_id, quantity
    from public.order_items
    where order_id = p_order_id
  loop
    if v_item.product_id is not null then
      update public.products
      set stock = stock + v_item.quantity
      where id = v_item.product_id and store_id = v_store;
    end if;
  end loop;
end;
$function$;

revoke all on function public.restore_order_stock(uuid) from public, anon, authenticated;

-- Standalone customer create/edit. Creation requires the existing invoice
-- creation permission; editing has its own independent permission.
create or replace function public.save_customer(
  p_name text,
  p_phone text default '',
  p_location text default '',
  p_notes text default '',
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
  v_customer_id uuid := p_customer_id;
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

  if p_customer_id is null then
    if v_profile.role <> 'main'
       and not coalesce((v_profile.permissions ->> 'can_create_order')::boolean, false) then
      raise exception 'لا تملك صلاحية إضافة الزبائن' using errcode = '42501';
    end if;
  else
    if v_profile.role <> 'main'
       and not coalesce((v_profile.permissions ->> 'can_edit_customers')::boolean, false) then
      raise exception 'لا تملك صلاحية تعديل الزبائن' using errcode = '42501';
    end if;
    select id into v_customer_id
    from public.customers
    where id = p_customer_id and store_id = v_store
    for update;
    if not found then
      raise exception 'الزبون غير موجود في هذا المتجر' using errcode = '42501';
    end if;
  end if;

  if nullif(btrim(p_name), '') is null or char_length(btrim(p_name)) > 200 then
    raise exception 'اسم الزبون مطلوب ولا يزيد عن 200 حرف';
  end if;
  if char_length(coalesce(btrim(p_phone), '')) > 50
     or char_length(coalesce(btrim(p_location), '')) > 500
     or char_length(coalesce(p_notes, '')) > 2000 then
    raise exception 'أحد حقول الزبون أو الملاحظات طويل جداً';
  end if;

  if p_customer_id is null then
    insert into public.customers
      (name, phone, location, notes, created_by, store_id)
    values
      (btrim(p_name), coalesce(btrim(p_phone), ''),
       coalesce(btrim(p_location), ''), coalesce(p_notes, ''), v_uid, v_store)
    returning id into v_customer_id;
  else
    update public.customers
    set name = btrim(p_name),
        phone = coalesce(btrim(p_phone), ''),
        location = coalesce(btrim(p_location), ''),
        notes = coalesce(p_notes, '')
    where id = v_customer_id;
  end if;
  return v_customer_id;
end;
$function$;

-- Versioned order creation accepts an optional customer UUID. The old
-- create_order signature remains as a wrapper for compatibility.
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
    -- rows happen to have the same name.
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
    -- A manually typed name must not silently select or duplicate a customer.
    -- Use the customer picker (p_customer_id) for an existing customer.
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

create or replace function public.create_order(
  p_customer_name text,
  p_customer_phone text default '',
  p_customer_location text default '',
  p_notes text default '',
  p_items jsonb default '[]'::jsonb
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  return public.create_order_v2(
    p_customer_name, p_customer_phone, p_customer_location, p_notes, p_items, null
  );
end;
$function$;

-- Edit invoice details and items while preserving order number, creator,
-- creation date and status. Old stock is restored first; any validation error
-- rolls back the whole transaction, including the restoration.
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
    -- Null is an explicit manual-snapshot edit in this RPC. The Flutter
    -- screen passes the selected customer UUID whenever one is linked.
    v_name := coalesce(btrim(p_customer_name), '');
    v_phone := coalesce(btrim(p_customer_phone), '');
    v_location := coalesce(btrim(p_customer_location), '');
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

create or replace function public.delete_order(p_order_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
  v_order public.orders%rowtype;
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
     and not coalesce((v_profile.permissions ->> 'can_delete_orders')::boolean, false) then
    raise exception 'لا تملك صلاحية حذف الفواتير' using errcode = '42501';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and store_id = v_store
  for update;
  if not found then
    raise exception 'الفاتورة غير موجودة في هذا المتجر' using errcode = '42501';
  end if;
  perform public.restore_order_stock(p_order_id);
  delete from public.orders where id = p_order_id;
end;
$function$;

-- Customer deletion explicitly includes all of that customer's invoices, as
-- requested by the store owner. Each invoice restores its stock before the
-- order (and its items/notifications) is deleted in the same transaction.
create or replace function public.delete_customer(p_customer_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
  v_customer public.customers%rowtype;
  v_order_id uuid;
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
     and not coalesce((v_profile.permissions ->> 'can_delete_customers')::boolean, false) then
    raise exception 'لا تملك صلاحية حذف الزبائن' using errcode = '42501';
  end if;

  select * into v_customer
  from public.customers
  where id = p_customer_id and store_id = v_store
  for update;
  if not found then
    raise exception 'الزبون غير موجود في هذا المتجر' using errcode = '42501';
  end if;

  -- Do not let customer-delete permission become an indirect invoice-delete
  -- permission for a secondary account. The main account bypasses this check.
  if v_profile.role <> 'main'
     and not coalesce((v_profile.permissions ->> 'can_delete_orders')::boolean, false)
     and exists (
       select 1 from public.orders
       where customer_id = p_customer_id and store_id = v_store
     ) then
    raise exception 'لا تملك صلاحية حذف الفواتير المرتبطة بالزبون'
      using errcode = '42501';
  end if;

  for v_order_id in
    select id from public.orders
    where customer_id = p_customer_id and store_id = v_store
    order by created_at, id
    for update
  loop
    perform public.restore_order_stock(v_order_id);
    delete from public.orders where id = v_order_id;
  end loop;
  delete from public.customers where id = p_customer_id;
end;
$function$;

-- Replace only the policies affected by the new permissions. Order and item
-- writes remain RPC-only; direct customer deletion is denied so the cascade
-- and stock restoration cannot be bypassed.
drop policy if exists customers_update on public.customers;
create policy customers_update on public.customers
for update to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_edit_customers'))
)
with check (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_edit_customers'))
);

drop policy if exists customers_delete on public.customers;
create policy customers_delete on public.customers
for delete to authenticated using (false);

drop policy if exists customers_select on public.customers;
create policy customers_select on public.customers
for select to authenticated
using (
  store_id = public.current_main_id()
  and (
    public.current_is_main()
    or public.current_has_permission('can_view_customers')
    or public.current_has_permission('can_create_order')
    or public.current_has_permission('can_edit_customers')
    or public.current_has_permission('can_delete_customers')
    or public.current_has_permission('can_edit_orders')
    or public.current_has_permission('can_delete_orders')
    or public.current_has_permission('can_view_stats')
  )
);

drop policy if exists orders_select on public.orders;
create policy orders_select on public.orders
for select to authenticated
using (
  store_id = public.current_main_id()
  and (
    public.current_is_main()
    or public.current_has_permission('can_view_orders')
    or public.current_has_permission('can_edit_orders')
    or public.current_has_permission('can_delete_orders')
    or public.current_has_permission('can_view_stats')
  )
);

drop policy if exists order_items_select on public.order_items;
create policy order_items_select on public.order_items
for select to authenticated
using (
  store_id = public.current_main_id()
  and (
    public.current_is_main()
    or public.current_has_permission('can_view_orders')
    or public.current_has_permission('can_edit_orders')
    or public.current_has_permission('can_delete_orders')
    or public.current_has_permission('can_view_stats')
  )
);

drop policy if exists products_select on public.products;
create policy products_select on public.products
for select to authenticated
using (
  store_id = public.current_main_id()
  and (
    public.current_is_main()
    or public.current_has_permission('can_view_products')
    or public.current_has_permission('can_manage_products')
    or public.current_has_permission('can_create_order')
    or public.current_has_permission('can_edit_orders')
  )
);

-- Function privileges: API roles can call only the intended business RPCs.
revoke all on function public.save_customer(text, text, text, text, uuid) from public, anon;
revoke all on function public.create_order_v2(text, text, text, text, jsonb, uuid) from public, anon;
revoke all on function public.create_order(text, text, text, text, jsonb) from public, anon;
revoke all on function public.update_order(uuid, text, text, text, text, jsonb, uuid) from public, anon;
revoke all on function public.delete_order(uuid) from public, anon;
revoke all on function public.delete_customer(uuid) from public, anon;
grant execute on function public.save_customer(text, text, text, text, uuid) to authenticated;
grant execute on function public.create_order_v2(text, text, text, text, jsonb, uuid) to authenticated;
grant execute on function public.create_order(text, text, text, text, jsonb) to authenticated;
grant execute on function public.update_order(uuid, text, text, text, text, jsonb, uuid) to authenticated;
grant execute on function public.delete_order(uuid) to authenticated;
grant execute on function public.delete_customer(uuid) to authenticated;
