-- Supermarket multi-store security, real secondary accounts, and atomic orders.
-- Apply with the Supabase CLI or the Supabase migration connector.

-- ---------------------------------------------------------------------------
-- 1. Tenant columns and profile lifecycle
-- ---------------------------------------------------------------------------
alter table public.profiles add column if not exists deleted_at timestamptz;
alter table public.profiles drop column if exists pin;

alter table public.products add column if not exists store_id uuid references public.profiles(id) on delete cascade;
alter table public.customers add column if not exists store_id uuid references public.profiles(id) on delete cascade;
alter table public.orders add column if not exists store_id uuid references public.profiles(id) on delete cascade;
alter table public.orders add column if not exists created_by_name text;
alter table public.order_items add column if not exists store_id uuid references public.profiles(id) on delete cascade;
alter table public.notifications add column if not exists store_id uuid references public.profiles(id) on delete cascade;

-- Preserve historical invoices when a secondary auth user is deleted.
alter table public.products drop constraint if exists products_created_by_fkey;
alter table public.products add constraint products_created_by_fkey
  foreign key (created_by) references public.profiles(id) on delete set null;
alter table public.customers drop constraint if exists customers_created_by_fkey;
alter table public.customers add constraint customers_created_by_fkey
  foreign key (created_by) references public.profiles(id) on delete set null;
alter table public.orders drop constraint if exists orders_created_by_fkey;
alter table public.orders add constraint orders_created_by_fkey
  foreign key (created_by) references public.profiles(id) on delete set null;

-- Backfill existing rows without inventing a store for unassigned seed data.
update public.products p
set store_id = (
  select case when pr.role = 'main' then pr.id else pr.parent_id end
  from public.profiles pr where pr.id = p.created_by
)
where p.store_id is null;

update public.customers c
set store_id = (
  select case when pr.role = 'main' then pr.id else pr.parent_id end
  from public.profiles pr where pr.id = c.created_by
)
where c.store_id is null;

update public.orders o
set store_id = coalesce(
  o.store_id,
  (select case when pr.role = 'main' then pr.id else pr.parent_id end
   from public.profiles pr where pr.id = o.created_by),
  (select c.store_id from public.customers c where c.id = o.customer_id)
)
where o.store_id is null;

update public.order_items oi
set store_id = o.store_id
from public.orders o
where o.id = oi.order_id and oi.store_id is null;

update public.notifications n
set store_id = coalesce(n.store_id, n.user_id)
where n.store_id is null;

update public.orders o
set created_by_name = pr.display_name
from public.profiles pr
where pr.id = o.created_by and o.created_by_name is null;

-- Clone the seed catalogue into each existing main store, once per store/name.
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

create index if not exists products_store_idx on public.products(store_id, name);
create index if not exists customers_store_idx on public.customers(store_id, name);
create index if not exists orders_store_created_idx on public.orders(store_id, created_at desc);
create index if not exists order_items_store_idx on public.order_items(store_id, product_name);
create index if not exists notifications_store_created_idx on public.notifications(store_id, created_at desc);
create index if not exists profiles_parent_idx on public.profiles(parent_id) where deleted_at is null;

-- ---------------------------------------------------------------------------
-- 2. Security-definer helpers. They avoid recursive RLS on profiles.
-- ---------------------------------------------------------------------------
create or replace function public.current_main_id()
returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $function$
  select case when p.role = 'main' then p.id else p.parent_id end
  from public.profiles p
  where p.id = auth.uid()
    and p.is_active = true
    and p.deleted_at is null
  limit 1;
$function$;

create or replace function public.current_is_main()
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $function$
  select coalesce((
    select p.role = 'main'
    from public.profiles p
    where p.id = auth.uid() and p.is_active = true and p.deleted_at is null
    limit 1
  ), false);
$function$;

create or replace function public.current_has_permission(p_permission text)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $function$
  select case
    when p.role = 'main' then true
    else coalesce((p.permissions ->> p_permission)::boolean, false)
  end
  from public.profiles p
  where p.id = auth.uid() and p.is_active = true and p.deleted_at is null
  limit 1;
$function$;

