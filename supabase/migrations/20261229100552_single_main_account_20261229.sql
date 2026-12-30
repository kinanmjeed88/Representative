-- Enforce one global main account and preserve a duplicate store's data by
-- converting the duplicate main profile to a secondary of the oldest main.
-- Apply after the supermarket security/hardening migrations.

do $do$
declare
  canonical_id uuid;
  duplicate record;
begin
  select id into canonical_id
  from public.profiles
  where role = 'main'
  order by created_at, id
  limit 1;

  if canonical_id is not null then
    for duplicate in
      select id from public.profiles
      where role = 'main' and id <> canonical_id
      order by created_at, id
    loop
      -- Seed catalogue copies are safe to discard when they have never been
      -- used on an invoice. Referenced products and all business rows remain.
      delete from public.products p
      where p.store_id = duplicate.id
        and not exists (
          select 1 from public.order_items oi where oi.product_id = p.id
        );

      update public.products set store_id = canonical_id where store_id = duplicate.id;
      update public.customers set store_id = canonical_id where store_id = duplicate.id;
      update public.orders set store_id = canonical_id where store_id = duplicate.id;
      update public.order_items set store_id = canonical_id where store_id = duplicate.id;
      update public.notifications
      set store_id = canonical_id, user_id = canonical_id
      where store_id = duplicate.id or user_id = duplicate.id;

      update public.profiles
      set parent_id = canonical_id
      where parent_id = duplicate.id and role = 'secondary';

      -- Do not carry the old main profile's all-powerful permissions into the
      -- secondary role. The main account can grant permissions explicitly.
      update public.profiles
      set role = 'secondary',
          parent_id = canonical_id,
          permissions = jsonb_build_object(
            'can_create_order', true,
            'can_view_products', true,
            'can_manage_products', false,
            'can_view_customers', true,
            'can_view_stats', false,
            'can_view_orders', true
          )
      where id = duplicate.id;
    end loop;
  end if;
end
$do$;

-- The partial unique index is the final database invariant, including for
-- concurrent service-role writes. The trigger below gives a useful error to
-- ordinary Auth sign-ups before the index is reached.
create unique index if not exists profiles_single_main_uidx
on public.profiles (role) where role = 'main';

-- Public sign-up may request a main profile only when it is the first one.
-- Secondary users are provisioned exclusively by account-manager with Auth
-- admin rights; arbitrary metadata cannot create another main account.
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  if coalesce(new.raw_user_meta_data ->> 'app_role', '') <> 'main' then
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtext('representative_single_main'));
  if exists (select 1 from public.profiles where role = 'main') then
    raise exception 'يوجد حساب رئيسي واحد فقط. أنشئ حساباً ثانوياً من الحساب الرئيسي.';
  end if;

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
  return new;
end;
$function$;

-- A second line of defense for any profile write path, including service-role
-- maintenance scripts. The advisory lock prevents concurrent first-main races.
create or replace function public.enforce_single_main_profile()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  if new.role = 'main' then
    perform pg_advisory_xact_lock(hashtext('representative_single_main'));
    if exists (
      select 1 from public.profiles
      where role = 'main' and id <> new.id
    ) then
      raise exception 'يوجد حساب رئيسي واحد فقط.';
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists profiles_single_main_guard on public.profiles;
create trigger profiles_single_main_guard
before insert or update of role on public.profiles
for each row execute function public.enforce_single_main_profile();

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

-- There are intentionally no public profile write policies. These explicit
-- deny policies document and preserve that boundary even if table grants are
-- changed later. Security-definer triggers and the service-role Edge Function
-- remain the only provisioning paths.
drop policy if exists profiles_deny_insert on public.profiles;
create policy profiles_deny_insert on public.profiles
for insert to authenticated with check (false);
drop policy if exists profiles_deny_update on public.profiles;
create policy profiles_deny_update on public.profiles
for update to authenticated using (false) with check (false);
drop policy if exists profiles_deny_delete on public.profiles;
create policy profiles_deny_delete on public.profiles
for delete to authenticated using (false);
