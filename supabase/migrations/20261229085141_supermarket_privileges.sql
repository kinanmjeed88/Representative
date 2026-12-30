-- Table grants are separate from RLS. Without these grants the PostgREST API
-- roles cannot execute the Flutter queries even when RLS policies allow them.
grant usage on schema public to authenticated, anon;
grant select, insert, update, delete on
  public.profiles, public.products, public.customers,
  public.orders, public.order_items, public.notifications
  to authenticated;
revoke all on
  public.profiles, public.products, public.customers,
  public.orders, public.order_items, public.notifications
  from anon;
