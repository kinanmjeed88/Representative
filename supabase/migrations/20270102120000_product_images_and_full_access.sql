-- Product images and full-access secondary permissions (2027-01-02).
--
-- 1. products.image_url: nullable public Storage URL of the product image.
-- 2. can_full_access: a secondary granted this key behaves like the main
--    account for store data. A trigger expands the stored permissions JSON
--    to every key so existing RPCs that check individual keys keep working;
--    current_has_permission and the operational RPCs below also honour it
--    directly. Account management remains main-only by design.
-- 3. Public `product-images` bucket with store-scoped write policies.
--    Bucket/policy creation is skipped when the storage schema is absent
--    (local PGlite/Postgres test replays), so this file replays anywhere.

-- ---------------------------------------------------------------------------
-- 1. Product image URL
-- ---------------------------------------------------------------------------

alter table public.products
  add column if not exists image_url text;

do $do$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'products_image_url_sane'
  ) then
    alter table public.products
      add constraint products_image_url_sane
      check (
        image_url is null
        or (char_length(image_url) between 1 and 2048 and image_url like 'https://%')
      );
  end if;
end
$do$;

-- ---------------------------------------------------------------------------
-- 2. Full-access expansion invariant
-- ---------------------------------------------------------------------------

create or replace function public.expand_full_access_permissions()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  if new.permissions is null then
    new.permissions := '{}'::jsonb;
  end if;
  if new.permissions ->> 'can_full_access' = 'true' then
    new.permissions := new.permissions || jsonb_build_object(
      'can_create_order', true,
      'can_view_products', true,
      'can_manage_products', true,
      'can_view_customers', true,
      'can_view_stats', true,
      'can_view_orders', true,
      'can_edit_customers', true,
      'can_delete_customers', true,
      'can_edit_orders', true,
      'can_delete_orders', true,
      'can_full_access', true
    );
  end if;
  return new;
end;
$function$;

drop trigger if exists profiles_expand_full_access on public.profiles;
create trigger profiles_expand_full_access
  before insert or update of permissions on public.profiles
  for each row execute function public.expand_full_access_permissions();

update public.profiles
set permissions = permissions || jsonb_build_object(
      'can_create_order', true,
      'can_view_products', true,
      'can_manage_products', true,
      'can_view_customers', true,
      'can_view_stats', true,
      'can_view_orders', true,
      'can_edit_customers', true,
      'can_delete_customers', true,
      'can_edit_orders', true,
      'can_delete_orders', true,
      'can_full_access', true
    )
where permissions ->> 'can_full_access' = 'true';

revoke all on function public.expand_full_access_permissions() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Permission helpers honour full access
-- ---------------------------------------------------------------------------

create or replace function public.current_has_permission(p_permission text)
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $function$
  select case
    when p.role = 'main' then true
    else coalesce(
      p.permissions ->> 'can_full_access' = 'true'
      or p.permissions ->> p_permission = 'true',
      false
    )
  end
  from public.profiles p
  where p.id = auth.uid() and p.is_active = true and p.deleted_at is null
  limit 1;
$function$;

create or replace function public.current_has_full_access()
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $function$
  select exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.is_active = true
      and p.deleted_at is null
      and p.permissions ->> 'can_full_access' = 'true'
  );
$function$;

revoke all on function public.current_has_permission(text) from public, anon;
grant execute on function public.current_has_permission(text) to authenticated;
revoke all on function public.current_has_full_access() from public, anon;
grant execute on function public.current_has_full_access() to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Operational RPCs accept main or full-access accounts
--    (bodies identical to their previous definitions except the gate, and
--    the two store-preference RPCs now target the main profile row)
-- ---------------------------------------------------------------------------

