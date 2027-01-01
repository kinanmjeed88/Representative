-- Audited review and reconciliation for invoices whose stock provenance is unknown.
--
-- Reconciliation records a main-account decision and its evidence. It deliberately
-- does not update product stock: a balance change requires separate, verified
-- evidence and must never be inferred from an invoice total or a guessed state.
-- The order row lock serializes this operation with the existing stock state
-- machine, and the review log is append-only.

create table public.order_stock_review_log (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null,
  order_number bigint not null,
  store_id uuid not null,
  reviewed_by uuid not null,
  reviewed_at timestamptz not null default clock_timestamp(),
  review_status text not null check (review_status in ('pending', 'resolved')),
  decision text not null check (decision in ('keep_unknown', 'deducted', 'restored', 'not_deducted')),
  evidence_type text,
  evidence_ref text,
  note text not null default '',
  previous_state text not null check (previous_state in ('deducted', 'restored', 'not_deducted', 'unknown')),
  new_state text not null check (new_state in ('deducted', 'restored', 'not_deducted', 'unknown')),
  stock_changed boolean not null default false check (stock_changed = false),
  constraint order_stock_review_log_decision_state check (
    (decision = 'keep_unknown' and review_status = 'pending' and new_state = 'unknown')
    or
    (decision <> 'keep_unknown' and review_status = 'resolved' and new_state = decision)
  )
);

-- There is intentionally no FK from the audit log to orders. Deleting an invoice
-- must not erase the history of how its stock state was reviewed.
create index order_stock_review_log_order_idx
  on public.order_stock_review_log (order_id, reviewed_at desc, id desc);
create index order_stock_review_log_store_idx
  on public.order_stock_review_log (store_id, reviewed_at desc);

alter table public.order_stock_review_log enable row level security;
revoke all on table public.order_stock_review_log from public, anon, authenticated;
grant select on table public.order_stock_review_log to service_role;

create policy order_stock_review_log_deny_api on public.order_stock_review_log
  for all to authenticated using (false) with check (false);

create or replace function public.prevent_order_stock_review_log_change()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $function$
begin
  raise exception 'سجل مراجعة المخزون لا يمكن تعديله أو حذفه';
end;
$function$;

revoke all on function public.prevent_order_stock_review_log_change() from public, anon, authenticated;

create trigger order_stock_review_log_no_update_delete
  before update or delete on public.order_stock_review_log
  for each row execute function public.prevent_order_stock_review_log_change();

create trigger order_stock_review_log_no_truncate
  before truncate on public.order_stock_review_log
  for each statement execute function public.prevent_order_stock_review_log_change();

-- Read the invoice, its original item rows (including duplicate product lines),
-- current stock state, and the latest review. This RPC does not create or update
-- any row. Read access mirrors the existing orders/order_items select policy;
-- only the separate review RPC below can change a decision.
create or replace function public.get_order_stock_review(p_order_id uuid)
returns table (
  order_id uuid,
  order_number bigint,
  customer_name text,
  order_status text,
  stock_state text,
  items jsonb,
  review_status text,
  decision text,
  evidence_type text,
  evidence_ref text,
  note text,
  reviewed_by uuid,
  reviewed_by_name text,
  reviewed_at timestamptz
)
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_store uuid := public.current_main_id();
  v_order public.orders%rowtype;
  v_state text;
begin
  -- Statistics permission does not include permission to read invoices or
  -- their item rows. Do not broaden this security-definer RPC to stats-only
  -- secondary accounts: the response contains customer and item details.
  if v_store is null or not (
    public.current_is_main()
    or public.current_has_permission('can_view_orders')
    or public.current_has_permission('can_edit_orders')
    or public.current_has_permission('can_delete_orders')
  ) then
    raise exception 'لا تملك صلاحية عرض تفاصيل المخزون' using errcode = '42501';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and store_id = v_store;
  if not found then
    raise exception 'الفاتورة غير موجودة في هذا المتجر' using errcode = '42501';
  end if;

  select coalesce((select s.state from public.order_stock_states s where s.order_id = p_order_id), 'unknown')
  into v_state;

  return query
  select
    o.id,
    o.order_number,
    o.customer_name,
    o.status,
    v_state,
    coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', oi.id,
          'order_id', oi.order_id,
          'product_id', oi.product_id,
          'product_name', oi.product_name,
          'quantity', oi.quantity,
          'unit_price', oi.unit_price,
          'subtotal', oi.subtotal,
          'store_id', oi.store_id
        ) order by oi.product_name, oi.id
      )
      from public.order_items oi
      where oi.order_id = o.id and oi.store_id = o.store_id
    ), '[]'::jsonb),
    r.review_status,
    r.decision,
    r.evidence_type,
    r.evidence_ref,
    r.note,
    r.reviewed_by,
    coalesce(p.display_name, r.reviewed_by::text),
    r.reviewed_at
  from public.orders o
  left join lateral (
    select l.review_status, l.decision, l.evidence_type, l.evidence_ref,
           l.note, l.reviewed_by, l.reviewed_at
    from public.order_stock_review_log l
    where l.order_id = o.id
    order by l.reviewed_at desc, l.id desc
    limit 1
  ) r on true
  left join public.profiles p on p.id = r.reviewed_by
  where o.id = v_order.id and o.store_id = v_store;
end;
$function$;

revoke all on function public.get_order_stock_review(uuid) from public, anon;
grant execute on function public.get_order_stock_review(uuid) to authenticated;

-- Record a review or resolve an unknown state. A resolved decision requires a
-- documented evidence reference and is accepted only while the order row is
-- locked. Once resolved, another resolution is rejected; a repeated identical
-- keep_unknown review is an idempotent no-op. All writes share one transaction.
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
  if v_uid is null or v_store is null or not public.current_is_main() then
    raise exception 'فقط الحساب الرئيسي يمكن مراجعة مخزون الفاتورة' using errcode = '42501';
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

revoke all on function public.review_order_stock(uuid, text, text, text, text) from public, anon;
grant execute on function public.review_order_stock(uuid, text, text, text, text) to authenticated;
