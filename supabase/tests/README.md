# Isolated database regression tests

These tests never connect to the real Supabase project. They use synthetic
profiles and a test `auth.uid()` function.

## PGlite

`current_main_id_rls_test.cjs` applies the parent-profile fix to an isolated
PGlite database and verifies inactive/deleted-parent and cross-store behavior.

`invoice_stock_test.cjs` replays the migration chain and covers invoice stock
states, both explicit deletion choices, customer deletion, permissions, identity
preservation, unknown-state fail-closed behavior, and transaction rollback.
PGlite is single-user/single-connection, so it is not a concurrency test.

From this directory, with Node.js:

```sh
npm ci --ignore-scripts --no-audit --no-fund
npm run test:current-main-id
npm run test:invoice-stock
```

The PGlite harness strips only the unavailable `pgcrypto` extension statement;
it does not skip any migration or replace the stock functions under test.

## Real Postgres concurrency

`invoice_stock_concurrency_test.cjs` requires a **fresh, disposable PostgreSQL
database** and two independent connections. It applies the same migrations and
checks concurrent identical delete retries, cancellation versus deletion, and
conflicting stock choices. CI runs it against the `postgres:17` service in
`.github/workflows/build.yml`.

To run it manually, set `TEST_DATABASE_URL` to the disposable database and use a
separate database from any real project:

```sh
TEST_DATABASE_URL=postgres://postgres:postgres@127.0.0.1:5432/representative_test \
  npm run test:invoice-stock-concurrency
```

The test creates test roles, an `auth` schema, and a publication. Do not point it
at a database containing real data.

`edge_password_smoke.mjs` runs both Edge Functions with Deno against a local stub
of Supabase REST/Auth (127.0.0.1 only, dummy key). It checks that 5 characters are
rejected and 6 and 8 characters are accepted. Run it with:

```sh
DENO_BIN=deno node supabase/tests/edge_password_smoke.mjs
```
