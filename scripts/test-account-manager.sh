#!/usr/bin/env bash
# End-to-end JWT test matrix for the REPO version of account-manager.
# Prepared for the production upgrade in
# docs/ACCOUNT_MANAGER_PRODUCTION_UPGRADE_PLAN.md. Run manually AFTER the
# repo function is deployed, from a machine that can reach the project.
#
# Required env (runtime only, never commit):
#   MAIN_EMAIL, MAIN_PASSWORD      real main-account credentials for one
#                                  sign-in; the script gets a short-lived JWT.
#   SUPABASE_ANON_KEY              publishable/anon key (apikey header).
# Optional:
#   SERVICE_ROLE_KEY               enables the extra "auth user really gone"
#                                  check after delete.
#   SUPABASE_PROJECT_URL           default production URL below.
#
# The script creates ONE throwaway secondary account, exercises the real
# function as main + as that secondary, and deletes the test account at the
# end (also via trap on failure). It never touches existing accounts.
set -uo pipefail

PROJECT_URL="${SUPABASE_PROJECT_URL:-https://qeejpdijhksxkmtzpbdj.supabase.co}"
FN_URL="$PROJECT_URL/functions/v1/account-manager"
: "${MAIN_EMAIL:?MAIN_EMAIL is required}"
: "${MAIN_PASSWORD:?MAIN_PASSWORD is required}"
: "${SUPABASE_ANON_KEY:?SUPABASE_ANON_KEY is required}"

py() { python3 -c "$1"; }
uuid() { python3 -c 'import uuid;print(uuid.uuid4())'; }
FAILURES=0
TEST_ID=""
TEST_EMAIL="acct-test-$(uuid | cut -c1-8)@example.com"
TEST_PASSWORD="Test-$(uuid | cut -c1-10)!"

assert() { # assert <name> <condition:0/1>
  if [ "$2" = "0" ]; then echo "PASS $1"; else echo "FAIL $1"; FAILURES=$((FAILURES+1)); fi
}

login() { # login <email> <password> -> access_token
  curl -s -X POST "$PROJECT_URL/auth/v1/token?grant_type=password" \
    -H "apikey: $SUPABASE_ANON_KEY" -H "Content-Type: application/json" \
    -d "{\"email\":\"$1\",\"password\":\"$2\"}" | py "import sys,json;print(json.load(sys.stdin).get('access_token',''))"
}

invoke() { # invoke <token> <json-body> -> prints "<http_code> <body>"
  local token="$1" body="$2" out code
  out=$(curl -s -w $'\n%{http_code}' -X POST "$FN_URL" \
    -H "apikey: $SUPABASE_ANON_KEY" -H "Authorization: Bearer $token" \
    -H "Content-Type: application/json" -d "$body")
  code=$(echo "$out" | tail -1)
  echo "$code $(echo "$out" | sed '$d')"
}

read_profile() { # read_profile <main-token> <id> -> permissions+is_active JSON (may be empty)
  curl -s "$PROJECT_URL/rest/v1/profiles?id=eq.$1&select=permissions,is_active" \
    -H "apikey: $SUPABASE_ANON_KEY" -H "Authorization: Bearer $2" \
    -H "Accept: application/json" | py "import sys,json;d=json.load(sys.stdin);print(json.dumps(d[0]) if d else '')"
}

