// ROLLBACK SNAPSHOT — production account-manager v9 (verified 2027-01-02).
// This is the exact body deployed to project qeejpdijhksxkmtzpbdj as
// account-manager v9 (based on the previous production v6 plus
// can_full_access support and the verified/operationId response envelope).
// It exists only so the previous working version can be redeployed with
// Supabase CLI if the repo-version upgrade in
// docs/ACCOUNT_MANAGER_PRODUCTION_UPGRADE_PLAN.md ever needs rolling back:
//
//   cp supabase/functions/account-manager/index.ts /tmp/repo-index.ts.bak
//   cp docs/account-manager-v9.snapshot.ts supabase/functions/account-manager/index.ts
//   SUPABASE_ACCESS_TOKEN=... npx supabase functions deploy account-manager --remote=qeejpdijhksxkmtzpbdj --use-api
//   cp /tmp/repo-index.ts.bak supabase/functions/account-manager/index.ts

// Secure secondary-account management for the supermarket app.
// The service-role key is read only from the function environment, never from
// the Flutter bundle or this repository.

// Minimum password length. Must match supabase/functions/_shared/password.ts
// and lib/password_policy.dart; _shared/password_test.ts fails on drift.
const MIN_PASSWORD_LENGTH = 6;
const PASSWORD_TOO_SHORT_MESSAGE =
  `Password must contain at least ${MIN_PASSWORD_LENGTH} characters`;
function isPasswordLongEnough(password: string): boolean {
  return password.length >= MIN_PASSWORD_LENGTH;
}

const supabaseUrl =
  Deno.env.get("SUPABASE_URL") ??
  "https://qeejpdijhksxkmtzpbdj.supabase.co";
const serviceRoleKey =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ??
  Deno.env.get("ACCOUNT_MANAGER_SERVICE_KEY") ??
  "";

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
  // can_full_access: a secondary granted this key behaves like the main
  // account for store data, so it expands to every permission. The database
  // trigger enforces the same invariant for any other writer.
  const fullAccess = source.can_full_access === true;
  return Object.fromEntries(
    permissionKeys.map((key) => [key, fullAccess || source[key] === true]),
  );
}

