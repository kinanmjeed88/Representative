-- Invoice stock state and choice-aware deletion.
--
-- This migration is deliberately based on the currently deployed RPC bodies,
-- including the customer identity fixes in 20261230110157. It does not rewrite
-- any invoice, item, product balance, or financial total.
--
-- Existing invoices receive an "unknown" metadata state. A balance/quantity
-- reconciliation alone is not treated as proof of a historical stock deduction.
-- New RPC-created invoices are marked "deducted" only after their stock updates
-- succeed. Invoice and customer deletion both require an explicit stock choice;
-- unknown states never trigger an automatic restoration. All stock changes and
-- state transitions are atomic.

create table if not exists public.order_stock_states (
  order_id uuid primary key references public.orders(id) on delete cascade,
  state text not null check (state in ('deducted', 'restored', 'not_deducted', 'unknown')),
  updated_at timestamptz not null default now()
);

create table if not exists public.order_deletion_log (
  order_id uuid primary key,
  order_number bigint not null,
  store_id uuid,
  deleted_by uuid,
  deleted_at timestamptz not null default now(),
  restore_requested boolean not null,
  previous_stock_state text not null check (previous_stock_state in ('deducted', 'restored', 'not_deducted', 'unknown')),
  stock_changed boolean not null default false
);

-- Metadata only: no existing invoice or stock row is updated here.
insert into public.order_stock_states (order_id, state)
select id, 'unknown' from public.orders
on conflict (order_id) do nothing;

alter table public.order_stock_states enable row level security;
alter table public.order_deletion_log enable row level security;
revoke all on table public.order_stock_states from public, anon, authenticated;
revoke all on table public.order_deletion_log from public, anon, authenticated;
grant select on table public.order_stock_states to service_role;
grant select on table public.order_deletion_log to service_role;

drop policy if exists order_stock_states_deny_api on public.order_stock_states;
create policy order_stock_states_deny_api on public.order_stock_states
for all to authenticated using (false) with check (false);
drop policy if exists order_deletion_log_deny_api on public.order_deletion_log;
create policy order_deletion_log_deny_api on public.order_deletion_log
for all to authenticated using (false) with check (false);

-- Initialize metadata for future direct/RPC inserts without touching stock.
create or replace function public.initialize_order_stock_state()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  insert into public.order_stock_states (order_id, state)
  values (new.id, 'unknown')
  on conflict (order_id) do nothing;
  return new;
end;
$function$;

revoke all on function public.initialize_order_stock_state() from public, anon, authenticated;
drop trigger if exists orders_stock_state_init on public.orders;
create trigger orders_stock_state_init
after insert on public.orders
for each row execute function public.initialize_order_stock_state();

-- Return the current metadata state, creating only an unknown metadata row if
-- an older/direct insert did not pass through the trigger. Callers hold the
-- order row lock, so this check/insert is serialized with stock operations.
create or replace function public.ensure_order_stock_state(p_order_id uuid)
returns text
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_state text;
begin
  insert into public.order_stock_states (order_id, state)
  values (p_order_id, 'unknown')
  on conflict (order_id) do nothing;
  select state into v_state
  from public.order_stock_states
  where order_id = p_order_id;
  return v_state;
end;
$function$;

revoke all on function public.ensure_order_stock_state(uuid) from public, anon, authenticated;

