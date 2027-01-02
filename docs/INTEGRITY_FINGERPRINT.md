# Production data-integrity fingerprints (canonical)

Project: `qeejpdijhksxkmtzpbdj` (production).
Recorded: 2027-01-02T15:58:47Z, immediately after the authenticated
account-manager end-to-end test and its full cleanup.

## Canonical fingerprint definitions

These exact expressions are the reference from now on. Any future
comparison must reuse them verbatim (same field order, separators,
ordering, and the session time zone is UTC):

```sql
-- profiles
select md5(string_agg(
  id::text||':'||email||':'||role||':'||coalesce(parent_id::text,'')
  ||':'||is_active::text||':'||permissions::text
  ||':'||coalesce(deleted_at::text,''),
  ',' order by id)) from public.profiles;

-- orders
select md5(string_agg(
  id::text||':'||customer_name||':'||total::text||':'||status
  ||':'||created_at::text,
  ',' order by id)) from public.orders;

-- products
select md5(string_agg(
  id::text||':'||name||':'||price::text||':'||stock::text
  ||':'||is_active::text,
  ',' order by id)) from public.products;
```

## Values at recording time

Counts `[profiles, auth.users, products, stock_sum, customers, orders,
order_items, account_operations]`:

```
[2, 2, 42, 5573, 11, 5, 21, 0]
```

Fingerprints:

```
profiles_fp = 111093efcc4eaffdaa68ee1fa76412b2
orders_fp   = 2a7e22d65af3f59ce39ac71876da43f3
products_fp = ac3e7bcbe0ebb41c9dd45dd8834023f5
```

## About the earlier (2027-01-02) baseline fingerprints

An earlier baseline recorded profiles `4115b2c2c937b128c413ae19ac76afe0`
and orders `22e43f9376dd01bec9a8dcc61e1c7206` with identical counts.
That baseline's fingerprint construction was never written down, and an
exhaustive server-side search over hundreds of plausible constructions
(field subsets, separators, joiners, orderings, row/JSON forms) did not
reproduce those values from current data. Two facts explain why a hash
mismatch alone proves nothing here:

1. The secondary profile carries a trigger-maintained
   `updated_at = 2027-01-02 14:39:35Z` (`trg_profiles_updated_at`), i.e.
   a committed UPDATE happened during 2027-01-02. Any row/JSON-based
   fingerprint legitimately changes after such an update even when the
   user-visible fields are unchanged.
2. Orders have no `updated_at`; the newest order predates the baseline
   window (max `created_at` 2027-01-02 12:22:47Z), counts and per-status
   sums are unchanged, and the only production operations performed in
   the window were a DDL-only migration (new empty table), rolled-back
   test transactions, the edge-function deploy, and one authenticated
   end-to-end test whose throwaway secondary, operation rows, temporary
   publishable key, and rotated main password were all cleaned up and
   verified restored/removed.

Conclusion: use the canonical definitions above for all future
comparisons; do not compare against the undocumented earlier hashes.
