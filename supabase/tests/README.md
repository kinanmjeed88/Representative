# Isolated database regression tests

These tests never connect to the real Supabase project. They use synthetic
profiles and a test `auth.uid()` function.

## PGlite

`current_main_id_rls_test.cjs` applies the parent-profile fix to an isolated
PGlite database and verifies inactive/deleted-parent and cross-store behavior.

`invoice_stock_test.cjs` replays the migration chain and runs 44 checks covering
invoice stock states, both explicit deletion choices, customer deletion,
permissions, identity preservation, unknown-state fail-closed behavior,
transaction rollback, reviewer-scoped retries, malformed items, append-only
RLS, temporary-grant API denial, and store-wide digit-style defaults/RPC/RLS.
PGlite is single-user/single-connection, so it is not a concurrency test.

From the repository root, with Node.js:

```sh
npm ci --prefix supabase/tests
npm --prefix supabase/tests run test:current-main-id
npm --prefix supabase/tests run test:invoice-stock
```

The PGlite harness strips only the unavailable `pgcrypto` extension statement;
it does not skip any executable migration or replace the stock functions under
test. The comments-only `20261230223000` deprecation notice is explicitly excluded.

## Real Postgres integration

`invoice_stock_concurrency_test.cjs` and `account_operation_claim_test.cjs`
require a **fresh, disposable PostgreSQL database** and independent connections.
They apply the local migrations and check, respectively, concurrent stock
retries/choices (4 checks) and atomic operation claims (13 checks), including
fencing, release, caller/request binding conflicts, RLS, and rollback. CI runs
these tests against separate `postgres:17` services in
`.github/workflows/build.yml`; never reuse one database for both commands.

From the repository root, set `TEST_DATABASE_URL` to the disposable database and
use a separate database from any real project:

```sh
TEST_DATABASE_URL=postgres://postgres:postgres@127.0.0.1:5432/representative_test \
  npm --prefix supabase/tests run test:invoice-stock-concurrency
TEST_DATABASE_URL=postgres://postgres:postgres@127.0.0.1:5433/representative_claims \
  npm --prefix supabase/tests run test:account-operation-claims
```

Each command requires its own fresh database because the tests create roles and
schema objects. Do not point either command at a database containing real data.

`edge_password_smoke.mjs` runs both Edge Functions with Deno against a stateful
local stub of Supabase REST/Auth/operation bindings (127.0.0.1 only, dummy keys).
It checks that 5 characters are rejected and 6 and 8 characters are accepted.
For `account-manager`, it also covers current default secret/publishable keys,
legacy user-key fallback, and a secret-only environment without a user key.
It also asserts main-account-settings legacy headers. Admin calls use `apikey`
only, user verification retains the user JWT, and missing or secret-only user
credentials fail closed. From the repository root run it with:

```sh
DENO_BIN=deno node supabase/tests/edge_password_smoke.mjs
```

`account_manager_update_test.mjs` runs the real `account-manager` source against
a stateful local Auth/REST stub. Its 51 scenarios cover successful create and
idempotent updates/deletes, complete profile verification, profile and network
failures, old-email restoration and restoration failure, duplicate/invalid
email, authorization, password ordering, create cleanup, malformed responses,
and retry after partial completion, including a client-style retry after the
app response is lost and operation-binding mismatches. Three concurrency
regressions verify one claimant and no duplicate Auth/Profile writes for
concurrent Create, Update, and Delete with the same operation ID. It also checks
that ambiguous Create/Delete states are marked for reconciliation and that
completed rows require a verified result. A separate check also rejects password leaks in
logs. These are stub regressions, not proof of
deployed Supabase, Auth, Profiles, or RLS behavior. The stub does exercise
cross-request retry behavior, but it is not a real-backend idempotency proof.
It never contacts production and uses dummy credentials only. From the
repository root run it with:

```sh
npm exec --yes --package=deno -- node supabase/tests/account_manager_update_test.mjs
```

`account_operation_idempotency_test.cjs` checks the local
`20261230240000_account_operation_idempotency.sql` binding table in isolated
PGlite: six checks cover persistence, completion constraints, primary-key
uniqueness, request-hash validation, and authenticated-role RLS denial. Run it
with `npm --prefix supabase/tests run test:account-operations`. This is not a
real PostgreSQL or Supabase deployment test.

`account_operation_claim_test.cjs` runs the same migration on real PostgreSQL
and adds 13 checks for atomic compare-and-swap claims, claim-owner fencing,
release/retry, caller/request reuse rejection, concurrent inserts, API RLS,
transaction rollback, and completion/reconciliation races. It requires
`TEST_DATABASE_URL` and a fresh disposable database; it is not a Supabase Auth
or hosted PostgREST test.

The migration replay in the PGlite/Postgres tests reads the local migration
files except `20261230223000_cancel_order_stock_and_edit_guard.sql`, which is a
comments-only deprecation notice and must not be applied. The reviewed stock
implementation is `20261230235900`. Source-only files that are absent from the
remote migration history are not evidence that those files were applied to
Supabase. No fresh read-back of the original project's migration history was
performed for the production project. On the isolated test project
`hfqpmqvoowauesnwqgcn`, those three migration names appear in the remote history
(`20261230240000` as `20270101160236`), and `account_operations` exists; this
is not a content comparison or proof of production application or hosted
Auth/RLS. The test project has a separate registry/read-back status documented
in `README.md`; it is not the production project.

## Verified isolated results for the current source

The current source passed both Deno type checks, `password_test.ts` (5/5), the
account-manager stub suite (51 scenarios plus the password-log check; 52 `PASS`
lines total), the Edge password smoke suite (13/13, including current default
keys, legacy user-key fallback, main-account-settings legacy headers, and
fail-closed secret-only configuration), PGlite operation checks
(6/6), and PGlite invoice/stock checks (44/44, including digit-style RPC/RLS). Fresh disposable PostgreSQL 17.12 runs
also passed the 13 claim checks, 6 idempotency checks, 43 stock checks, 4
concurrency checks, and the current-main assertions; a local PostgREST
claim/RLS harness passed 6/6. The stock replay explicitly excludes the
comments-only `20261230223000` deprecation notice. These are isolated test
results, not hosted Supabase Auth/RLS/deployment verification. Flutter tests,
APK and Windows builds passed in CI on commit `6a1cc97` (runs `53178499754`
and `53178504485`); they were not run locally because the local Flutter/Dart
toolchain is incomplete.
