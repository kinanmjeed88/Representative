-- Corrective: fix previous/new state values in the resolved audit insert
-- of review_order_stock. The applied fix_review_order_stock_resolved_insert
-- migration restored 'resolved'/v_decision but wrote literal
-- 'unknown','unknown' for previous_state/new_state instead of
-- v_state/v_decision. This replaces exactly that values tuple inside the
-- stored function definition; on a clean replay (where the previous
-- migration already has the correct tuple) it is a no-op.

do $do$
declare
  v_def text;
begin
  select pg_get_functiondef(p.oid) into v_def
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'review_order_stock';
  if v_def is null then
    raise exception 'review_order_stock not found';
  end if;
  if position('''pending'', ''keep_unknown''' in v_def) = 0 then
    raise exception 'unexpected review_order_stock body (keep_unknown branch)';
  end if;
  v_def := replace(
    v_def,
    '''resolved'', v_decision,
    v_evidence_type, v_evidence_ref, v_note, ''unknown'', ''unknown'', false',
    '''resolved'', v_decision,
    v_evidence_type, v_evidence_ref, v_note, v_state, v_decision, false'
  );
  if position('v_note, v_state, v_decision, false' in v_def) = 0 then
    raise exception 'resolved values pattern not fixed';
  end if;
  execute v_def;
end
$do$;