revoke all on function public.current_main_id() from public, anon;
revoke all on function public.current_is_main() from public, anon;
revoke all on function public.current_has_permission(text) from public, anon;
grant execute on function public.current_main_id() to authenticated;
grant execute on function public.current_is_main() to authenticated;
grant execute on function public.current_has_permission(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Main profile provisioning. Secondary users are created only by the
--    account-manager Edge Function, never by trusting public sign-up metadata.
-- ---------------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  if coalesce(new.raw_user_meta_data ->> 'app_role', '') = 'main' then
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

    -- Give this store its own editable copy of the seed catalogue.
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

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- 4. Atomic order creation. All prices and totals are calculated in Postgres.
-- ---------------------------------------------------------------------------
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
  if v_profile.role <> 'main' and not coalesce((v_profile.permissions ->> 'can_create_order')::boolean, false) then
    raise exception 'لا تملك صلاحية إنشاء الفواتير' using errcode = '42501';
  end if;
  if nullif(btrim(p_customer_name), '') is null then
    raise exception 'اسم الزبون مطلوب';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'أضف مادة واحدة على الأقل';
  end if;

  -- A phone identifies a returning customer when supplied; otherwise use the
  -- normalized name to preserve the original simple invoice workflow.
  if nullif(btrim(p_customer_phone), '') is not null then
    select id into v_customer_id
    from public.customers
    where store_id = v_store and btrim(phone) = btrim(p_customer_phone)
    order by created_at
    limit 1;
  end if;
  if v_customer_id is null then
    select id into v_customer_id
    from public.customers
    where store_id = v_store and lower(btrim(name)) = lower(btrim(p_customer_name))
    order by created_at
    limit 1;
  end if;

  if v_customer_id is null then
    insert into public.customers
      (name, phone, location, notes, created_by, store_id)
    values
      (btrim(p_customer_name), btrim(p_customer_phone), btrim(p_customer_location),
       '', v_uid, v_store)
    returning id into v_customer_id;
  else
    update public.customers
    set phone = coalesce(nullif(btrim(p_customer_phone), ''), phone),
        location = coalesce(nullif(btrim(p_customer_location), ''), location)
    where id = v_customer_id;
  end if;

  insert into public.orders
    (customer_id, customer_name, customer_phone, customer_location,
     created_by, created_by_name, status, total, notes, store_id)
  values
    (v_customer_id, btrim(p_customer_name), btrim(p_customer_phone),
     btrim(p_customer_location), v_uid, v_profile.display_name,
     'pending', 0, coalesce(p_notes, ''), v_store)
  returning id, order_number into v_order_id, v_order_number;

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_product_id := nullif(v_item ->> 'product_id', '')::uuid;
    v_qty_numeric := (v_item ->> 'quantity')::numeric;
    if v_product_id is null or v_qty_numeric is null or v_qty_numeric <= 0
       or trunc(v_qty_numeric) <> v_qty_numeric then
      raise exception 'بيانات مادة أو كمية غير صالحة';
    end if;
    v_qty := v_qty_numeric::integer;

    select * into v_product
    from public.products
    where id = v_product_id and is_active = true
      and (store_id = v_store)
    limit 1;
    if not found then
      raise exception 'المادة غير متاحة في هذا المتجر';
    end if;

    v_subtotal := v_product.price * v_qty;
    insert into public.order_items
      (order_id, product_id, product_name, quantity, unit_price, subtotal, store_id)
    values
      (v_order_id, v_product.id, v_product.name, v_qty,
       v_product.price, v_subtotal, v_store);
    v_total := v_total + v_subtotal;
  end loop;

  update public.orders set total = v_total where id = v_order_id;

  insert into public.notifications
    (user_id, order_id, store_id, title, body, type)
  values
    (v_store, v_order_id, v_store,
     'فاتورة جديدة #' || v_order_number,
     'الزبون: ' || btrim(p_customer_name) ||
       ' | المبلغ: ' || trim(to_char(v_total, 'FM999999999990.00')) ||
       ' | بواسطة: ' || coalesce(v_profile.display_name, 'موظف'),
     'order');

  return v_order_id;
end;
$function$;

create or replace function public.update_order_status(p_order_id uuid, p_status text)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid := public.current_main_id();
begin
  if v_store is null or not public.current_is_main() then
    raise exception 'فقط الحساب الرئيسي يمكن أن يحدّث الحالة' using errcode = '42501';
  end if;
  if p_status not in ('pending', 'confirmed', 'delivered', 'cancelled') then
    raise exception 'حالة غير صالحة';
  end if;
  update public.orders set status = p_status
  where id = p_order_id and store_id = v_store;
  if not found then
    raise exception 'الفاتورة غير موجودة';
  end if;
end;
$function$;

create or replace function public.get_order_stats(
  p_today_start timestamptz,
  p_week_start timestamptz,
  p_month_start timestamptz,
  p_year_start timestamptz
)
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
    from public.orders o where o.store_id = v_store and o.created_at >= p_today_start
    union all
    select 'week'::text, count(*)::bigint, coalesce(sum(o.total), 0)::numeric
    from public.orders o where o.store_id = v_store and o.created_at >= p_week_start
    union all
    select 'month'::text, count(*)::bigint, coalesce(sum(o.total), 0)::numeric
    from public.orders o where o.store_id = v_store and o.created_at >= p_month_start
    union all
    select 'year'::text, count(*)::bigint, coalesce(sum(o.total), 0)::numeric
    from public.orders o where o.store_id = v_store and o.created_at >= p_year_start;
end;
$function$;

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
    where oi.store_id = v_store
    group by oi.product_name
    order by sum(oi.quantity) desc, oi.product_name
    limit greatest(1, least(coalesce(p_limit, 10), 100));
end;
$function$;

revoke all on function public.create_order(text, text, text, text, jsonb) from public, anon;
revoke all on function public.update_order_status(uuid, text) from public, anon;
revoke all on function public.get_order_stats(timestamptz, timestamptz, timestamptz, timestamptz) from public, anon;
revoke all on function public.get_top_items(integer) from public, anon;
grant execute on function public.create_order(text, text, text, text, jsonb) to authenticated;
grant execute on function public.update_order_status(uuid, text) to authenticated;
grant execute on function public.get_order_stats(timestamptz, timestamptz, timestamptz, timestamptz) to authenticated;
grant execute on function public.get_top_items(integer) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Replace the former all-access policies with tenant/permission policies.
-- ---------------------------------------------------------------------------
do $do$
declare
  r record;
begin
  for r in
    select schemaname, tablename, policyname
    from pg_policies
    where schemaname = 'public'
      and tablename in ('profiles', 'products', 'customers', 'orders', 'order_items', 'notifications')
  loop
    execute format('drop policy if exists %I on %I.%I', r.policyname, r.schemaname, r.tablename);
  end loop;
end
$do$;

alter table public.profiles enable row level security;
alter table public.products enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.notifications enable row level security;

create policy profiles_select on public.profiles
for select to authenticated
using (
  id = auth.uid()
  or (public.current_is_main() and parent_id = auth.uid() and deleted_at is null)
  or (role = 'main' and id = public.current_main_id())
);

create policy products_select on public.products
for select to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main()
       or public.current_has_permission('can_view_products')
       or public.current_has_permission('can_create_order'))
);
create policy products_insert on public.products
for insert to authenticated
with check (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_manage_products'))
);
create policy products_update on public.products
for update to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_manage_products'))
)
with check (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_manage_products'))
);
create policy products_delete on public.products
for delete to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_manage_products'))
);

