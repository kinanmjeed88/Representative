# Isolated database regression tests

`edge_password_smoke.mjs` runs both Edge Functions with Deno against a local stub of
Supabase REST/Auth (127.0.0.1 only, dummy key). It checks that 5 characters are rejected
and 6 and 8 characters are accepted. Run it with:

```sh
DENO_BIN=deno node supabase/tests/edge_password_smoke.mjs
```

It never contacts the real project.

`current_main_id_rls_test.cjs` uses PGlite and synthetic profiles/customers only.
It proves the old parent-profile behavior, applies
`20261230161533_20261230110158_secure_parent_profile.sql`, and verifies that inactive or deleted
parents no longer expose their profile or store rows while active-parent and
cross-store behavior remains correct.

Run from this directory with Node.js:

```sh
npm install
npm run test:current-main-id
```

Do not run this test against a real Supabase project. It creates an isolated
`authenticated` role and mock `auth.uid()` in PGlite; it never connects to the
project's database.