create or replace function public.set_prices_enabled(p_enabled boolean)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  if auth.uid() is null or not (public.current_is_main() or public.current_has_full_access()) then
    raise exception 'فقط الحساب الرئيسي أو كامل الصلاحيات يمكن تغيير إعداد الأسعار' using errcode = '42501';
  end if;

  -- The preference lives on the main profile row, whoever is authorized
  -- to change it (main caller: current_main_id() is the caller's own id).
  update public.profiles
  set prices_enabled = p_enabled, updated_at = now()
  where id = public.current_main_id();

  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
end;
$function$;

create or replace function public.set_digit_style(p_style text)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_style text := btrim(coalesce(p_style, ''));
begin
  if auth.uid() is null or not (public.current_is_main() or public.current_has_full_access()) then
    raise exception 'فقط الحساب الرئيسي أو كامل الصلاحيات يمكن تغيير نمط الأرقام' using errcode = '42501';
  end if;
  if v_style not in ('arabic', 'latin') then
    raise exception 'نمط الأرقام غير صالح' using errcode = '22023';
  end if;

  -- The preference lives on the main profile row, whoever is authorized
  -- to change it (main caller: current_main_id() is the caller's own id).
  update public.profiles
  set digit_style = v_style, updated_at = now()
  where id = public.current_main_id();

  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
end;
$function$;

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
  if v_store is null or not (public.current_is_main() or public.current_has_full_access()) then
    raise exception 'فقط الحساب الرئيسي أو كامل الصلاحيات يمكن أن يحدّث الحالة' using errcode = '42501';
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

create or replace function public.review_order_stock(
  p_order_id uuid,
  p_decision text,
  p_evidence_type text default null,
  p_evidence_ref text default null,
  p_note text default ''
)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_uid uuid := auth.uid();
  v_store uuid := public.current_main_id();
  v_order public.orders%rowtype;
  v_state text;
  v_latest_review public.order_stock_review_log%rowtype;
  v_decision text := btrim(coalesce(p_decision, ''));
  v_evidence_type text := nullif(btrim(coalesce(p_evidence_type, '')), '');
  v_evidence_ref text := nullif(btrim(coalesce(p_evidence_ref, '')), '');
  v_note text := btrim(coalesce(p_note, ''));
begin
  if v_uid is null or v_store is null or not (public.current_is_main() or public.current_has_full_access()) then
    raise exception 'فقط الحساب الرئيسي أو كامل الصلاحيات يمكن مراجعة مخزون الفاتورة' using errcode = '42501';
  end if;

  if v_decision not in ('keep_unknown', 'deducted', 'restored', 'not_deducted') then
    raise exception 'قرار مراجعة المخزون غير صالح';
  end if;
  if char_length(v_note) > 2000 then
    raise exception 'ملاحظة المراجعة طويلة جداً';
  end if;
  if v_evidence_type is not null and v_evidence_type not in ('review_note', 'physical_count', 'documented_review') then
    raise exception 'نوع دليل المراجعة غير صالح';
  end if;
  if (v_evidence_type is null) <> (v_evidence_ref is null) then
    raise exception 'يجب إدخال نوع الدليل ومرجعه معاً';
  end if;
  if v_evidence_ref is not null and char_length(v_evidence_ref) > 500 then
    raise exception 'مرجع الدليل طويل جداً';
  end if;
  if v_decision <> 'keep_unknown' then
    if v_evidence_type not in ('physical_count', 'documented_review') or v_evidence_ref is null then
      raise exception 'التسوية تتطلب دليلاً موثّقاً: جرد فعلي أو مراجعة موثقة بمرجع';
    end if;
  elsif v_evidence_type is not null and v_evidence_type <> 'review_note' then
    raise exception 'عند الإبقاء على unknown يمكن استخدام ملاحظة مراجعة فقط';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and store_id = v_store
  for update;
  if not found then
    raise exception 'الفاتورة غير موجودة في هذا المتجر' using errcode = '42501';
  end if;

  select coalesce((select s.state from public.order_stock_states s where s.order_id = p_order_id), 'unknown')
  into v_state;

  -- A resolved audit decision is permanent even if another privileged path
  -- subsequently changes the current state through the normal state machine.
  -- Repeating the exact same resolution is an idempotent no-op; a different
  -- decision/evidence payload is rejected rather than rewriting the audit.
  -- The reviewer is part of retry identity: another reviewer can never hide
  -- behind an earlier reviewer's identical audit row.
  if v_state <> 'unknown' or exists (
    select 1 from public.order_stock_review_log l
    where l.order_id = p_order_id and l.review_status = 'resolved'
  ) then
    select * into v_latest_review
    from public.order_stock_review_log l
    where l.order_id = p_order_id and l.review_status = 'resolved'
    order by l.reviewed_at desc, l.id desc
    limit 1;
    if v_state = v_decision
       and v_latest_review.id is not null
       and v_latest_review.reviewed_by = v_uid
       and v_latest_review.decision = v_decision
       and v_latest_review.evidence_type is not distinct from v_evidence_type
       and v_latest_review.evidence_ref is not distinct from v_evidence_ref
       and v_latest_review.note = v_note then
      return;
    end if;
    raise exception 'تمت تسوية حالة مخزون هذه الفاتورة مسبقاً';
  end if;

  if not exists (
    select 1 from public.order_items oi
    where oi.order_id = p_order_id and oi.store_id = v_order.store_id
  ) or exists (
    select 1
    from public.order_items oi
    left join public.products p on p.id = oi.product_id
    where oi.order_id = p_order_id
      and (
        oi.store_id is distinct from v_order.store_id
        or oi.product_id is null
        or oi.quantity is null
        or oi.quantity <= 0
        or p.id is null
        or p.store_id is distinct from v_order.store_id
      )
  ) then
    raise exception 'بنود الفاتورة غير مكتملة أو غير صالحة؛ تبقى الحالة unknown';
  end if;

  if v_decision = 'keep_unknown' then
    -- Do not create duplicate rows for this reviewer's identical retry. A
    -- different reviewer's identical note is a distinct append-only review.
    if exists (
      select 1 from public.order_stock_review_log l
      where l.order_id = p_order_id
        and l.reviewed_by = v_uid
        and l.decision = 'keep_unknown'
        and l.evidence_type is not distinct from v_evidence_type
        and l.evidence_ref is not distinct from v_evidence_ref
        and l.note = v_note
    ) then
      return;
    end if;

    insert into public.order_stock_review_log (
      order_id, order_number, store_id, reviewed_by, review_status, decision,
      evidence_type, evidence_ref, note, previous_state, new_state, stock_changed
    ) values (
      p_order_id, v_order.order_number, v_store, v_uid, 'pending', 'keep_unknown',
      v_evidence_type, v_evidence_ref, v_note, 'unknown', 'unknown', false
    );
    return;
  end if;

  -- Keep the same invoice/status invariants as update_order_status. This RPC
  -- resolves provenance only; it never adds or subtracts product stock.
  if (v_decision = 'deducted' and v_order.status = 'cancelled')
     or (v_decision = 'restored' and v_order.status <> 'cancelled') then
    raise exception 'حالة الفاتورة والقرار غير متطابقين؛ تبقى الحالة unknown';
  end if;

  insert into public.order_stock_states (order_id, state, updated_at)
  values (p_order_id, v_decision, now())
  on conflict (order_id) do update
    set state = excluded.state, updated_at = excluded.updated_at;

  insert into public.order_stock_review_log (
    order_id, order_number, store_id, reviewed_by, review_status, decision,
    evidence_type, evidence_ref, note, previous_state, new_state, stock_changed
  ) values (
    p_order_id, v_order.order_number, v_store, v_uid, 'resolved', v_decision,
    v_evidence_type, v_evidence_ref, v_note, v_state, v_decision, false
  );
end;
$function$;

revoke all on function public.set_prices_enabled(boolean) from public, anon;
grant execute on function public.set_prices_enabled(boolean) to authenticated;
revoke all on function public.set_digit_style(text) from public, anon;
grant execute on function public.set_digit_style(text) to authenticated;
revoke all on function public.update_order_status(uuid, text) from public, anon;
grant execute on function public.update_order_status(uuid, text) to authenticated;
revoke all on function public.review_order_stock(uuid, text, text, text, text) from public, anon;
grant execute on function public.review_order_stock(uuid, text, text, text, text) to authenticated;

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