-- Restore only a proven outstanding deduction. The order lock and the state
-- transition make concurrent cancellation/deletion idempotent. Items are
-- aggregated by product so duplicate lines cannot cause duplicate restoration.
create or replace function public.restore_order_stock(p_order_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_order public.orders%rowtype;
  v_state text;
  v_item record;
begin
  select * into v_order
  from public.orders
  where id = p_order_id
  for update;
  if not found then
    return;
  end if;

  v_state := public.ensure_order_stock_state(p_order_id);
  if v_state = 'unknown' then
    raise exception 'حالة مخزون الفاتورة غير معروفة؛ يلزم مراجعة قبل إرجاع المواد';
  end if;
  if v_state <> 'deducted' then
    return;
  end if;
  if exists (
    select 1 from public.order_items
    where order_id = p_order_id
      and store_id is distinct from v_order.store_id
  ) then
    raise exception 'بنود الفاتورة لا تنتمي إلى متجر الفاتورة';
  end if;
  if exists (
    select 1 from public.order_items
    where order_id = p_order_id and product_id is null
  ) then
    raise exception 'بعض مواد الفاتورة فقدت ارتباطها بالمادة؛ لا يمكن إرجاع المخزون بأمان';
  end if;

  for v_item in
    select product_id, sum(quantity)::integer as quantity
    from public.order_items
    where order_id = p_order_id and product_id is not null
      and store_id = v_order.store_id
    group by product_id
    order by product_id
  loop
    update public.products
    set stock = stock + v_item.quantity
    where id = v_item.product_id and store_id = v_order.store_id;
    if not found then
      raise exception 'المادة المرتبطة بالفاتورة غير موجودة في المتجر';
    end if;
  end loop;

  update public.order_stock_states
  set state = 'restored', updated_at = now()
  where order_id = p_order_id;
end;
$function$;

revoke all on function public.restore_order_stock(uuid) from public, anon, authenticated;

-- Reserve stock when a previously restored invoice is reactivated. A
-- not_deducted invoice needs no reservation; unknown states fail closed.
create or replace function public.reserve_order_stock(p_order_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_order public.orders%rowtype;
  v_state text;
  v_item record;
begin
  select * into v_order
  from public.orders
  where id = p_order_id
  for update;
  if not found then
    return;
  end if;

  v_state := public.ensure_order_stock_state(p_order_id);
  if v_state = 'unknown' then
    raise exception 'حالة مخزون الفاتورة غير معروفة؛ يلزم مراجعة قبل إعادة التفعيل';
  end if;
  if v_state = 'deducted' then
    raise exception 'المخزون مخصوم بالفعل لهذه الفاتورة';
  end if;
  if v_state = 'not_deducted' then
    return;
  end if;
  if exists (
    select 1 from public.order_items
    where order_id = p_order_id
      and store_id is distinct from v_order.store_id
  ) then
    raise exception 'بنود الفاتورة لا تنتمي إلى متجر الفاتورة';
  end if;
  if exists (
    select 1 from public.order_items
    where order_id = p_order_id and product_id is null
  ) then
    raise exception 'بعض مواد الفاتورة فقدت ارتباطها بالمادة؛ لا يمكن إعادة تخصيص المخزون بأمان';
  end if;

  for v_item in
    select product_id, sum(quantity)::integer as quantity
    from public.order_items
    where order_id = p_order_id and product_id is not null
      and store_id = v_order.store_id
    group by product_id
    order by product_id
  loop
    update public.products
    set stock = stock - v_item.quantity
    where id = v_item.product_id and store_id = v_order.store_id
      and stock >= v_item.quantity;
    if not found then
      raise exception 'المخزون غير كافٍ لإعادة تفعيل الفاتورة';
    end if;
  end loop;

  update public.order_stock_states
  set state = 'deducted', updated_at = now()
  where order_id = p_order_id;
end;
$function$;

revoke all on function public.reserve_order_stock(uuid) from public, anon, authenticated;

create or replace function public.update_order_status(p_order_id uuid, p_status text)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid := public.current_main_id();
  v_order public.orders%rowtype;
  v_state text;
begin
  if v_store is null or not public.current_is_main() then
    raise exception 'فقط الحساب الرئيسي يمكن أن يحدّث الحالة' using errcode = '42501';
  end if;
  if p_status is null
     or p_status not in ('pending', 'confirmed', 'delivered', 'cancelled') then
    raise exception 'حالة غير صالحة';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and store_id = v_store
  for update;
  if not found then
    raise exception 'الفاتورة غير موجودة';
  end if;
  v_state := public.ensure_order_stock_state(p_order_id);

  -- These combinations contradict the stock state and must be reviewed rather
  -- than silently repaired by another status change.
  if (v_order.status = 'cancelled' and v_state = 'deducted')
     or (v_order.status <> 'cancelled' and v_state = 'restored') then
    raise exception 'حالة الفاتورة والمخزون غير متطابقة؛ يلزم مراجعة';
  end if;
  if v_order.status = p_status then
    return;
  end if;

  -- Unknown provenance is fail-closed for every real status transition. A
  -- repeated same-status request remains a harmless no-op.
  if v_state = 'unknown' then
    raise exception 'حالة مخزون الفاتورة غير معروفة؛ يلزم مراجعة قبل تغيير الحالة';
  end if;

  if p_status = 'cancelled' then
    if v_state = 'deducted' then
      perform public.restore_order_stock(p_order_id);
    elsif v_state <> 'not_deducted' then
      raise exception 'حالة الفاتورة والمخزون غير متطابقة؛ يلزم مراجعة';
    end if;
  elsif v_order.status = 'cancelled' then
    if v_state = 'restored' then
      perform public.reserve_order_stock(p_order_id);
    elsif v_state <> 'not_deducted' then
      raise exception 'حالة الفاتورة والمخزون غير متطابقة؛ يلزم مراجعة';
    end if;
    -- not_deducted needs no stock reservation.
  end if;

  update public.orders set status = p_status where id = p_order_id;
end;
$function$;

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
  -- The order row was inserted by this RPC and every item deducted stock.
  -- The insert trigger created an unknown state row; mark the verified
  -- deduction only after all item and stock statements succeed.
  insert into public.order_stock_states (order_id, state)
  values (v_order_id, 'deducted')
  on conflict (order_id) do update
    set state = 'deducted', updated_at = now();

  return v_order_id;
end;
$function$;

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
  v_state text;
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
  if v_order.status = 'cancelled' then
    raise exception 'لا يمكن تعديل فاتورة ملغاة';
  end if;
  v_state := public.ensure_order_stock_state(p_order_id);
  if v_state = 'unknown' then
    raise exception 'حالة مخزون الفاتورة غير معروفة؛ يلزم مراجعة قبل التعديل';
  end if;
  if v_state is null or v_state not in ('deducted', 'not_deducted') then
    raise exception 'حالة الفاتورة والمخزون غير متطابقة؛ يلزم مراجعة';
  end if;
  if exists (
    select 1 from public.order_items
    where order_id = p_order_id and store_id is distinct from v_store
  ) then
    raise exception 'بنود الفاتورة لا تنتمي إلى متجر الفاتورة';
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
  -- The old items were restored by restore_order_stock when their state was
  -- deducted. Every new item was then deducted above, so the resulting state
  -- is deducted. Any error rolls back both the restoration and new deductions.
  insert into public.order_stock_states (order_id, state)
  values (p_order_id, 'deducted')
  on conflict (order_id) do update
    set state = 'deducted', updated_at = now();

  return p_order_id;
end;
$function$;

-- The old one-argument RPC is retained only as a failing compatibility shim.
-- It must never guess the user's stock choice. The app calls the two-argument
-- RPC with an explicit boolean.
drop function if exists public.delete_order(uuid);
drop function if exists public.delete_order(uuid, boolean);

create function public.delete_order(p_order_id uuid, p_restore_stock boolean)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
  v_order public.orders%rowtype;
  v_state text;
  v_stock_changed boolean := false;
  v_previous_choice boolean;
begin
  if p_restore_stock is null then
    raise exception 'اختر صراحة حذف الفاتورة مع إرجاع المواد أو دون إرجاعها';
  end if;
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
    -- A committed retry is idempotent for the same user and choice. It never
    -- touches stock again. A different choice is rejected rather than guessed.
    select restore_requested into v_previous_choice
    from public.order_deletion_log
    where order_id = p_order_id and store_id = v_store and deleted_by = v_uid;
    if found then
      if v_previous_choice = p_restore_stock then
        return;
      end if;
      raise exception 'تم حذف الفاتورة مسبقاً باختيار مختلف';
    end if;
    raise exception 'الفاتورة غير موجودة في هذا المتجر' using errcode = '42501';
  end if;

  v_state := public.ensure_order_stock_state(p_order_id);
  if v_state is null or v_state not in ('deducted', 'restored', 'not_deducted', 'unknown') then
    raise exception 'حالة مخزون الفاتورة غير صالحة؛ يلزم مراجعة';
  end if;
  if exists (
    select 1 from public.order_items
    where order_id = p_order_id and store_id is distinct from v_order.store_id
  ) then
    raise exception 'بنود الفاتورة لا تنتمي إلى متجر الفاتورة';
  end if;
  if p_restore_stock then
    if v_state = 'unknown' then
      raise exception 'حالة مخزون الفاتورة غير معروفة؛ لا يمكن الحذف مع الإرجاع قبل المراجعة';
    end if;
    if v_state = 'deducted' then
      perform public.restore_order_stock(p_order_id);
      v_stock_changed := true;
    end if;
    -- restored and not_deducted deliberately do not add stock.
  end if;
  -- When p_restore_stock is false, restore_order_stock is never called.

  insert into public.order_deletion_log
    (order_id, order_number, store_id, deleted_by, restore_requested,
     previous_stock_state, stock_changed)
  values
    (p_order_id, v_order.order_number, v_order.store_id, v_uid,
     p_restore_stock, v_state, v_stock_changed);

  delete from public.orders where id = p_order_id;
  if not found then
    raise exception 'الفاتورة غير موجودة في هذا المتجر' using errcode = '42501';
  end if;
end;
$function$;

create function public.delete_order(p_order_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  raise exception 'استخدم delete_order(p_order_id, p_restore_stock) مع اختيار صريح لحالة المخزون';
end;
$function$;


-- Customer deletion has the same explicit stock choice as invoice deletion.
-- The old one-argument RPC is a failing shim so an older caller cannot silently
-- select restoration for every invoice belonging to the customer.
drop function if exists public.delete_customer(uuid);
drop function if exists public.delete_customer(uuid, boolean);

create function public.delete_customer(p_customer_id uuid, p_restore_stock boolean)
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
  if p_restore_stock is null then
    raise exception 'اختر صراحة حذف الزبون وفواتيره مع إرجاع المواد أو دون إرجاعها';
  end if;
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
    -- Pass the caller's choice through unchanged. If restoration is requested,
    -- any unknown state aborts the whole customer transaction before commit.
    perform public.delete_order(v_order_id, p_restore_stock);
  end loop;
  delete from public.customers where id = p_customer_id;
end;
$function$;

create function public.delete_customer(p_customer_id uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  raise exception 'استخدم delete_customer(p_customer_id, p_restore_stock) مع اختيار صريح لحالة المخزون';
end;
$function$;

-- Keep the intended API grants explicit. Internal state helpers remain
-- non-executable by API roles; only the choice-aware delete RPC is public.
revoke all on function public.delete_order(uuid, boolean) from public, anon;
grant execute on function public.delete_order(uuid, boolean) to authenticated;
revoke all on function public.delete_order(uuid) from public, anon, authenticated;
revoke all on function public.update_order_status(uuid, text) from public, anon;
grant execute on function public.update_order_status(uuid, text) to authenticated;
revoke all on function public.create_order_v2(text, text, text, text, jsonb, uuid) from public, anon;
grant execute on function public.create_order_v2(text, text, text, text, jsonb, uuid) to authenticated;
revoke all on function public.update_order(uuid, text, text, text, text, jsonb, uuid) from public, anon;
grant execute on function public.update_order(uuid, text, text, text, text, jsonb, uuid) to authenticated;
revoke all on function public.delete_customer(uuid, boolean) from public, anon;
grant execute on function public.delete_customer(uuid, boolean) to authenticated;
revoke all on function public.delete_customer(uuid) from public, anon, authenticated;

-- Orders and their items are RPC-only for API roles. This prevents a direct
-- table delete/update from bypassing the stock-state and deletion-log rules.
revoke insert, update, delete on table public.orders from authenticated, anon;
revoke insert, update, delete on table public.order_items from authenticated, anon;
