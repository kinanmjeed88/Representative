-- Hardening applied after the initial security migration.
-- Keep this migration idempotent so a fresh install and an existing project
-- converge to the same schema.

-- Legacy auth users predate the profile trigger. In the original app every
-- real auth user was a store owner; explicit secondary metadata is preserved.
insert into public.profiles
  (id, email, display_name, role, parent_id, is_active, permissions, deleted_at)
select
  u.id,
  coalesce(u.email, ''),
  coalesce(nullif(u.raw_user_meta_data ->> 'display_name', ''), 'صاحب المتجر'),
  'main',
  null,
  true,
  jsonb_build_object(
    'can_create_order', true,
    'can_view_products', true,
    'can_manage_products', true,
    'can_view_customers', true,
    'can_view_stats', true,
    'can_view_orders', true
  ),
  null
from auth.users u
where not exists (select 1 from public.profiles p where p.id = u.id)
  and coalesce(u.raw_user_meta_data ->> 'app_role', 'main') = 'main'
on conflict (id) do nothing;

-- Give each legacy main store its own catalogue copy. Seed rows have no
-- store_id and remain available to the provisioning trigger.
insert into public.products
  (name, category, price, unit, stock, is_active, created_by, store_id)
select seed.name, seed.category, seed.price, seed.unit, seed.stock,
       seed.is_active, main.id, main.id
from public.profiles main
cross join public.products seed
where main.role = 'main'
  and seed.store_id is null
  and not exists (
    select 1 from public.products own
    where own.store_id = main.id and own.name = seed.name
  );

-- Make the Auth trigger safe for admin-created users that omit metadata too.
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  if coalesce(new.raw_user_meta_data ->> 'app_role', 'main') = 'main' then
    insert into public.profiles
      (id, email, display_name, role, parent_id, is_active, permissions, deleted_at)
    values
      (new.id, coalesce(new.email, ''),
       coalesce(nullif(new.raw_user_meta_data ->> 'display_name', ''), 'صاحب المتجر'),
       'main', null, true,
       jsonb_build_object(
         'can_create_order', true,
         'can_view_products', true,
         'can_manage_products', true,
         'can_view_customers', true,
         'can_view_stats', true,
         'can_view_orders', true
       ), null)
    on conflict (id) do nothing;

    insert into public.products
      (name, category, price, unit, stock, is_active, created_by, store_id)
    select seed.name, seed.category, seed.price, seed.unit, seed.stock,
           seed.is_active, new.id, new.id
    from public.products seed
    where seed.store_id is null
      and not exists (
        select 1 from public.products own
        where own.store_id = new.id and own.name = seed.name
      );
  end if;
  return new;
end;
$function$;

-- New, least-privilege table policies. Orders/items are inserted only by the
-- transactional RPC; statistics RPCs do not require downloading all orders.
drop policy if exists customers_select on public.customers;
create policy customers_select on public.customers
for select to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_view_customers'))
);

drop policy if exists orders_select on public.orders;
create policy orders_select on public.orders
for select to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_view_orders'))
);

drop policy if exists order_items_select on public.order_items;
create policy order_items_select on public.order_items
for select to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_view_orders'))
);

drop policy if exists products_insert on public.products;
create policy products_insert on public.products
for insert to authenticated
with check (
  store_id = public.current_main_id()
  and created_by = auth.uid()
  and (public.current_is_main() or public.current_has_permission('can_manage_products'))
);

drop policy if exists customers_insert on public.customers;
create policy customers_insert on public.customers
for insert to authenticated
with check (
  store_id = public.current_main_id()
  and created_by = auth.uid()
  and (public.current_is_main() or public.current_has_permission('can_create_order'))
);

-- Basic database constraints complement client validation. NOT VALID avoids
-- rewriting historical rows while still enforcing checks on new writes.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('main', 'secondary')) not valid;
alter table public.products drop constraint if exists products_price_check;
alter table public.products add constraint products_price_check
  check (price >= 0) not valid;
alter table public.products drop constraint if exists products_stock_check;
alter table public.products add constraint products_stock_check
  check (stock >= 0) not valid;
alter table public.orders drop constraint if exists orders_status_check;
alter table public.orders add constraint orders_status_check
  check (status in ('pending', 'confirmed', 'delivered', 'cancelled')) not valid;
