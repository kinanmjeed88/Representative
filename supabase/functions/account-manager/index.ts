// Secure secondary-account management for the supermarket app.
// API keys are read only from the function environment, never from the
// Flutter bundle or this repository.

// Minimum password length. Must match supabase/functions/_shared/password.ts
// and lib/password_policy.dart; _shared/password_test.ts fails on drift.
const MIN_PASSWORD_LENGTH = 6;
const PASSWORD_TOO_SHORT_MESSAGE =
  `Password must contain at least ${MIN_PASSWORD_LENGTH} characters`;
function isPasswordLongEnough(password: string): boolean {
  return password.length >= MIN_PASSWORD_LENGTH;
}

function readDefaultKey(variable: string): string | undefined {
  const raw = Deno.env.get(variable);
  if (raw === undefined) return undefined;
  try {
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      const key = (parsed as Record<string, unknown>).default;
      if (typeof key === "string" && key.length > 0) return key;
    }
  } catch {
    // Invalid JSON is treated as invalid configuration by main().
  }
  return "";
}

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const defaultSecretKey = readDefaultKey("SUPABASE_SECRET_KEYS");
const defaultPublishableKey = readDefaultKey("SUPABASE_PUBLISHABLE_KEYS");
const legacyServiceRoleKey =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ||
  Deno.env.get("ACCOUNT_MANAGER_SERVICE_KEY") ||
  "";
// Prefer the current default secret key, while retaining the legacy fallback
// for existing deployments during migration.
const serviceRoleKey =
  defaultSecretKey === undefined ? legacyServiceRoleKey : defaultSecretKey;
// User verification must use a low-privilege API key, never the elevated
// secret key. Legacy service-role fallback is retained only for existing
// deployments during migration; otherwise fail closed before upstream calls.
const userApiKey =
  defaultPublishableKey !== undefined
    ? defaultPublishableKey
    : Deno.env.get("SUPABASE_ANON_KEY") || legacyServiceRoleKey || "";
const invalidDefaultKey = defaultSecretKey === "" || defaultPublishableKey === "";
const invalidUserApiKey = userApiKey.startsWith("sb_secret_");

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const permissionKeys = [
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
] as const;

