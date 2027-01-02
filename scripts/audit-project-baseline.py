#!/usr/bin/env python3
"""Audit the repository against docs/PROJECT_BASELINE.md.

Fails (exit 1) when any registered file, permission key, contract
marker, migration, workflow step, or tool disappears or drifts. Intentional
changes must update docs/PROJECT_BASELINE.md and this script in the same
commit. Run locally or via CI (Analyze job) before every merge.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

PERMISSION_KEYS = [
    "can_create_order",
    "can_view_products",
    "can_manage_products",
    "can_view_customers",
    "can_view_stats",
    "can_view_orders",
    "can_edit_customers",
    "can_delete_customers",
    "can_edit_orders",
    "can_delete_orders",
    "can_full_access",
]

LIB_FILES = [
    "lib/account_manager_response.dart",
    "lib/account_operation.dart",
    "lib/app_navigation.dart",
    "lib/app_state.dart",
    "lib/app_theme.dart",
    "lib/bundled_font.dart",
    "lib/config.dart",
    "lib/customer_form.dart",
    "lib/diagnostics.dart",
    "lib/digit_style.dart",
    "lib/invoice_actions.dart",
    "lib/invoice_pdf.dart",
    "lib/main.dart",
    "lib/models.dart",
    "lib/navigation.dart",
    "lib/notification_service.dart",
    "lib/password_policy.dart",
    "lib/pdf_text.dart",
    "lib/product_image.dart",
    "lib/quick_actions.dart",
    "lib/utils.dart",
    "lib/widgets.dart",
    "lib/screens/accounts_screen.dart",
    "lib/screens/auth_screen.dart",
    "lib/screens/customers_screen.dart",
    "lib/screens/home_screen.dart",
    "lib/screens/new_order_screen.dart",
    "lib/screens/notifications_screen.dart",
    "lib/screens/order_delete_dialog.dart",
    "lib/screens/order_detail_screen.dart",
    "lib/screens/orders_screen.dart",
    "lib/screens/products_screen.dart",
    "lib/screens/settings_screen.dart",
    "lib/screens/stock_choice_dialog.dart",
    "lib/screens/stock_review_dialog.dart",
]

MIGRATIONS = [
    "20261228203314_supermarket_schema.sql",
    "20261229053224_supermarket_app_refinements.sql",
    "20261229084555_supermarket_security_and_transactions.sql",
    "20261229085059_supermarket_hardening.sql",
    "20261229085141_supermarket_privileges.sql",
    "20261229090221_supermarket_service_role_privileges.sql",
    "20261229100552_single_main_account_20261229.sql",
    "20261229114730_store_preferences_and_signup_guard_20261229.sql",
    "20261229215145_customer_invoice_management_20261229.sql",
    "20261230110157_customer_autocomplete_identity_20261230.sql",
    "20261230161533_20261230110158_secure_parent_profile.sql",
    "20261230173407_revoke_destructive_table_privileges.sql",
    "20261230223000_cancel_order_stock_and_edit_guard.sql",
    "20261230235900_invoice_stock_choice_and_state.sql",
    "20261230235901_unknown_stock_review.sql",
    "20261230235902_store_digit_style.sql",
    "20261230240000_account_operation_idempotency.sql",
    "20270102120000_product_images_and_full_access.sql",
    "20270102123000_fix_review_order_stock_resolved_insert.sql",
    "20270102124500_fix_review_order_stock_resolved_values.sql",
    "20270102125000_product_images_storage_bucket.sql",
]

DART_TESTS = [
    "account_manager_response_test.dart",
    "account_operation_test.dart",
    "app_state_connection_regression_test.dart",
    "app_state_mutation_regression_test.dart",
    "app_state_notifications_regression_test.dart",
    "app_state_regression_test.dart",
    "app_state_session_regression_test.dart",
    "app_state_stats_regression_test.dart",
    "audit_fixes_test.dart",
    "customer_autocomplete_test.dart",
    "customer_rules_test.dart",
    "diagnostics_test.dart",
    "digit_style_test.dart",
    "invoice_actions_test.dart",
    "invoice_pdf_test.dart",
    "models_test.dart",
    "notification_delivery_test.dart",
    "order_delete_dialog_test.dart",
    "order_form_test.dart",
    "password_policy_test.dart",
    "platform_compat_test.dart",
    "product_images_permissions_test.dart",
    "settings_digit_style_test.dart",
    "stock_review_dialog_test.dart",
    "top_bar_test.dart",
    "ui_test.dart",
]

SUPABASE_TESTS = [
    "account_manager_update_test.mjs",
    "account_operation_claim_test.cjs",
    "account_operation_idempotency_test.cjs",
    "current_main_id_rls_test.cjs",
    "edge_password_smoke.mjs",
    "invoice_stock_concurrency_test.cjs",
    "invoice_stock_test.cjs",
    "package.json",
    "package-lock.json",
    "README.md",
]

REQUIRED_FILES = (
    LIB_FILES
    + [
        "pubspec.yaml",
        "README.md",
        "AUDIT.md",
        "assets/fonts/Amiri-Regular.ttf",
        "assets/fonts/Amiri-Bold.ttf",
        "assets/images/store_icon.png",
        "supabase/functions/account-manager/index.ts",
        "supabase/functions/main-account-settings/index.ts",
        "supabase/functions/_shared/password.ts",
        "supabase/functions/_shared/password_test.ts",
        "scripts/deploy-account-manager.sh",
        "scripts/test-account-manager.sh",
        "scripts/audit-project-baseline.py",
        ".github/workflows/build.yml",
        ".github/workflows/deploy-supabase-functions.yml",
        ".github/scripts/annotate_failure.py",
        "docs/PROJECT_BASELINE.md",
        "docs/INTEGRITY_FINGERPRINT.md",
        "docs/ACCOUNT_MANAGER_PRODUCTION_UPGRADE_PLAN.md",
        "docs/PRODUCT_IMAGES_AND_PERMISSIONS_PLAN.md",
        "docs/STOCK_REVIEW_AND_DIGIT_STYLE_PLAN.md",
        "docs/FIELD_TESTS.md",
        "docs/account-manager-v9.snapshot.ts",
    ]
    + [f"supabase/migrations/{name}" for name in MIGRATIONS]
    + [f"test/{name}" for name in DART_TESTS]
    + [f"supabase/tests/{name}" for name in SUPABASE_TESTS]
)

failures = []
cache = {}


def read(rel):
    if rel not in cache:
        path = ROOT / rel
        cache[rel] = path.read_text(encoding="utf-8", errors="ignore") if path.is_file() else None
    return cache[rel]


def check_file(rel):
    if not (ROOT / rel).is_file():
        failures.append(f"missing registered file: {rel}")


def check_contains(rel, needle, label):
    text = read(rel)
    if text is None:
        failures.append(f"missing file for content check ({label}): {rel}")
    elif needle not in text:
        failures.append(f"missing marker ({label}): {needle!r} in {rel}")


def check_int(pattern, rel, label):
    text = read(rel)
    if text is None:
        failures.append(f"missing file for int check ({label}): {rel}")
        return None
    match = re.search(pattern, text)
    if not match:
        failures.append(f"int marker not found ({label}) in {rel}")
        return None
    return int(match.group(1))


WATCHED_DIRS = [
    ("lib", "*.dart"),
    ("test", "*.dart"),
    ("supabase/migrations", "*.sql"),
    ("supabase/functions", "*.ts"),
    ("scripts", "*"),
    (".github/workflows", "*.yml"),
    (".github/scripts", "*.py"),
]
warnings = []


def check_unregistered_files():
    """New code files must be registered in the baseline in the same commit."""
    registered = set(REQUIRED_FILES)
    for dirname, pattern in WATCHED_DIRS:
        for path in sorted((ROOT / dirname).rglob(pattern)):
            if path.is_file():
                rel = path.relative_to(ROOT).as_posix()
                if rel not in registered:
                    failures.append(f"unregistered file: {rel} (register it in docs/PROJECT_BASELINE.md and this script)")
    for path in sorted((ROOT / "docs").rglob("*.md")):
        if path.is_file():
            rel = path.relative_to(ROOT).as_posix()
            if rel not in registered:
                warnings.append(f"unregistered doc (register in baseline): {rel}")


def main():
    for rel in REQUIRED_FILES:
        check_file(rel)
    check_unregistered_files()

    # Permission keys must exist in Dart config and in the Edge function.
    for key in PERMISSION_KEYS:
        check_contains("lib/config.dart", f"'{key}'", f"permission key {key}")
        check_contains("supabase/functions/account-manager/index.ts", f'"{key}"', f"permission key {key}")

    # Canonical integrity metric names must stay pinned in the baseline
    # (eight metrics, fixed order; dropping any one is a failure).
    for metric in (
        "profiles_count",
        "auth_users_count",
        "products_count",
        "stock_sum",
        "customers_count",
        "orders_count",
        "order_items_count",
        "account_operations_count",
    ):
        check_contains("docs/PROJECT_BASELINE.md", metric, f"integrity metric {metric}")
    check_contains("docs/INTEGRITY_FINGERPRINT.md", "stock_sum", "stock metric in integrity doc")

    # Password-length policy must stay synchronized across app and server.
    dart_min = check_int(r"kMinPasswordLength\s*=\s*(\d+)", "lib/password_policy.dart", "dart password min")
    shared_min = check_int(r"MIN_PASSWORD_LENGTH\s*=\s*(\d+)", "supabase/functions/_shared/password.ts", "shared password min")
    edge_min = check_int(r"MIN_PASSWORD_LENGTH\s*=\s*(\d+)", "supabase/functions/account-manager/index.ts", "account-manager password min")
    edge_main_min = check_int(r"MIN_PASSWORD_LENGTH\s*=\s*(\d+)", "supabase/functions/main-account-settings/index.ts", "main-settings password min")
    values = {v for v in (dart_min, shared_min, edge_min, edge_main_min) if v is not None}
    if len(values) != 1:
        failures.append(f"password minimum length drift: dart={dart_min} shared={shared_min} account-manager={edge_min} main-settings={edge_main_min}")

    # App contract markers.
    check_contains("lib/config.dart", "qeejpdijhksxkmtzpbdj.supabase.co", "supabase project host")
    check_contains("lib/app_state.dart", "'account-manager'", "account-manager invoke")
    check_contains("lib/app_state.dart", "requireAccountManagerSuccess", "strict response validation")
    check_contains("lib/app_state.dart", "saveSubAccount", "save sub-account path")
    check_contains("lib/app_state.dart", "deleteSubAccount", "delete sub-account path")
    check_contains("lib/app_state.dart", "updateMainAccount", "main account settings path")
    check_contains("lib/models.dart", "bool can(", "Profile.can")
    check_contains("lib/models.dart", "hasFullAccess", "full-access semantics")
    check_contains("lib/account_operation.dart", "AccountOperationStore", "pending operation store")
    for route in ("accounts", "customer", "customers", "newOrder", "notifications", "order", "orders", "products", "settings"):
        check_contains("lib/main.dart", f"AppRoutes.{route}", f"route {route}")
    check_contains("lib/app_navigation.dart", "app.isMain", "drawer accounts gate")

    # Edge function contract markers.
    acct = "supabase/functions/account-manager/index.ts"
    check_contains(acct, "Deno.serve", "account-manager serve")
    check_contains(acct, "crypto.subtle.digest", "request SHA-256 binding")
    check_contains(acct, "claim_token=is.null", "CAS claim predicate")
    check_contains(acct, "account_operations", "operation ledger")
    check_contains(acct, 'role !== "main"', "main-only caller check")
    check_contains("supabase/functions/main-account-settings/index.ts", 'role !== "main"', "main-only settings check")

    # Database schema markers across all migrations (collective).
    all_sql = "\n".join(read(f"supabase/migrations/{name}") or "" for name in MIGRATIONS).lower()
    for needle in (
        "create table public.profiles",
        "create table public.products",
        "create table public.customers",
        "create table public.orders",
        "create table public.order_items",
        "create table public.account_operations",
        "order_stock_states",
        "order_deletion_log",
        "create table public.order_stock_review_log",
        "enforce_single_main_profile",
        "expand_full_access_permissions",
        "customers_unique_name_guard",
        "orders_stock_state_init",
        "prevent_order_stock_review_log_change",
        "current_has_permission",
        "current_has_full_access",
        "current_main_id",
        "current_is_main",
        "create_order_v2",
        "reserve_order_stock",
        "review_order_stock",
        "get_order_stats",
        "get_top_items",
        "save_customer",
        "find_customers_by_name",
        "set_prices_enabled",
        "set_digit_style",
        "handle_new_user",
        "main_account_exists",
        "product-images",
    ):
        if needle not in all_sql:
            failures.append(f"missing DB marker in migrations: {needle!r}")

    # CI and tooling markers.
    check_contains(".github/workflows/build.yml", "flutter build apk --release", "android build")
    check_contains(".github/workflows/build.yml", "flutter build windows --release", "windows build")
    check_contains(".github/workflows/build.yml", "flutter analyze", "analyze gate")
    check_contains(".github/workflows/build.yml", "name: Postgres database tests", "database tests job")
    check_contains(".github/workflows/build.yml", "deno check supabase/functions/account-manager/index.ts", "edge type-check")
    check_contains(".github/workflows/build.yml", "audit-project-baseline.py", "baseline audit step in CI")
    check_contains(".github/workflows/deploy-supabase-functions.yml", "workflow_dispatch", "manual deploy trigger")
    check_contains(".github/workflows/deploy-supabase-functions.yml", "inputs.apply", "deploy confirmation gate")
    check_contains("scripts/deploy-account-manager.sh", "--use-api", "exact CLI deploy")
    check_contains("scripts/deploy-account-manager.sh", "--remote=", "remote project deploy")
    deploy_script = read("scripts/deploy-account-manager.sh") or ""
    if re.search(r"functions\s+deploy[^\n]*--no-verify-jwt", deploy_script):
        failures.append("deploy script must never disable JWT verification (--no-verify-jwt in deploy command)")
    check_contains("scripts/test-account-manager.sh", "MAIN_PASSWORD", "env-based JWT test credentials")

    for warning in warnings:
        print(f"  WARN {warning}")
    if failures:
        print(f"BASELINE AUDIT FAILED ({len(failures)} problem(s)):")
        for failure in failures:
            print(f"  FAIL {failure}")
        print("Fix the drift, or update docs/PROJECT_BASELINE.md and this script in the same commit with a reason.")
        return 1
    print(f"BASELINE AUDIT PASSED ({len(REQUIRED_FILES)} registered files, {len(PERMISSION_KEYS)} permission keys, password min synchronized).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
