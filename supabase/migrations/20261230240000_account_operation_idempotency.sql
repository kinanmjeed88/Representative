-- Local-only binding for idempotent account-manager operations.
-- This migration is intentionally not applied to production by the review.
-- No FK to auth.users or profiles: the binding must survive account deletion.
create table public.account_operations (
  operation_id uuid primary key,
  caller_id uuid not null,
  action text not null check (action in ('create', 'update', 'delete')),
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  resource_id uuid not null,
  status text not null default 'pending' check (status in ('pending', 'completed')),
  result jsonb,
  created_at timestamptz not null default clock_timestamp(),
  completed_at timestamptz,
  claim_token uuid,
  claimed_at timestamptz,
  constraint account_operations_claim_state check (
    (claim_token is null and claimed_at is null)
    or
    (claim_token is not null and claimed_at is not null)
  ),
  constraint account_operations_completion_state check (
    (status = 'pending' and completed_at is null)
    or
    (status = 'completed' and completed_at is not null)
  )
);

alter table public.account_operations enable row level security;
revoke all on table public.account_operations from public, anon, authenticated;
grant select, insert, update on table public.account_operations to service_role;

-- The Edge Function uses service_role. Client API roles must never read or
-- forge an operation binding or its verified result.
create policy account_operations_deny_api on public.account_operations
  for all to authenticated using (false) with check (false);