alter table public.orders drop constraint if exists orders_total_check;
alter table public.orders add constraint orders_total_check
  check (total >= 0) not valid;
alter table public.order_items drop constraint if exists order_items_quantity_check;
alter table public.order_items add constraint order_items_quantity_check
  check (quantity > 0) not valid;

-- Atomic invoice creation. The customer is matched by phone when supplied, or
-- by the exact normalized name AND location; a name alone never merges two
-- different customers. Prices, totals, stock and notifications are server-side.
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
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_profile public.profiles%rowtype;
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

  if v_phone <> '' then
    select id into v_customer_id
    from public.customers
    where store_id = v_store and btrim(phone) = v_phone
    order by created_at
    limit 1;
  elsif v_location <> '' then
    select id into v_customer_id
    from public.customers
    where store_id = v_store
      and lower(btrim(name)) = lower(v_name)
      and lower(btrim(location)) = lower(v_location)
    order by created_at
    limit 1;
  end if;

  if v_customer_id is null then
    insert into public.customers
      (name, phone, location, notes, created_by, store_id)
    values (v_name, v_phone, v_location, '', v_uid, v_store)
    returning id into v_customer_id;
  else
    update public.customers
    set name = v_name,
        phone = case when v_phone = '' then phone else v_phone end,
        location = case when v_location = '' then location else v_location end
    where id = v_customer_id;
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
    update public.products
    set stock = stock - v_qty
    where id = v_product.id;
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

-- Statistics are calculated entirely in Postgres. The database's current
-- periods avoid a client-supplied limit or a partial list of loaded orders.
create or replace function public.get_order_stats()
returns table(period text, order_count bigint, total_amount numeric)
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid := public.current_main_id();
begin
  if v_store is null or not (
    public.current_is_main() or public.current_has_permission('can_view_stats')
  ) then
    raise exception 'لا تملك صلاحية عرض الإحصائيات' using errcode = '42501';
  end if;
  return query
    select 'today'::text, count(*)::bigint, coalesce(sum(o.total), 0)::numeric
    from public.orders o
    where o.store_id = v_store and o.status <> 'cancelled'
      and o.created_at >= date_trunc('day', now())
    union all
    select 'week'::text, count(*)::bigint, coalesce(sum(o.total), 0)::numeric
    from public.orders o
    where o.store_id = v_store and o.status <> 'cancelled'
      and o.created_at >= date_trunc('week', now())
    union all
    select 'month'::text, count(*)::bigint, coalesce(sum(o.total), 0)::numeric
    from public.orders o
    where o.store_id = v_store and o.status <> 'cancelled'
      and o.created_at >= date_trunc('month', now())
    union all
    select 'year'::text, count(*)::bigint, coalesce(sum(o.total), 0)::numeric
    from public.orders o
    where o.store_id = v_store and o.status <> 'cancelled'
      and o.created_at >= date_trunc('year', now());
end;
$function$;

drop function if exists public.get_order_stats(
  timestamptz, timestamptz, timestamptz, timestamptz
);

create or replace function public.get_top_items(p_limit integer default 10)
returns table(product_name text, quantity bigint)
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid := public.current_main_id();
begin
  if v_store is null or not (
    public.current_is_main() or public.current_has_permission('can_view_stats')
  ) then
    raise exception 'لا تملك صلاحية عرض الإحصائيات' using errcode = '42501';
  end if;
  return query
    select oi.product_name, sum(oi.quantity)::bigint as quantity
    from public.order_items oi
    join public.orders o on o.id = oi.order_id
    where oi.store_id = v_store and o.store_id = v_store
      and o.status <> 'cancelled'
    group by oi.product_name
    order by sum(oi.quantity) desc, oi.product_name
    limit greatest(1, least(coalesce(p_limit, 10), 100));
end;
$function$;

revoke all on function public.get_order_stats() from public, anon;
grant execute on function public.get_order_stats() to authenticated;
revoke all on function public.create_order(text, text, text, text, jsonb) from public, anon;
revoke all on function public.get_top_items(integer) from public, anon;
grant execute on function public.create_order(text, text, text, text, jsonb) to authenticated;
grant execute on function public.get_top_items(integer) to authenticated;
