-- Corrective: the product_images_and_full_access migration reached
-- production without its final storage section (bucket + policies).
-- This is that section verbatim from
-- 20270102120000_product_images_and_full_access.sql; it is skipped when
-- the storage schema is absent (local test replays) and is idempotent.

-- ---------------------------------------------------------------------------
-- 5. Product-images Storage bucket and policies (skipped without storage)
-- ---------------------------------------------------------------------------

do $do$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public)
    values ('product-images', 'product-images', true)
    on conflict (id) do update set public = true;
  end if;
end
$do$;

do $do$
begin
  if to_regclass('storage.objects') is not null then
    execute 'drop policy if exists product_images_select on storage.objects';
    execute 'drop policy if exists product_images_insert on storage.objects';
    execute 'drop policy if exists product_images_update on storage.objects';
    execute 'drop policy if exists product_images_delete on storage.objects';

    execute $policy$
      create policy product_images_select on storage.objects
      for select to authenticated
      using (
        bucket_id = 'product-images'
        and (storage.foldername(name))[1] = public.current_main_id()::text
      )
    $policy$;

    execute $policy$
      create policy product_images_insert on storage.objects
      for insert to authenticated
      with check (
        bucket_id = 'product-images'
        and (storage.foldername(name))[1] = public.current_main_id()::text
        and (public.current_is_main() or public.current_has_permission('can_manage_products'))
      )
    $policy$;

    execute $policy$
      create policy product_images_update on storage.objects
      for update to authenticated
      using (
        bucket_id = 'product-images'
        and (storage.foldername(name))[1] = public.current_main_id()::text
        and (public.current_is_main() or public.current_has_permission('can_manage_products'))
      )
      with check (
        bucket_id = 'product-images'
        and (storage.foldername(name))[1] = public.current_main_id()::text
        and (public.current_is_main() or public.current_has_permission('can_manage_products'))
      )
    $policy$;

    execute $policy$
      create policy product_images_delete on storage.objects
      for delete to authenticated
      using (
        bucket_id = 'product-images'
        and (storage.foldername(name))[1] = public.current_main_id()::text
        and (public.current_is_main() or public.current_has_permission('can_manage_products'))
      )
    $policy$;
  end if;
end
$do$;