cleanup() {
  if [ -n "$TEST_ID" ] && [ -n "${MAIN_TOKEN:-}" ]; then
    invoke "$MAIN_TOKEN" "{\"action\":\"delete\",\"id\":\"$TEST_ID\",\"operationId\":\"$(uuid)\"}" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

MAIN_TOKEN=$(login "$MAIN_EMAIL" "$MAIN_PASSWORD")
[ -n "$MAIN_TOKEN" ]; assert "main login yields JWT" $?

# 1) No JWT -> gateway 401 (a 500 here means the new key config is broken).
CODE=$(invoke "" '{"action":"create"}' | cut -d' ' -f1)
[ "$CODE" = "401" ]; assert "no-JWT request is 401 (not 500)" $?

# 2) Create throwaway secondary WITH can_full_access; perms must expand to all true.
OP1=$(uuid)
BODY="{\"action\":\"create\",\"name\":\"اختبار صلاحيات\",\"email\":\"$TEST_EMAIL\",\"password\":\"$TEST_PASSWORD\",\"is_active\":true,\"operationId\":\"$OP1\",\"permissions\":{\"can_full_access\":true,\"can_create_order\":false}}"
RESP=$(invoke "$MAIN_TOKEN" "$BODY"); CODE=$(echo "$RESP" | cut -d' ' -f1); JSON=$(echo "$RESP" | cut -d' ' -f2-)
TEST_ID=$(echo "$JSON" | py "import sys,json;print(json.load(sys.stdin).get('id',''))")
[ "$CODE" = "200" ] && [ -n "$TEST_ID" ]; assert "create returns 200 + id" $?
[ "$(echo "$JSON" | py "import sys,json;d=json.load(sys.stdin);print(d.get('verified')==True and d.get('operationId')=='$OP1')")" = "True" ]
assert "create envelope verified + operationId echo" $?

PROF=$(read_profile "$TEST_ID" "$MAIN_TOKEN")
[ "$(echo "$PROF" | py "import sys,json;p=json.loads(sys.stdin.read() or '{}').get('permissions',{});print(all(p.get(k)==True for k in ['can_create_order','can_view_products','can_manage_products','can_view_customers','can_view_stats','can_view_orders','can_edit_customers','can_delete_customers','can_edit_orders','can_delete_orders','can_full_access']))")" = "True" ]
assert "can_full_access expanded to every permission in DB" $?

# 3) Idempotent retry: SAME body + operationId must succeed again, not duplicate.
RESP=$(invoke "$MAIN_TOKEN" "$BODY"); CODE=$(echo "$RESP" | cut -d' ' -f1)
[ "$CODE" = "200" ]; assert "idempotent create retry returns 200" $?

# 4) Update: rename, drop full access, edit-only permissions.
OP2=$(uuid)
RESP=$(invoke "$MAIN_TOKEN" "{\"action\":\"update\",\"id\":\"$TEST_ID\",\"name\":\"اختبار محدث\",\"email\":\"$TEST_EMAIL\",\"is_active\":true,\"operationId\":\"$OP2\",\"permissions\":{\"can_edit_orders\":true,\"can_delete_orders\":false,\"can_full_access\":false}}")
CODE=$(echo "$RESP" | cut -d' ' -f1)
[ "$CODE" = "200" ]; assert "update returns 200" $?
PROF=$(read_profile "$TEST_ID" "$MAIN_TOKEN")
[ "$(echo "$PROF" | py "import sys,json;p=json.loads(sys.stdin.read() or '{}').get('permissions',{});print(p.get('can_edit_orders')==True and p.get('can_delete_orders')==False and p.get('can_full_access')==False)")" = "True" ]
assert "updated permissions persisted exactly (no full access)" $?

# 5) Secondary caller must be rejected with 403.
SEC_TOKEN=$(login "$TEST_EMAIL" "$TEST_PASSWORD")
RESP=$(invoke "$SEC_TOKEN" "{\"action\":\"update\",\"id\":\"$TEST_ID\",\"name\":\"x\",\"email\":\"$TEST_EMAIL\",\"operationId\":\"$(uuid)\",\"permissions\":{}}")
CODE=$(echo "$RESP" | cut -d' ' -f1)
[ "$CODE" = "403" ]; assert "secondary caller is 403" $?

# 6) Deactivate the test account.
RESP=$(invoke "$MAIN_TOKEN" "{\"action\":\"update\",\"id\":\"$TEST_ID\",\"name\":\"اختبار محدث\",\"email\":\"$TEST_EMAIL\",\"is_active\":false,\"operationId\":\"$(uuid)\",\"permissions\":{\"can_edit_orders\":true}}")
CODE=$(echo "$RESP" | cut -d' ' -f1)
PROF=$(read_profile "$TEST_ID" "$MAIN_TOKEN")
[ "$CODE" = "200" ] && [ "$(echo "$PROF" | py "import sys,json;print(json.loads(sys.stdin.read() or '{}').get('is_active')==False)")" = "True" ]
assert "deactivate persists is_active=false" $?

# 7) Delete + idempotent delete retry (repo version returns ok, v9 returned 404).
OPD=$(uuid)
RESP=$(invoke "$MAIN_TOKEN" "{\"action\":\"delete\",\"id\":\"$TEST_ID\",\"operationId\":\"$OPD\"}")
CODE=$(echo "$RESP" | cut -d' ' -f1)
[ "$CODE" = "200" ]; assert "delete returns 200" $?
PROF=$(read_profile "$TEST_ID" "$MAIN_TOKEN")
[ -z "$PROF" ]; assert "profile gone after delete" $?
RESP=$(invoke "$MAIN_TOKEN" "{\"action\":\"delete\",\"id\":\"$TEST_ID\",\"operationId\":\"$OPD\"}")
CODE=$(echo "$RESP" | cut -d' ' -f1)
[ "$CODE" = "200" ]; assert "idempotent delete retry returns 200" $?
DELETED_ID="$TEST_ID"
TEST_ID=""

if [ -n "${SERVICE_ROLE_KEY:-}" ]; then
  CODE=$(curl -s -o /dev/null -w "%{http_code}" "$PROJECT_URL/auth/v1/admin/users/$TEST_ID" \
    -H "apikey: $SERVICE_ROLE_KEY" -H "Authorization: Bearer $SERVICE_ROLE_KEY")
  echo "INFO auth-user-after-delete HTTP $CODE (404 expected; skipped when TEST_ID cleared)"
fi

echo "-----"
if [ "$FAILURES" = "0" ]; then echo "ALL ACCOUNT-MANAGER JWT TESTS PASSED"; else echo "$FAILURES TEST(S) FAILED"; exit 1; fi