create policy customers_select on public.customers
for select to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main()
       or public.current_has_permission('can_view_customers')
       or public.current_has_permission('can_view_orders')
       or public.current_has_permission('can_view_stats'))
);
create policy customers_insert on public.customers
for insert to authenticated
with check (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_create_order'))
);
create policy customers_update on public.customers
for update to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_create_order'))
)
with check (
  store_id = public.current_main_id()
  and (public.current_is_main() or public.current_has_permission('can_create_order'))
);
create policy customers_delete on public.customers
for delete to authenticated
using (store_id = public.current_main_id() and public.current_is_main());

-- Orders and items are written only by the security-definer create_order RPC.
create policy orders_select on public.orders
for select to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main()
       or public.current_has_permission('can_view_orders')
       or public.current_has_permission('can_view_stats'))
);
create policy order_items_select on public.order_items
for select to authenticated
using (
  store_id = public.current_main_id()
  and (public.current_is_main()
       or public.current_has_permission('can_view_orders')
       or public.current_has_permission('can_view_stats'))
);

create policy notifications_select on public.notifications
for select to authenticated
using (
  user_id = public.current_main_id()
  and store_id = public.current_main_id()
  and public.current_is_main()
);
create policy notifications_update on public.notifications
for update to authenticated
using (user_id = auth.uid() and public.current_is_main())
with check (user_id = auth.uid() and public.current_is_main());

-- ---------------------------------------------------------------------------
-- 6. Realtime publication for all collections used by the app.
-- ---------------------------------------------------------------------------
do $do$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'customers') then
    alter publication supabase_realtime add table public.customers;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'order_items') then
    alter publication supabase_realtime add table public.order_items;
  end if;
end
$do$;
