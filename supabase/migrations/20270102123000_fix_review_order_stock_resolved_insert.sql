-- Corrective: restore the resolved-branch audit insert in review_order_stock.
-- The product_images_and_full_access migration was applied to production with
-- a transcription error in this function's final insert (pending/keep_unknown
-- instead of resolved/v_decision). This file is exactly that function's repo
-- definition (same main-or-full-access gate); no data is changed.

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

revoke all on function public.review_order_stock(uuid, text, text, text, text) from public, anon;
grant execute on function public.review_order_stock(uuid, text, text, text, text) to authenticated;
