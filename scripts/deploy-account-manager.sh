#!/usr/bin/env bash
# Deploy the REPOSITORY version of account-manager to production with the
# official Supabase CLI (exact file bytes from supabase/functions/, no manual
# text transfer). Prepared for the approved upgrade in
# docs/ACCOUNT_MANAGER_PRODUCTION_UPGRADE_PLAN.md — run manually only.
#
# Prerequisite: export SUPABASE_ACCESS_TOKEN (Dashboard > Account > Access
# Tokens). Never paste the token into chat, git, or this file.
# Prerequisite: migration 20261230240000_account_operation_idempotency must
# already be applied to the production project (the function fails closed
# without the account_operations table).
set -euo pipefail

PROJECT_REF="${SUPABASE_PROJECT_REF:-qeejpdijhksxkmtzpbdj}"
: "${SUPABASE_ACCESS_TOKEN:?SUPABASE_ACCESS_TOKEN is required (export it in your shell; never commit it)}"

cd "$(dirname "$0")/.."
test -f supabase/functions/account-manager/index.ts

echo "Deploying supabase/functions/account-manager/index.ts -> project $PROJECT_REF"
echo "verify_jwt stays enabled (defaults); do not add --no-verify-jwt."
echo "CLI v3 syntax verified: --remote=<ref>; --use-api bundles server-side (no local Docker)."
echo "Interactive confirmation is expected locally; set SUPABASE_YES=1 only for automation (CI)."
npx -y supabase@latest functions deploy account-manager --remote="$PROJECT_REF" --use-api

echo "Done. Verify afterwards:"
echo "  1. Dashboard > Edge Functions > account-manager: ACTIVE, new version, verify_jwt on."
echo "  2. Smoke: POST without JWT must be 401 (500 would mean broken key config)."
echo "  3. Run scripts/test-account-manager.sh with real main credentials."
echo "Rollback: docs/account-manager-v9.snapshot.ts (see header instructions there)."
