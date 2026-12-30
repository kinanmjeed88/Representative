-- The account-manager Edge Function uses PostgREST with service_role. RLS is
-- bypassed for this role, but PostgreSQL table privileges are still required.
grant usage on schema public to service_role;
grant select, insert, update, delete on
  public.profiles, public.products, public.customers,
  public.orders, public.order_items, public.notifications
  to service_role;