function validEmail(value: unknown): value is string {
  return typeof value === "string" && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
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

async function main(request: Request) {
  if (!serviceRoleKey) {
    return json({ error: "Supabase service-role secret is not configured" }, 500);
  }

  const adminHeaders: Record<string, string> = {
    apikey: serviceRoleKey,
    Authorization: `Bearer ${serviceRoleKey}`,
    "Content-Type": "application/json",
  };

  async function rest(
    path: string,
    method = "GET",
    body?: unknown,
    prefer?: string,
  ): Promise<ApiResult> {
    const headers: Record<string, string> = { ...adminHeaders };
    if (prefer) headers.Prefer = prefer;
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
  }

  async function authAdmin(
    path: string,
    method = "GET",
    body?: unknown,
  ): Promise<ApiResult> {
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
  }

  const authorization = request.headers.get("Authorization") ?? "";
  const token = authorization.startsWith("Bearer ")
    ? authorization.slice("Bearer ".length)
    : "";
  if (!token) return json({ error: "Authentication required" }, 401);

  // Verify the caller's user JWT, then load the caller profile with the
  // service role. Only an active main profile may manage child accounts.
  const userResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
    headers: {
      apikey: serviceRoleKey,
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
    body = (await request.json()) as JsonObject;
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }

  const action = body.action;
  if (action !== "create" && action !== "update" && action !== "delete") {
    return json({ error: "Unknown action" }, 400);
  }
  const name = String(body.name ?? "").trim();
  if (action !== "delete" && (!name || name.length > 120)) {
    return json({ error: "A valid account name is required" }, 400);
  }

  if (action === "create") {
    const email = String(body.email ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    if (!validEmail(email)) return json({ error: "Invalid email" }, 400);
    if (!isPasswordLongEnough(password)) {
      return json({ error: PASSWORD_TOO_SHORT_MESSAGE }, 400);
    }

    const created = await authAdmin("/admin/users", "POST", {
      email,
      password,
      email_confirm: true,
      user_metadata: { app_role: "secondary", display_name: name },
    });
    if (!created.ok) {
      return json(
        { error: errorMessage(created.data, "Could not create auth user") },
        created.status,
      );
    }
    const user = created.data;
    const profile = await rest("/profiles", "POST", {
      id: user.id,
      email: user.email ?? email,
      display_name: name,
      role: "secondary",
      parent_id: caller.id,
      is_active: body.is_active === false ? false : true,
      permissions: cleanPermissions(body.permissions),
      deleted_at: null,
    }, "return=representation");
    if (!profile.ok) {
      // Do not leave an orphan auth user when profile provisioning fails.
      await authAdmin(`/admin/users/${encodeURIComponent(user.id)}`, "DELETE");
      return json(
        { error: errorMessage(profile.data, "Could not create profile") },
        profile.status,
      );
    }
    return json({ ok: true, id: user.id, email: user.email ?? email, operationId: body.operationId, verified: true });
  }

  if (action === "update" || action === "delete") {
    const targetId = String(body.id ?? "");
    if (!targetId) return json({ error: "Account id is required" }, 400);
    const targetResult = await rest(
      `/profiles?id=eq.${encodeURIComponent(targetId)}&select=id,email,role,parent_id,permissions,is_active,deleted_at&limit=1`,
    );
    const target = targetResult.ok ? targetResult.data?.[0] : null;
    if (
      !target ||
      target.role !== "secondary" ||
      target.parent_id !== caller.id ||
      target.deleted_at != null
    ) {
      return json({ error: "Secondary account not found" }, 404);
    }

    if (action === "delete") {
      const deleted = await authAdmin(
        `/admin/users/${encodeURIComponent(targetId)}`,
        "DELETE",
      );
      if (!deleted.ok) {
        return json(
          { error: errorMessage(deleted.data, "Could not delete auth user") },
          deleted.status,
        );
      }
      return json({ ok: true, operationId: body.operationId, verified: true });
    }

    const email = String(body.email ?? target.email ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    if (!validEmail(email)) return json({ error: "Invalid email" }, 400);
    if (password && !isPasswordLongEnough(password)) {
      return json({ error: PASSWORD_TOO_SHORT_MESSAGE }, 400);
    }

    const authUpdate: JsonObject = {};
    if (email !== target.email) {
      authUpdate.email = email;
      authUpdate.email_confirm = true;
    }
    if (password) authUpdate.password = password;
    if (Object.keys(authUpdate).length > 0) {
      const updatedAuth = await authAdmin(
        `/admin/users/${encodeURIComponent(targetId)}`,
        "PUT",
        authUpdate,
      );
      if (!updatedAuth.ok) {
        return json(
          { error: errorMessage(updatedAuth.data, "Could not update auth user") },
          updatedAuth.status,
        );
      }
    }

    const updated = await rest(
      `/profiles?id=eq.${encodeURIComponent(targetId)}`,
      "PATCH",
      {
        email,
        display_name: name,
        permissions: cleanPermissions(body.permissions ?? target.permissions),
        is_active: body.is_active === undefined
          ? target.is_active
          : body.is_active === true,
      },
      "return=representation",
    );
    if (!updated.ok) {
      return json(
        { error: errorMessage(updated.data, "Could not update profile") },
        updated.status,
      );
    }
    return json({ ok: true, profile: updated.data?.[0], operationId: body.operationId, verified: true });
  }

  return json({ error: "Unsupported account action" }, 400);
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }
  try {
    return await main(request);
  } catch (error) {
    console.error(error);
    return json({ error: "Internal server error" }, 500);
  }
});
