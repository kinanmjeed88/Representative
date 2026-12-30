-- Revoke table-level privileges that RLS cannot restrict.
-- TRUNCATE bypasses row-level security, so an authenticated secondary account
-- could otherwise erase an entire store table. REFERENCES and TRIGGER are not
-- used by the app and are removed for least privilege.
-- DML privileges (SELECT/INSERT/UPDATE/DELETE) are intentionally untouched:
-- the app and RLS policies depend on them. No data is modified.

revoke truncate, references, trigger on table
  public.profiles,
  public.products,
  public.customers,
  public.orders,
  public.order_items,
  public.notifications
from authenticated, anon;