type JsonObject = Record<string, unknown>;
type ApiResult = { ok: boolean; status: number; data: any };
type AccountSnapshot = {
  auth: any;
  profile: any;
  authEmail: string;
  profileEmail: string;
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function errorMessage(data: any, fallback: string): string {
  return (
    data?.error_description ||
    data?.msg ||
    data?.message ||
    data?.error ||
    fallback
  );
}

function cleanPermissions(value: unknown): Record<string, boolean> {
  const source = (value && typeof value === "object"
    ? value
    : {}) as JsonObject;
  // A full-access secondary account behaves like the main account for store
  // data, so granting `can_full_access` expands to every permission. The
  // database trigger enforces the same invariant for any other writer.
  const fullAccess = source.can_full_access === true;
  return Object.fromEntries(
    permissionKeys.map((key) => [key, fullAccess || source[key] === true]),
  );
}

function validEmail(value: unknown): value is string {
  return typeof value === "string" && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

function normalizeEmail(value: unknown): string {
  return typeof value === "string" ? value.trim().toLowerCase() : "";
}

function sameEmail(left: unknown, right: unknown): boolean {
  return normalizeEmail(left) === normalizeEmail(right);
}

function samePermissions(left: unknown, right: unknown): boolean {
  const actual = cleanPermissions(left);
  const expected = cleanPermissions(right);
  return permissionKeys.every((key) => actual[key] === expected[key]);
}

const operationIdPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function validOperationId(value: unknown): value is string {
  return typeof value === "string" && operationIdPattern.test(value);
}

// Hash the logical request, never its raw password. The operation row stores
// this digest; Auth app_metadata stores the same digest for independent
// read-back verification. Property order is fixed so identical retries match.
async function accountRequestHash(
  body: JsonObject,
  action: string,
  name: string,
): Promise<string> {
  const normalized = {
    action,
    id: action === "create" ? null : String(body.id ?? ""),
    name: action === "delete" ? null : name,
    email:
      action === "delete" || body.email === undefined
        ? null
        : normalizeEmail(body.email),
    password: typeof body.password === "string" ? body.password : "",
    is_active: body.is_active === undefined ? null : body.is_active,
    permissions:
      body.permissions === undefined ? null : cleanPermissions(body.permissions),
  };
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(JSON.stringify(normalized)),
  );
  return Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
}

function operationMetadataMatches(
  auth: any,
  operationId: string,
  callerId: string,
  requestHash: string,
): boolean {
  const metadata = auth?.app_metadata;
  return (
    auth?.id === operationId &&
    metadata?.account_operation_id === operationId &&
    metadata?.account_caller_id === callerId &&
    metadata?.account_request_hash === requestHash
  );
}

function upstreamStatus(result: ApiResult): number {
  return result.status >= 400 ? result.status : 502;
}

// Never log request bodies, Auth/REST responses, email addresses, passwords,
// or user ids. The operation id is enough to correlate safe log entries.
function logFailure(
  operationId: string,
  stage: string,
  status: number,
  recovery?: string,
): void {
  const entry: Record<string, string | number> = { operationId, stage, status };
  if (recovery) entry.recovery = recovery;
  // Only fixed operation/recovery codes are logged. Upstream messages can
  // contain emails, request bodies, user ids, or credentials.
  console.error(JSON.stringify(entry));
}

async function readBody(response: Response): Promise<any> {
  const text = await response.text();
  if (!text) return null;
  try {
    return JSON.parse(text);
  } catch {
    return text;
  }
}

async function main(request: Request, operationId: string) {
  if (
    !supabaseUrl ||
    !serviceRoleKey ||
    !userApiKey ||
    invalidDefaultKey ||
    invalidUserApiKey
  ) {
    return json({ error: "Supabase URL and API keys are not configured" }, 500);
  }

  // Opaque sb_secret_ keys are not JWTs. Send them only in apikey; retain
  // Authorization: Bearer solely for legacy service-role JWT compatibility.
  const adminHeaders: Record<string, string> = {
    apikey: serviceRoleKey,
    ...(serviceRoleKey.startsWith("sb_secret_")
      ? {}
      : { Authorization: `Bearer ${serviceRoleKey}` }),
    "Content-Type": "application/json",
  };
  // Only account/Auth mutations make a retry potentially unsafe. Operation
  // binding writes are bookkeeping and must not keep a preflight claim locked.
  let accountMutationAttempted = false;

  async function rest(
    path: string,
    method = "GET",
    body?: unknown,
    prefer?: string,
  ): Promise<ApiResult> {
    if (
      method.toUpperCase() !== "GET" &&
      !path.startsWith("/account_operations")
    ) {
      accountMutationAttempted = true;
    }
    const headers: Record<string, string> = { ...adminHeaders };
    if (prefer) headers.Prefer = prefer;
    try {
      const response = await fetch(`${supabaseUrl}/rest/v1${path}`, {
        method,
        headers,
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      return {
        ok: response.ok,
        status: response.status,
        data: await readBody(response),
      };
    } catch {
      // A network error is an upstream failure, not a reason to skip
      // compensation after a successful Auth update.
      return { ok: false, status: 0, data: null };
    }
  }

  async function authAdmin(
    path: string,
    method = "GET",
    body?: unknown,
  ): Promise<ApiResult> {
    if (method.toUpperCase() !== "GET") accountMutationAttempted = true;
    try {
      const response = await fetch(`${supabaseUrl}/auth/v1${path}`, {
        method,
        headers: adminHeaders,
        body: body === undefined ? undefined : JSON.stringify(body),
      });
      return {
        ok: response.ok,
        status: response.status,
        data: await readBody(response),
      };
    } catch {
      return { ok: false, status: 0, data: null };
    }
  }

  const profileSelect =
    "id,email,display_name,role,parent_id,permissions,is_active,deleted_at";
  const readAccount = async (id: string) => {
    const [profileResult, authResult] = await Promise.all([
      rest(
        `/profiles?id=eq.${encodeURIComponent(id)}&select=${profileSelect}&limit=1`,
      ),
      authAdmin(`/admin/users/${encodeURIComponent(id)}`, "GET"),
    ]);
    const profile =
      profileResult.ok && Array.isArray(profileResult.data)
        ? profileResult.data[0] ?? null
        : null;
    const auth = authResult.ok ? authResult.data : null;
    return { profileResult, authResult, profile, auth };
  };
  const accountMissing = (state: any): boolean =>
    state.profileResult.ok &&
    Array.isArray(state.profileResult.data) &&
    state.profileResult.data.length === 0 &&
    !state.authResult.ok &&
    state.authResult.status === 404;
  const authPresent = (state: any, id: string): boolean =>
    state.profileResult.ok &&
    Array.isArray(state.profileResult.data) &&
    state.authResult.ok &&
    state.auth?.id === id;
  const accountPresent = (state: any, id: string): boolean =>
    authPresent(state, id) && state.profile?.id === id;

  const authorization = request.headers.get("Authorization") ?? "";
  const token = authorization.startsWith("Bearer ")
    ? authorization.slice("Bearer ".length)
    : "";
  if (!token) return json({ error: "Authentication required" }, 401);

  // Verify the caller's user JWT, then load the caller profile with the
  // service role. Only an active main profile may manage child accounts.
  const userResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
    headers: {
      apikey: userApiKey,
      Authorization: `Bearer ${token}`,
    },
  });
  if (!userResponse.ok) {
    return json({ error: "Invalid or expired session" }, 401);
  }
  const authUser = await readBody(userResponse);
  const callerId = authUser?.id;
  if (!callerId) return json({ error: "Invalid user" }, 401);

  const callerResult = await rest(
    `/profiles?id=eq.${encodeURIComponent(callerId)}&select=id,role,parent_id,is_active,deleted_at&limit=1`,
  );
  const caller = callerResult.ok ? callerResult.data?.[0] : null;
  if (
    !caller ||
    caller.role !== "main" ||
    caller.is_active !== true ||
    caller.deleted_at != null
  ) {
    return json({ error: "Only the main account can manage secondary accounts" }, 403);
  }

  let body: JsonObject;
  try {
    const parsed = await request.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return json({ error: "Invalid JSON body", operationId }, 400);
    }
    body = parsed as JsonObject;
  } catch {
    return json({ error: "Invalid JSON body", operationId }, 400);
  }

  const action = body.action;
  if (action !== "create" && action !== "update" && action !== "delete") {
    return json({ error: "Unknown action" }, 400);
  }
  const name = String(body.name ?? "").trim();
  if (action !== "delete" && (!name || name.length > 120)) {
    return json({ error: "A valid account name is required" }, 400);
  }
  if (
    action !== "delete" &&
    body.permissions !== undefined &&
    (!body.permissions ||
      typeof body.permissions !== "object" ||
      Array.isArray(body.permissions))
  ) {
    return json({ error: "Invalid permissions", operationId }, 400);
  }
  if (
    action !== "delete" &&
    body.is_active !== undefined &&
    typeof body.is_active !== "boolean"
  ) {
    return json({ error: "Invalid active state", operationId }, 400);
  }
  if (!validOperationId(body.operationId)) {
    return json(
      {
        error: "A valid client operationId is required for idempotent retries",
        operationId,
        recovery: "manual_reconciliation_required",
      },
      400,
    );
  }
  // From this point onward operationId is the client's stable retry identity,
  // not a fresh server-side log identifier.
  operationId = body.operationId;
  const requestHash = await accountRequestHash(body, action, name);
  const claimToken = crypto.randomUUID();
  type ActiveClaim = { resourceId: string; row: any; token: string };
  let activeClaim: ActiveClaim | null = null;
  let claimFailed = false;

  const operationFailure = (
    stage: string,
    status: number,
    message = "Operation binding could not be verified; manual reconciliation required",
  ): Response => {
    if (activeClaim && accountMutationAttempted) claimFailed = true;
    logFailure(operationId, stage, upstreamStatus({ ok: false, status, data: null }), "manual_reconciliation_required");
    return json(
      {
        error: message,
        operationId,
        recovery: "manual_reconciliation_required",
        retry: "retry_or_reconcile",
      },
      status >= 400 ? status : 502,
    );
  };

  const readOperation = async (
    resourceId: string,
  ): Promise<{ row: any; error?: Response }> => {
    const result = await rest(
      `/account_operations?operation_id=eq.${encodeURIComponent(operationId)}&select=operation_id,caller_id,action,request_hash,resource_id,status,result,created_at,completed_at,claim_token,claimed_at&limit=1`,
    );
    if (!result.ok) {
      return { row: null, error: operationFailure("operation_read", result.status) };
    }
    if (!Array.isArray(result.data)) {
      return { row: null, error: operationFailure("operation_read_shape", 502) };
    }
    const rows = result.data;
    if (rows.length === 0) return { row: null };
    if (rows.length !== 1) {
      return { row: null, error: operationFailure("operation_read_identity", 502) };
    }
    const row = rows[0];
    if (
      row.operation_id !== operationId ||
      row.caller_id !== caller.id ||
      row.action !== action ||
      row.request_hash !== requestHash ||
      row.resource_id !== resourceId
    ) {
      return {
        row: null,
        error: operationFailure(
          "operation_binding_mismatch",
          409,
          "This operationId belongs to a different caller, action, target, or request; manual reconciliation required",
        ),
      };
    }
    if (
      (row.claim_token != null && !validOperationId(row.claim_token)) ||
      (row.claim_token == null) !== (row.claimed_at == null)
    ) {
      return { row: null, error: operationFailure("operation_claim_state_invalid", 502) };
    }
    if (
      (row.status !== "pending" && row.status !== "completed") ||
      (row.status === "pending" &&
        (row.completed_at != null || row.result?.verified === true)) ||
      (row.status === "completed" &&
        (row.completed_at == null ||
          row.result?.verified !== true ||
          row.result?.reconciliation_required === true))
    ) {
      return { row: null, error: operationFailure("operation_state_invalid", 502) };
    }
    return { row };
  };

  const claimOperation = async (
    resourceId: string,
    row: any,
  ): Promise<{ row: any; error?: Response }> => {
    if (row.status === "completed") return { row };
    if (row.claim_token != null) {
      if (row.claim_token === claimToken) {
        activeClaim = { resourceId, row, token: claimToken };
        return { row };
      }
      return {
        row: null,
        error: operationFailure(
          "operation_claim_active",
          409,
          "Another invocation is still processing this operation; no write was attempted",
        ),
      };
    }

    // The pending + NULL claim predicate is the atomic compare-and-swap. A
    // second invocation can read the same row but cannot claim it concurrently.
    const claimed = await rest(
      `/account_operations?operation_id=eq.${encodeURIComponent(operationId)}&caller_id=eq.${encodeURIComponent(caller.id)}&status=eq.pending&claim_token=is.null`,
      "PATCH",
      { claim_token: claimToken, claimed_at: new Date().toISOString() },
      "return=representation",
    );
    const check = await readOperation(resourceId);
    if (check.error) return { row: null, error: check.error };
    if (check.row?.status === "completed") return { row: check.row };
    if (check.row?.claim_token === claimToken) {
      activeClaim = { resourceId, row: check.row, token: claimToken };
      return { row: check.row };
    }
    if (check.row) {
      return {
        row: null,
        error: operationFailure(
          "operation_claim_conflict",
          409,
          "Another invocation claimed this operation; no write was attempted",
        ),
      };
    }
    return {
      row: null,
      error: operationFailure(
        "operation_claim_verify",
        claimed.ok ? 502 : claimed.status,
        "The operation claim could not be verified; manual reconciliation required",
      ),
    };
  };

  const beginOperation = async (
    resourceId: string,
  ): Promise<{ row: any; existed: boolean; error?: Response }> => {
    const existing = await readOperation(resourceId);
    if (existing.error) return { row: null, existed: false, error: existing.error };
    if (existing.row) {
      if (
        existing.row.result?.reconciliation_required === true &&
        action !== "update"
      ) {
        return {
          row: existing.row,
          existed: true,
          error: operationFailure(
            "operation_reconciliation_required",
            409,
            "This operation requires manual reconciliation; no further write was attempted",
          ),
        };
      }
      if (existing.row.status === "completed") {
        return { row: existing.row, existed: true };
      }
      const claimed = await claimOperation(resourceId, existing.row);
      if (claimed.error) return { row: null, existed: true, error: claimed.error };
      return { row: claimed.row, existed: true };
    }
    const record = {
      operation_id: operationId,
      caller_id: caller.id,
      action,
      request_hash: requestHash,
      resource_id: resourceId,
      status: "pending",
    };
    const inserted = await rest(
      "/account_operations",
      "POST",
      record,
      "return=representation",
    );
    // A lost insert response is resolved by reading the row, never by
    // blindly repeating the operation or assuming the insert committed.
    const after = await readOperation(resourceId);
    if (after.error) return { row: null, existed: false, error: after.error };
    if (!after.row) {
      return {
        row: null,
        existed: false,
        error: operationFailure(
          "operation_create_verify",
          inserted.status,
          "Operation could not be persisted and verified; manual reconciliation required",
        ),
      };
    }
    if (
      after.row.result?.reconciliation_required === true &&
      action !== "update"
    ) {
      return {
        row: after.row,
        existed: true,
        error: operationFailure(
          "operation_reconciliation_required",
          409,
          "This operation requires manual reconciliation; no further write was attempted",
        ),
      };
    }
    if (after.row.status === "completed") {
      return { row: after.row, existed: true };
    }
    const claimed = await claimOperation(resourceId, after.row);
    if (claimed.error) {
      return { row: null, existed: !inserted.ok, error: claimed.error };
    }
    return {
      row: claimed.row,
      existed: !inserted.ok || after.row.status !== "pending",
    };
  };

  const releaseOperationClaim = async (
    resourceId: string,
    row: any,
  ): Promise<boolean> => {
    if (row.status !== "pending" || row.claim_token !== claimToken) return false;
    const updated = await rest(
      `/account_operations?operation_id=eq.${encodeURIComponent(operationId)}&caller_id=eq.${encodeURIComponent(caller.id)}&status=eq.pending&claim_token=eq.${encodeURIComponent(claimToken)}`,
      "PATCH",
      { claim_token: null, claimed_at: null },
      "return=representation",
    );
    if (!updated.ok) {
      logFailure(operationId, "operation_claim_release", updated.status);
      return false;
    }
    const check = await readOperation(resourceId);
    return !check.error && check.row?.claim_token == null && check.row?.claimed_at == null;
  };

  const markOperationCompleted = async (
    resourceId: string,
    row: any,
  ): Promise<boolean> => {
    if (row.status === "completed") {
      return row.result?.verified === true &&
        row.result?.reconciliation_required !== true;
    }
    const claim = activeClaim as ActiveClaim | null;
    if (
      row.status !== "pending" ||
      row.claim_token !== claimToken ||
      claim?.resourceId !== resourceId ||
      claim?.token !== claimToken
    ) {
      return false;
    }
    const updated = await rest(
      `/account_operations?operation_id=eq.${encodeURIComponent(operationId)}&caller_id=eq.${encodeURIComponent(caller.id)}&status=eq.pending&claim_token=eq.${encodeURIComponent(claimToken)}`,
      "PATCH",
      {
        status: "completed",
        completed_at: new Date().toISOString(),
        result: { verified: true },
        claim_token: null,
        claimed_at: null,
      },
      "return=representation",
    );
    if (!updated.ok) return false;
    const check = await readOperation(resourceId);
    return !check.error &&
      check.row?.status === "completed" &&
      check.row?.result?.verified === true &&
      check.row?.claim_token == null;
  };

  const markOperationReconciliationRequired = async (
    resourceId: string,
    row: any,
  ): Promise<boolean> => {
    if (row.status === "completed") return false;
    if (row.result?.reconciliation_required === true) return true;
    const claim = activeClaim as ActiveClaim | null;
    if (
      row.status !== "pending" ||
      row.claim_token !== claimToken ||
      claim?.resourceId !== resourceId ||
      claim?.token !== claimToken
    ) {
      return false;
    }
    // Completion and reconciliation are compare-and-swap transitions. A lost
    // response or a stale invocation can never overwrite another claim's row.
    const updated = await rest(
      `/account_operations?operation_id=eq.${encodeURIComponent(operationId)}&caller_id=eq.${encodeURIComponent(caller.id)}&status=eq.pending&claim_token=eq.${encodeURIComponent(claimToken)}`,
      "PATCH",
      {
        result: { verified: false, reconciliation_required: true },
        claim_token: null,
        claimed_at: null,
      },
      "return=representation",
    );
    if (!updated.ok) return false;
    const check = await readOperation(resourceId);
    return !check.error &&
      check.row?.result?.reconciliation_required === true &&
      check.row?.claim_token == null;
  };

  const operationCompletionFailed = async (stage: string): Promise<Response> => {
    claimFailed = true;
    const claim = activeClaim as ActiveClaim | null;
    if (claim) {
      await markOperationReconciliationRequired(claim.resourceId, claim.row);
    }
    return operationFailure(
      stage,
      502,
      "The account changed but the operation result could not be persisted; manual reconciliation required",
    );
  };

  try {
  if (action === "create") {
    const email = String(body.email ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    if (!validEmail(email)) return json({ error: "Invalid email" }, 400);
    if (!isPasswordLongEnough(password)) {
      return json({ error: PASSWORD_TOO_SHORT_MESSAGE }, 400);
    }

    // The client operationId is also the stable Auth UUID for this logical
    // create. The operation row and Auth app_metadata bind it to this caller
    // and exact request; email is never used as the retry identity.
    const requestedId = operationId;
    const profileEmail = email;
    const desiredActive = body.is_active === false ? false : true;
    const desiredPermissions = cleanPermissions(body.permissions);
    const operationStart = await beginOperation(requestedId);
    if (operationStart.error) return operationStart.error;
    const operation = operationStart.row;
    const beforeCreate = await readAccount(requestedId);
    if (
      !beforeCreate.profileResult.ok ||
      !Array.isArray(beforeCreate.profileResult.data) ||
      (beforeCreate.authResult.ok && !beforeCreate.auth) ||
      (!beforeCreate.authResult.ok && beforeCreate.authResult.status !== 404)
    ) {
      return operationFailure(
        "create_preflight_read",
        beforeCreate.authResult.ok
          ? beforeCreate.profileResult.status
          : beforeCreate.authResult.status,
      );
    }
    const existingAuth = beforeCreate.authResult.ok
      ? beforeCreate.auth
      : null;
    if (existingAuth) {
      if (!operationMetadataMatches(existingAuth, operationId, caller.id, requestHash)) {
        return operationFailure(
          "create_auth_binding_mismatch",
          409,
          "The stable Auth id belongs to a different operation; manual reconciliation required",
        );
      }
    } else if (beforeCreate.profile) {
      return operationFailure(
        "create_orphaned_profile",
        409,
        "A profile exists without its bound Auth identity; manual reconciliation required",
      );
    }
    if (!existingAuth && operation.status === "completed") {
      return operationFailure(
        "create_completed_identity_missing",
        409,
        "A completed operation no longer has its bound Auth identity; manual reconciliation required",
      );
    }
    const created: ApiResult = existingAuth
      ? { ok: true, status: 200, data: existingAuth }
      : await authAdmin("/admin/users", "POST", {
          id: requestedId,
          email,
          password,
          email_confirm: true,
          user_metadata: { app_role: "secondary", display_name: name },
          app_metadata: {
            account_operation_id: operationId,
            account_caller_id: caller.id,
            account_request_hash: requestHash,
          },
        });

    if (
      created.ok &&
      created.data?.id != null &&
      created.data.id !== requestedId
    ) {
      if (!await markOperationReconciliationRequired(requestedId, operation)) {
        return operationFailure(
          "operation_reconciliation_marker_failed",
          502,
          "Auth returned an unexpected identity and the reconciliation marker could not be stored; manual reconciliation required",
        );
      }
      logFailure(
        operationId,
        "auth_create_identity",
        502,
        "manual_reconciliation_required",
      );
      return json(
        {
          error: "Created auth identity did not match the requested id",
          operationId,
          recovery: "manual_reconciliation_required",
          retry: "retry_or_reconcile",
        },
        502,
      );
    }

    // A transport may retry a POST after a lost response. Resolve that retry by
    // the stable ID, never by blindly issuing another logical create.
    let createdIdentity = await readAccount(requestedId);
    let user = created.ok ? created.data : null;
    if (!created.ok || created.data?.id !== requestedId) {
      if (
        !authPresent(createdIdentity, requestedId) ||
        !operationMetadataMatches(
          createdIdentity.auth,
          operationId,
          caller.id,
          requestHash,
        ) ||
        !sameEmail(createdIdentity.auth.email, profileEmail)
      ) {
        const recovery = "manual_reconciliation_required";
        if (!await markOperationReconciliationRequired(requestedId, operation)) {
          return operationFailure(
            "operation_reconciliation_marker_failed",
            502,
            "Auth creation was ambiguous and the reconciliation marker could not be stored; manual reconciliation required",
          );
        }
        logFailure(
          operationId,
          "auth_create",
          upstreamStatus(created),
          recovery,
        );
        return json(
          {
            error: errorMessage(created.data, "Could not create auth user"),
            operationId,
            recovery,
            retry: "retry_or_reconcile",
          },
          upstreamStatus(created),
        );
      }
      user = createdIdentity.auth;
    }
    if (user.id !== requestedId) {
      if (!await markOperationReconciliationRequired(requestedId, operation)) {
        return operationFailure(
          "operation_reconciliation_marker_failed",
          502,
          "Auth returned an unexpected identity and the reconciliation marker could not be stored; manual reconciliation required",
        );
      }
      logFailure(
        operationId,
        "auth_create_identity",
        502,
        "manual_reconciliation_required",
      );
      return json(
        {
          error: "Created auth identity did not match the requested id",
          operationId,
          recovery: "manual_reconciliation_required",
          retry: "retry_or_reconcile",
        },
        502,
      );
    }

    // Do not create a profile for an Auth row that could not be read back or
    // whose email does not match the requested identity.
    createdIdentity = await readAccount(user.id);
    if (
      !authPresent(createdIdentity, user.id) ||
      !operationMetadataMatches(
        createdIdentity.auth,
        operationId,
        caller.id,
        requestHash,
      ) ||
      !sameEmail(createdIdentity.auth.email, profileEmail)
    ) {
      if (!await markOperationReconciliationRequired(requestedId, operation)) {
        return operationFailure(
          "operation_reconciliation_marker_failed",
          502,
          "Created Auth could not be verified and the reconciliation marker could not be stored; manual reconciliation required",
        );
      }
      logFailure(
        operationId,
        "auth_create_verify",
        upstreamStatus(created),
        "manual_reconciliation_required",
      );
      return json(
        {
          error: "Could not verify the created auth user; manual reconciliation required",
          operationId,
          recovery: "manual_reconciliation_required",
          retry: "retry_or_reconcile",
        },
        502,
      );
    }

    const profileMatchesCreate = (row: any): boolean => {
      if (!row) return false;
      const actualPermissions = cleanPermissions(row.permissions);
      return (
        row.id === user.id &&
        sameEmail(row.email, profileEmail) &&
        row.display_name === name &&
        row.role === "secondary" &&
        row.parent_id === caller.id &&
        row.is_active === desiredActive &&
        row.deleted_at == null &&
        row.permissions &&
        typeof row.permissions === "object" &&
        !Array.isArray(row.permissions) &&
        permissionKeys.every(
          (key) => actualPermissions[key] === desiredPermissions[key],
        )
      );
    };

    if (
      operation.status === "completed" &&
      !profileMatchesCreate(createdIdentity.profile)
    ) {
      return operationFailure(
        "create_completed_profile_mismatch",
        409,
        "A completed operation no longer matches its verified profile; manual reconciliation required",
      );
    }

    // If an ambiguous Auth retry already produced a complete profile, converge
    // without repeating the profile POST.
    if (
      accountPresent(createdIdentity, user.id) &&
      sameEmail(createdIdentity.auth.email, profileEmail) &&
      profileMatchesCreate(createdIdentity.profile)
    ) {
      if (!await markOperationCompleted(requestedId, operation)) {
        return await operationCompletionFailed("create_operation_complete");
      }
      return json({
        ok: true,
        id: user.id,
        email: profileEmail,
        operationId,
        verified: true,
      });
    }

    // Cleanup is attempted at most once. Its response alone is not proof of
    // deletion: a fresh Auth and Profiles read must both prove absence.
    const cleanupCreatedAccount = async (): Promise<{
      attempted: boolean;
      verified: boolean;
    }> => {
      const before = await readAccount(user.id);
      if (accountMissing(before)) return { attempted: false, verified: true };
      if (
        !authPresent(before, user.id) ||
        !operationMetadataMatches(
          before.auth,
          operationId,
          caller.id,
          requestHash,
        )
      ) {
        return { attempted: false, verified: false };
      }
      const row = before.profile;
      if (
        row &&
        (row.id !== user.id ||
          row.role !== "secondary" ||
          row.parent_id !== caller.id ||
          row.deleted_at != null)
      ) {
        // Never delete a pre-existing or cross-owned profile because a create
        // response was malformed.
        return { attempted: false, verified: false };
      }
      const cleanup = await authAdmin(
        `/admin/users/${encodeURIComponent(user.id)}`,
        "DELETE",
      );
      const after = await readAccount(user.id);
      const verified = accountMissing(after);
      logFailure(
        operationId,
        cleanup.ok ? "auth_create_cleanup_verify" : "auth_create_cleanup",
        upstreamStatus(cleanup.ok ? after.authResult : cleanup),
        verified ? "auth_user_deleted" : "auth_user_delete_failed",
      );
      return { attempted: true, verified };
    };

    const profileValues = {
      email: profileEmail,
      display_name: name,
      is_active: desiredActive,
      deleted_at: null,
    };
    const existingProfile = createdIdentity.profile;
    const canRepairExistingProfile =
      existingProfile != null &&
      existingProfile.id === user.id &&
      existingProfile.role === "secondary" &&
      existingProfile.parent_id === caller.id &&
      existingProfile.deleted_at == null;
    if (existingProfile != null && !canRepairExistingProfile) {
      logFailure(
        operationId,
        "profile_create_identity",
        409,
        "manual_reconciliation_required",
      );
      return json(
        {
          error: "An unrelated profile already exists; manual reconciliation required",
          operationId,
          recovery: "manual_reconciliation_required",
          retry: "retry_or_reconcile",
        },
        409,
      );
    }
    if (
      canRepairExistingProfile &&
      !samePermissions(existingProfile.permissions, desiredPermissions)
    ) {
      return operationFailure(
        "profile_create_permissions_mismatch",
        409,
        "The existing profile permissions differ; refusing to change them during create recovery",
      );
    }
    const profile = canRepairExistingProfile
      ? await rest(
          `/profiles?id=eq.${encodeURIComponent(user.id)}`,
          "PATCH",
          profileValues,
          "return=representation",
        )
      : await rest(
          "/profiles",
          "POST",
          {
            id: user.id,
            role: "secondary",
            parent_id: caller.id,
            ...profileValues,
            permissions: desiredPermissions,
          },
          "return=representation",
        );

    // A lost/malformed POST response is resolved by reading the actual state.
    // Return success only when both fresh rows match the complete request.
    const afterProfile = await readAccount(user.id);
    if (
      accountPresent(afterProfile, user.id) &&
      operationMetadataMatches(
        afterProfile.auth,
        operationId,
        caller.id,
        requestHash,
      ) &&
      sameEmail(afterProfile.auth.email, profileEmail) &&
      profileMatchesCreate(afterProfile.profile)
    ) {
      if (!await markOperationCompleted(requestedId, operation)) {
        return await operationCompletionFailed("create_operation_complete");
      }
      return json({
        ok: true,
        id: user.id,
        email: profileEmail,
        operationId,
        verified: true,
      });
    }

    const ownedProfile =
      afterProfile.profile == null ||
      (afterProfile.profile.id === user.id &&
        afterProfile.profile.role === "secondary" &&
        afterProfile.profile.parent_id === caller.id &&
        afterProfile.profile.deleted_at == null &&
        samePermissions(afterProfile.profile.permissions, desiredPermissions));
    const canAttemptCleanup =
      !operationStart.existed &&
      (accountMissing(afterProfile) ||
        (authPresent(afterProfile, user.id) && ownedProfile));
    const cleanup = canAttemptCleanup
      ? await cleanupCreatedAccount()
      : { attempted: false, verified: false };
    const recovery = cleanup.verified
      ? "auth_user_deleted"
      : cleanup.attempted
        ? "auth_user_delete_failed"
        : "manual_reconciliation_required";
    logFailure(
      operationId,
      "profile_create",
      upstreamStatus(profile),
      recovery,
    );
    return json(
      {
        error: errorMessage(profile.data, "Could not create profile"),
        operationId,
        recovery,
        retry: cleanup.verified ? "retry_same_request" : "retry_or_reconcile",
      },
      upstreamStatus(profile),
    );
  }

  if (action === "update" || action === "delete") {
    const targetId = String(body.id ?? "");
    if (!validOperationId(targetId)) {
      return json({ error: "A valid account id is required", operationId }, 400);
    }
    const targetResult = await rest(
      `/profiles?id=eq.${encodeURIComponent(targetId)}&select=${profileSelect}&limit=1`,
    );
    if (!targetResult.ok) {
      logFailure(operationId, "profile_read", upstreamStatus(targetResult));
      return json(
        { error: "Could not read secondary account", operationId },
        upstreamStatus(targetResult),
      );
    }
    const target = targetResult.data?.[0];
    if (
      !target ||
      target.id !== targetId ||
      target.role !== "secondary" ||
      target.parent_id !== caller.id ||
      target.deleted_at != null
    ) {
      if (action === "delete") {
        // A completed operation row is the binding evidence for an idempotent
        // delete retry. Pending or missing rows remain manual: a missing
        // profile alone is not proof that this caller deleted that account.
        const existingOperation = await readOperation(targetId);
        if (
          !existingOperation.error &&
          existingOperation.row?.status === "completed" &&
          existingOperation.row?.result?.verified === true &&
          existingOperation.row?.result?.reconciliation_required !== true
        ) {
          const authAbsent = await authAdmin(
            `/admin/users/${encodeURIComponent(targetId)}`,
            "GET",
          );
          const profileAbsent =
            Array.isArray(targetResult.data) && targetResult.data.length === 0;
          if (profileAbsent && !authAbsent.ok && authAbsent.status === 404) {
            return json({ ok: true, operationId, verified: true });
          }
        }
        return json(
          {
            error: "Secondary account not found or already deleted; manual reconciliation required",
            operationId,
            recovery: "manual_reconciliation_required",
            retry: "retry_or_reconcile",
          },
          404,
        );
      }
      return json({ error: "Secondary account not found", operationId }, 404);
    }

    if (action === "delete") {
      // A secondary profile alone is not enough authorization to delete an
      // Auth identity. Verify the Auth row and its email before the DELETE.
      const authBeforeDelete = await authAdmin(
        `/admin/users/${encodeURIComponent(targetId)}`,
        "GET",
      );
      if (
        !authBeforeDelete.ok ||
        authBeforeDelete.data?.id !== targetId ||
        !sameEmail(authBeforeDelete.data.email, target.email)
      ) {
        logFailure(
          operationId,
          "auth_delete_verify_before",
          upstreamStatus(authBeforeDelete),
          "manual_reconciliation_required",
        );
        return json(
          {
            error: "Auth and profile identity could not be verified; manual reconciliation required",
            operationId,
            recovery: "manual_reconciliation_required",
            retry: "retry_or_reconcile",
          },
          upstreamStatus(authBeforeDelete),
        );
      }

      const deleteOperation = await beginOperation(targetId);
      if (deleteOperation.error) return deleteOperation.error;
      if (deleteOperation.row.status === "completed") {
        return operationFailure(
          "delete_completed_target_present",
          409,
          "The delete operation is already completed but the target still exists; manual reconciliation required",
        );
      }

      const deleted = await authAdmin(
        `/admin/users/${encodeURIComponent(targetId)}`,
        "DELETE",
      );
      const afterDelete = await readAccount(targetId);
      if (accountMissing(afterDelete)) {
        // The fresh read, not the DELETE response, is the success proof. This
        // also makes a lost response safe to reconcile without another DELETE.
        if (!deleted.ok) {
          logFailure(
            operationId,
            "auth_delete_verified",
            upstreamStatus(deleted),
            "auth_user_deleted",
          );
        }
        if (!await markOperationCompleted(targetId, deleteOperation.row)) {
          return await operationCompletionFailed("delete_operation_complete");
        }
        return json({ ok: true, operationId, verified: true });
      }

      const stillPresent = authPresent(afterDelete, targetId);
      // A transport failure has no HTTP response and is therefore ambiguous,
      // even when the fresh read still shows the account. Never turn that into
      // a blind second DELETE. HTTP error responses retain the existing retry
      // contract when a fresh read proves the account is still present.
      const knownRejected = !deleted.ok && deleted.status !== 0 && stillPresent;
      if (
        !knownRejected &&
        !await markOperationReconciliationRequired(targetId, deleteOperation.row)
      ) {
        return operationFailure(
          "delete_reconciliation_marker_failed",
          502,
          "Delete could not be verified and the reconciliation marker could not be stored; manual reconciliation required",
        );
      }
      const recovery = "manual_reconciliation_required";
      logFailure(
        operationId,
        deleted.ok ? "auth_delete_verify" : "auth_delete",
        upstreamStatus(deleted.ok ? afterDelete.authResult : deleted),
        recovery,
      );
      return json(
        {
          error: deleted.ok
            ? "Could not verify auth user deletion; manual reconciliation required"
            : errorMessage(deleted.data, "Could not delete auth user"),
          operationId,
          recovery,
          retry: "retry_or_reconcile",
          status: stillPresent ? "account_still_present" : "unverified",
        },
        deleted.ok ? 502 : upstreamStatus(deleted),
      );
    }

    const email = String(body.email ?? target.email ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    if (!validEmail(email)) {
      return json({ error: "Invalid email", operationId }, 400);
    }
    if (password && !isPasswordLongEnough(password)) {
      return json(
        { error: PASSWORD_TOO_SHORT_MESSAGE, operationId },
        400,
      );
    }
    if (
      body.permissions !== undefined &&
      (!body.permissions ||
        typeof body.permissions !== "object" ||
        Array.isArray(body.permissions))
    ) {
      return json({ error: "Invalid permissions", operationId }, 400);
    }
    if (body.is_active !== undefined && typeof body.is_active !== "boolean") {
      return json({ error: "Invalid active state", operationId }, 400);
    }

    // Read Auth as well as the profile. The id check prevents a stale or
    // tampered profile row from causing a write to a different Auth identity.
    const authBefore = await authAdmin(
      `/admin/users/${encodeURIComponent(targetId)}`,
      "GET",
    );
    if (!authBefore.ok || authBefore.data?.id !== targetId) {
      logFailure(operationId, "auth_read", upstreamStatus(authBefore));
      return json(
        { error: "Could not verify auth user", operationId },
        upstreamStatus(authBefore),
      );
    }
    const previousAuthEmail = normalizeEmail(authBefore.data.email);
    const previousAuthEmailRaw =
      typeof authBefore.data.email === "string"
        ? authBefore.data.email
        : previousAuthEmail;
    const profileEmail = normalizeEmail(target.email);
    if (!validEmail(previousAuthEmail) || !validEmail(profileEmail)) {
      logFailure(
        operationId,
        "email_state_validation",
        409,
        "manual_reconciliation_required",
      );
      return json(
        {
          error: "Auth and profile emails are incomplete; reconciliation required",
          operationId,
          recovery: "manual_reconciliation_required",
        },
        409,
      );
    }
    const authAlreadyDesired = previousAuthEmail === email;
    const profileAlreadyDesired = profileEmail === email;
    if (
      previousAuthEmail !== profileEmail &&
      !authAlreadyDesired &&
      !profileAlreadyDesired
    ) {
      // Never choose a side of an unrelated pre-existing mismatch.
      logFailure(
        operationId,
        "email_state_mismatch",
        409,
        "manual_reconciliation_required",
      );
      return json(
        {
          error: "Auth and profile emails differ; reconciliation required",
          operationId,
          recovery: "manual_reconciliation_required",
        },
        409,
      );
    }

    const desiredPermissions =
      body.permissions === undefined
        ? target.permissions
        : cleanPermissions(body.permissions);
    const desiredActive =
      body.is_active === undefined ? target.is_active : body.is_active === true;
    const profileUpdate: JsonObject = {
      email,
      display_name: name,
      is_active: desiredActive,
    };
    if (body.permissions !== undefined) {
      profileUpdate.permissions = desiredPermissions;
    }
    const profileMatches = (row: any): boolean => {
      if (!row) return false;
      const actualPermissions = cleanPermissions(row.permissions);
      const expectedPermissions = cleanPermissions(desiredPermissions);
      return (
        row.id === targetId &&
        sameEmail(row.email, email) &&
        row.display_name === name &&
        row.role === "secondary" &&
        row.parent_id === caller.id &&
        row.deleted_at == null &&
        row.is_active === desiredActive &&
        row.permissions &&
        typeof row.permissions === "object" &&
        !Array.isArray(row.permissions) &&
        permissionKeys.every(
          (key) => actualPermissions[key] === expectedPermissions[key],
        )
      );
    };

    const updateOperation = await beginOperation(targetId);
    if (updateOperation.error) return updateOperation.error;

    // Reads used for recovery are retried only for transient failures. Writes
    // are never retried blindly: a lost response is resolved by reading state.
    const readWithRetry = async (
      read: () => Promise<ApiResult>,
    ): Promise<ApiResult> => {
      let result = await read();
      if (!result.ok && (result.status === 0 || result.status >= 500)) {
        result = await read();
      }
      return result;
    };
    const readSnapshot = async (): Promise<AccountSnapshot | null> => {
      const [profileResult, authResult] = await Promise.all([
        readWithRetry(() =>
          rest(
            `/profiles?id=eq.${encodeURIComponent(targetId)}&select=${profileSelect}&limit=1`,
          ),
        ),
        readWithRetry(() =>
          authAdmin(`/admin/users/${encodeURIComponent(targetId)}`, "GET"),
        ),
      ]);
      const profile = profileResult.ok && Array.isArray(profileResult.data)
        ? profileResult.data[0]
        : null;
      if (
        !profileResult.ok ||
        !authResult.ok ||
        !profile ||
        profile.id !== targetId ||
        profile.role !== "secondary" ||
        profile.parent_id !== caller.id ||
        profile.deleted_at != null ||
        authResult.data?.id !== targetId
      ) {
        return null;
      }
      return {
        auth: authResult.data,
        profile,
        authEmail: normalizeEmail(authResult.data.email),
        profileEmail: normalizeEmail(profile.email),
      };
    };

    const manualRecovery = async (
      stage: string,
      status: number,
      message: string,
      recovery = "manual_reconciliation_required",
      authEmailRestored?: boolean | null,
    ): Promise<Response> => {
      // Keep an auditable marker for update failures. Unlike create/delete,
      // update retries are safe after a fresh Auth/Profiles read, so the
      // marker is cleared by the next verified completion rather than making
      // a transient read failure permanently unretryable.
      if (updateOperation.row.status === "pending") {
        const marked = await markOperationReconciliationRequired(
          targetId,
          updateOperation.row,
        );
        if (!marked) claimFailed = true;
      }
      logFailure(operationId, stage, status, recovery);
      const recoveryBody: Record<string, unknown> = {
        stage,
        authEmail: recovery,
        retry: "retry_or_reconcile",
      };
      if (authEmailRestored !== undefined) {
        recoveryBody.authEmailRestored = authEmailRestored;
      }
      return json(
        {
          error: message,
          operationId,
          recovery: recoveryBody,
        },
        status,
      );
    };

    // Compensation is successful only when a fresh Auth read proves that the
    // old email is actually restored. A lost PUT response is handled the same
    // way as any other ambiguous write.
    const restoreAuthEmail = async (
      expectedCurrentEmail: string,
    ): Promise<boolean> => {
      // If another actor already restored the old email, do not issue a second
      // PUT. If the state changed to something unrelated, fail closed instead.
      const before = await readWithRetry(() =>
        authAdmin(`/admin/users/${encodeURIComponent(targetId)}`, "GET"),
      );
      if (!before.ok || before.data?.id !== targetId) {
        logFailure(
          operationId,
          "auth_email_restore_before_verify",
          upstreamStatus(before),
          "auth_email_restore_failed",
        );
        return false;
      }
      const beforeEmail = normalizeEmail(before.data.email);
      if (beforeEmail === previousAuthEmail) return true;
      if (beforeEmail !== expectedCurrentEmail) {
        logFailure(
          operationId,
          "auth_email_restore_unexpected_state",
          409,
          "auth_email_restore_failed",
        );
        return false;
      }

      const rollback = await authAdmin(
        `/admin/users/${encodeURIComponent(targetId)}`,
        "PUT",
        { email: previousAuthEmailRaw, email_confirm: true },
      );
      const current = await readWithRetry(() =>
        authAdmin(`/admin/users/${encodeURIComponent(targetId)}`, "GET"),
      );
      if (
        current.ok &&
        current.data?.id === targetId &&
        normalizeEmail(current.data.email) === previousAuthEmail
      ) {
        return true;
      }
      logFailure(
        operationId,
        rollback.ok ? "auth_email_restore_verify" : "auth_email_restore",
        upstreamStatus(rollback.ok ? current : rollback),
        "auth_email_restore_failed",
      );
      return false;
    };

    let authWriteAttempted = false;
    let snapshot: AccountSnapshot = {
      auth: authBefore.data,
      profile: target,
      authEmail: previousAuthEmail,
      profileEmail,
    };

    if (
      updateOperation.row.status === "completed" &&
      updateOperation.row.result?.reconciliation_required !== true
    ) {
      const completedSnapshot = await readSnapshot();
      if (
        !completedSnapshot ||
        completedSnapshot.authEmail !== email ||
        completedSnapshot.profileEmail !== email ||
        !profileMatches(completedSnapshot.profile)
      ) {
        return await manualRecovery(
          "update_completed_state_changed",
          409,
          "A completed update no longer matches the current account; manual reconciliation required",
        );
      }
      return json({
        ok: true,
        profile: completedSnapshot.profile,
        operationId,
        verified: true,
      });
    }

    if (previousAuthEmail !== email) {
      authWriteAttempted = true;
      const authUpdate = await authAdmin(
        `/admin/users/${encodeURIComponent(targetId)}`,
        "PUT",
        { email, email_confirm: true },
      );
      // Always re-read after Auth PUT, including when its response was lost.
      const afterAuth = await readSnapshot();
      if (!afterAuth) {
        return await manualRecovery(
          "auth_email_reread_failed",
          upstreamStatus(authUpdate),
          "Could not verify Auth email after update; manual reconciliation required",
        );
      }
      snapshot = afterAuth;
      if (snapshot.authEmail !== email) {
        if (
          !authUpdate.ok &&
          snapshot.authEmail === previousAuthEmail &&
          (snapshot.profileEmail === profileEmail ||
            snapshot.profileEmail === email)
        ) {
          // The write was rejected and neither side changed. A retry is safe;
          // no profile write or password change is allowed in this branch.
          logFailure(
            operationId,
            "auth_email_update",
            upstreamStatus(authUpdate),
            "auth_email_update_failed",
          );
          return json(
            {
              error: errorMessage(
                authUpdate.data,
                "Could not update auth email",
              ),
              operationId,
              recovery: "auth_email_update_failed",
              retry: "retry_same_request",
            },
            upstreamStatus(authUpdate),
          );
        }
        return await manualRecovery(
          "auth_email_update_unexpected_state",
          upstreamStatus(authUpdate),
          "Auth email is in an unexpected state; manual reconciliation required",
        );
      }
      if (!authUpdate.ok) {
        if (
          snapshot.authEmail === email &&
          snapshot.profileEmail === profileEmail &&
          snapshot.profileEmail !== email
        ) {
          // The Auth write may have committed despite its failed response.
          // Compensate before attempting the profile write, and report success
          // only if a fresh read proves the old email is restored.
          const restored = await restoreAuthEmail(email);
          if (restored) {
            return json(
              {
                error: errorMessage(
                  authUpdate.data,
                  "Could not update auth email",
                ),
                operationId,
                recovery: "auth_email_restored",
                retry: "retry_same_request",
              },
              upstreamStatus(authUpdate),
            );
          }
          return await manualRecovery(
            "auth_email_restore_failed",
            upstreamStatus(authUpdate),
            "Auth email update was ambiguous and could not be compensated; manual reconciliation required",
            "auth_email_restore_failed",
            false,
          );
        }
        if (snapshot.authEmail === email && snapshot.profileEmail === email) {
          // Both sides already contain the desired value, but the upstream
          // response was not trustworthy. Return a retryable failure rather
          // than hiding the ambiguous operation behind a success response.
          logFailure(
            operationId,
            "auth_email_update_ambiguous",
            upstreamStatus(authUpdate),
            "retry_same_request",
          );
          return json(
            {
              error: errorMessage(
                authUpdate.data,
                "Could not update auth email",
              ),
              operationId,
              recovery: {
                stage: "auth_email_update",
                authEmail: "retry_same_request",
                retry: "retry_same_request",
              },
            },
            upstreamStatus(authUpdate),
          );
        }
        return await manualRecovery(
          "auth_email_update_unexpected_state",
          upstreamStatus(authUpdate),
          "Auth and profile are in an unexpected state; manual reconciliation required",
        );
      }
    }

    if (
      snapshot.authEmail !== snapshot.profileEmail &&
      snapshot.profileEmail !== email &&
      snapshot.profileEmail !== profileEmail
    ) {
      return await manualRecovery(
        "email_state_mismatch_before_profile",
        409,
        "Auth and profile emails differ; manual reconciliation required",
      );
    }

    let profileRow = snapshot.profile;
    if (!profileMatches(snapshot.profile)) {
      const updated = await rest(
        `/profiles?id=eq.${encodeURIComponent(targetId)}`,
        "PATCH",
        profileUpdate,
        "return=representation",
      );
      const updatedRow = updated.ok && Array.isArray(updated.data)
        ? updated.data[0]
        : null;
      const profileFailed =
        !updated.ok ||
        !updatedRow ||
        updatedRow.id !== targetId ||
        !profileMatches(updatedRow);
      if (profileFailed) {
        const current = await readSnapshot();
        if (!current) {
          return await manualRecovery(
            "profile_update_reread_failed",
            upstreamStatus(updated),
            "Could not verify profile after update; manual reconciliation required",
          );
        }
        snapshot = current;
        const knownAuthEmail =
          current.authEmail === email || current.authEmail === previousAuthEmail;
        const knownProfileEmail =
          current.profileEmail === email || current.profileEmail === profileEmail;
        if (!knownAuthEmail || !knownProfileEmail) {
          return await manualRecovery(
            "profile_update_unexpected_state",
            upstreamStatus(updated),
            "Auth and profile are in an unexpected state; manual reconciliation required",
          );
        }
        if (current.authEmail === email && current.profileEmail === email) {
          if (!profileMatches(current.profile)) {
            return await manualRecovery(
              "profile_update_unexpected_state",
              upstreamStatus(updated),
              "The profile email matches but its other requested fields do not; manual reconciliation required",
            );
          }
          // The PATCH may have committed despite its failed/empty response.
          // Keep the operation visible as a retryable failure; the next identical
          // request will converge without repeating the committed write.
          logFailure(
            operationId,
            "profile_update_ambiguous",
            upstreamStatus(updated),
            "retry_same_request",
          );
          return json(
            {
              error: errorMessage(updated.data, "Could not update profile"),
              operationId,
              recovery: {
                stage: "profile_update",
                authEmail: "retry_same_request",
                authEmailRestored: null,
                retry: "retry_same_request",
              },
            },
            upstreamStatus(updated),
          );
        } else if (
          current.authEmail === email &&
          current.profileEmail !== email
        ) {
          if (
            authWriteAttempted &&
            previousAuthEmail !== email &&
            current.profileEmail === profileEmail
          ) {
            // Auth changed in this request and the profile is still at its
            // original value. Restore Auth, then prove the restoration.
            const restored = await restoreAuthEmail(email);
            if (restored) {
              logFailure(
                operationId,
                "profile_update_compensated",
                upstreamStatus(updated),
                "auth_email_restored",
              );
              return json(
                {
                  error: errorMessage(updated.data, "Could not update profile"),
                  operationId,
                  recovery: {
                    stage: "profile_update",
                    authEmail: "auth_email_restored",
                    authEmailRestored: true,
                    retry: "retry_same_request",
                  },
                },
                upstreamStatus(updated),
              );
            }
            return await manualRecovery(
              "profile_update_compensation_failed",
              upstreamStatus(updated),
              "Profile update failed and Auth email could not be restored; manual reconciliation required",
              "auth_email_restore_failed",
              false,
            );
          }
          // Auth was already at the desired value when this request began.
          // Do not roll it back to an older value; retry the idempotent PATCH.
          logFailure(
            operationId,
            "profile_update_retry",
            upstreamStatus(updated),
            "profile_update_retry",
          );
          return json(
            {
              error: errorMessage(updated.data, "Could not update profile"),
              operationId,
              recovery: {
                stage: "profile_update",
                authEmail: "profile_update_retry",
                authEmailRestored: null,
                retry: "retry_same_request",
              },
            },
            upstreamStatus(updated),
          );
        } else if (
          current.profileEmail === email &&
          current.authEmail !== email
        ) {
          // The profile committed but Auth did not. Repair Auth only when this
          // request owns the Auth transition; otherwise fail closed.
          if (!authWriteAttempted) {
            return await manualRecovery(
              "profile_update_auth_mismatch",
              upstreamStatus(updated),
              "Auth and profile emails differ; manual reconciliation required",
            );
          }
          const repairBefore = await readWithRetry(() =>
            authAdmin(`/admin/users/${encodeURIComponent(targetId)}`, "GET"),
          );
          const repairBeforeEmail = repairBefore.ok
            ? normalizeEmail(repairBefore.data?.email)
            : "";
          if (
            !repairBefore.ok ||
            repairBefore.data?.id !== targetId ||
            (repairBeforeEmail !== email &&
              repairBeforeEmail !== previousAuthEmail)
          ) {
            return await manualRecovery(
              "profile_update_auth_repair_failed",
              upstreamStatus(repairBefore),
              "Auth changed unexpectedly before repair; manual reconciliation required",
            );
          }
          // Do not overwrite an unrelated concurrent email change. If Auth
          // already has the desired value, only verify it; otherwise repair
          // from the exact state observed above.
          const authRepair = repairBeforeEmail === email
            ? { ok: true, status: 200, data: repairBefore.data }
            : await authAdmin(
                `/admin/users/${encodeURIComponent(targetId)}`,
                "PUT",
                { email, email_confirm: true },
              );
          const repaired = await readSnapshot();
          if (
            !repaired ||
            repaired.authEmail !== email ||
            repaired.profileEmail !== email
          ) {
            return await manualRecovery(
              "profile_update_auth_repair_failed",
              upstreamStatus(authRepair),
              "Could not synchronize Auth after profile update; manual reconciliation required",
            );
          }
          if (!profileMatches(repaired.profile)) {
            return await manualRecovery(
              "profile_update_unexpected_state",
              upstreamStatus(updated),
              "The repaired profile does not match the requested fields; manual reconciliation required",
            );
          }
          // The PATCH response was not trustworthy even though the fresh read
          // now proves convergence. Keep the first operation visible as a
          // retryable failure; an identical retry will verify without writes.
          logFailure(
            operationId,
            "profile_update_auth_repair_ambiguous",
            upstreamStatus(updated.ok ? authRepair : updated),
            "retry_same_request",
          );
          return json(
            {
              error: errorMessage(
                updated.data,
                "Could not update profile",
              ),
              operationId,
              recovery: {
                stage: "profile_update",
                authEmail: "retry_same_request",
                authEmailRestored: null,
                retry: "retry_same_request",
              },
            },
            upstreamStatus(updated.ok ? authRepair : updated),
          );
        } else if (
          current.authEmail === previousAuthEmail &&
          current.profileEmail === profileEmail
        ) {
          // Neither side changed, or compensation already restored the old
          // value. Return a retryable failure, never a false success.
          logFailure(
            operationId,
            "profile_update_no_commit",
            upstreamStatus(updated),
            authWriteAttempted
              ? "auth_email_already_restored"
              : "profile_update_retry",
          );
          return json(
            {
              error: errorMessage(updated.data, "Could not update profile"),
              operationId,
              recovery: {
                stage: "profile_update",
                authEmail: authWriteAttempted
                  ? "auth_email_already_restored"
                  : "profile_update_retry",
                authEmailRestored: authWriteAttempted ? true : null,
                retry: "retry_same_request",
              },
            },
            upstreamStatus(updated),
          );
        } else {
          return await manualRecovery(
            "profile_update_unexpected_state",
            upstreamStatus(updated),
            "Auth and profile are in an unexpected state; manual reconciliation required",
          );
        }
      } else {
        profileRow = updatedRow;
      }
    }

    // Password changes are separate from compensating email writes. Even a
    // password failure must never be returned as overall success.
    if (password) {
      const passwordUpdate = await authAdmin(
        `/admin/users/${encodeURIComponent(targetId)}`,
        "PUT",
        { password },
      );
      if (!passwordUpdate.ok) {
        const afterPassword = await readSnapshot();
        if (
          !afterPassword ||
          afterPassword.authEmail !== email ||
          afterPassword.profileEmail !== email
        ) {
          return await manualRecovery(
            "password_update_email_verification_failed",
            upstreamStatus(passwordUpdate),
            "Password update failed and email state could not be verified; manual reconciliation required",
          );
        }
        logFailure(
          operationId,
          "auth_password_update",
          upstreamStatus(passwordUpdate),
          "retry_same_request",
        );
        return json(
          {
            error: "Auth password could not be updated; email/profile changes were kept",
            operationId,
            recovery: {
              stage: "auth_password_update",
              retry: "retry_same_request",
            },
          },
          upstreamStatus(passwordUpdate),
        );
      }
    }

    // Final gate: no success response is allowed unless a fresh read proves
    // that Auth and Profiles contain the same requested email.
    const verified = await readSnapshot();
    if (
      !verified ||
      verified.authEmail !== email ||
      verified.profileEmail !== email ||
      !profileMatches(verified.profile)
    ) {
      return await manualRecovery(
        verified && verified.authEmail === email && verified.profileEmail === email
          ? "final_profile_verification_failed"
          : "final_email_verification_failed",
        409,
        "Auth and profile could not be verified; manual reconciliation required",
        verified && verified.authEmail === email && verified.profileEmail === email
          ? "manual_reconciliation_required"
          : "auth_profile_mismatch",
      );
    }
    if (!await markOperationCompleted(targetId, updateOperation.row)) {
      claimFailed = true;
      const claim = activeClaim as ActiveClaim | null;
      if (claim) {
        await markOperationReconciliationRequired(claim.resourceId, claim.row);
      }
      return await manualRecovery(
        "update_operation_complete",
        502,
        "The account was updated but the operation result could not be persisted; manual reconciliation required",
      );
    }
    return json({ ok: true, profile: verified.profile, operationId, verified: true });
  }

  return json({ error: "Unsupported account action" }, 400);
  } catch (error) {
    claimFailed = accountMutationAttempted;
    const claim = activeClaim as ActiveClaim | null;
    if (claim && accountMutationAttempted) {
      await markOperationReconciliationRequired(claim.resourceId, claim.row);
    }
    throw error;
  } finally {
    const claim = activeClaim as ActiveClaim | null;
    if (claim && !claimFailed) {
      const current = await readOperation(claim.resourceId);
      if (
        !current.error &&
        current.row?.claim_token === claimToken &&
        current.row?.status === "pending" &&
        current.row?.result?.reconciliation_required !== true
      ) {
        await releaseOperationClaim(claim.resourceId, current.row);
      }
    }
  }
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }
  const operationId = crypto.randomUUID();
  try {
    return await main(request, operationId);
  } catch {
    // Do not serialize an exception: upstream errors can contain request
    // bodies, email addresses, or other sensitive account data.
    console.error(JSON.stringify({ operationId, stage: "unhandled" }));
    return json({ error: "Internal server error", operationId }, 500);
  }
});
