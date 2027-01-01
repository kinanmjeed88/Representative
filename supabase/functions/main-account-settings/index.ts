// Self-service settings for the authenticated main account.
// The service-role key stays in the function environment and is never sent to
// the Flutter app. No account id, role, or permissions are accepted from clients.

// Minimum password length. Must match supabase/functions/_shared/password.ts
// and lib/password_policy.dart; _shared/password_test.ts fails on drift.
const MIN_PASSWORD_LENGTH = 6;
const PASSWORD_TOO_SHORT_MESSAGE =
  `Password must contain at least ${MIN_PASSWORD_LENGTH} characters`;
function isPasswordLongEnough(password: string): boolean {
  return password.length >= MIN_PASSWORD_LENGTH;
}

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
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
  if (!supabaseUrl || !serviceRoleKey) {
    return json({ error: "Account settings service is not configured" }, 500);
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
    return { ok: response.ok, status: response.status, data: await readBody(response) };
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
    return { ok: response.ok, status: response.status, data: await readBody(response) };
  }

  const authorization = request.headers.get("Authorization") ?? "";
  const token = authorization.startsWith("Bearer ")
    ? authorization.slice("Bearer ".length)
    : "";
  if (!token) return json({ error: "Authentication required" }, 401);

  // Verify the caller's JWT independently of the client-supplied profile data.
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
    `/profiles?id=eq.${encodeURIComponent(callerId)}&select=id,email,role,is_active,deleted_at&limit=1`,
  );
  const caller = callerResult.ok ? callerResult.data?.[0] : null;
  if (
    !caller ||
    caller.role !== "main" ||
    caller.is_active !== true ||
    caller.deleted_at != null
  ) {
    return json({ error: "Only the active main account can change its settings" }, 403);
  }

  let body: JsonObject;
  try {
    body = (await request.json()) as JsonObject;
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }

  const name = String(body.name ?? "").trim();
  const email = String(body.email ?? "").trim().toLowerCase();
  const password = String(body.password ?? "");
  if (!name || name.length > 120) {
    return json({ error: "A valid account name is required" }, 400);
  }
  if (!validEmail(email)) return json({ error: "Invalid email" }, 400);
  if (password && !isPasswordLongEnough(password)) {
    return json({ error: PASSWORD_TOO_SHORT_MESSAGE }, 400);
  }

  const currentMetadata =
    authUser.user_metadata && typeof authUser.user_metadata === "object"
      ? (authUser.user_metadata as JsonObject)
      : {};
  const authUpdate: JsonObject = {
    user_metadata: {
      ...currentMetadata,
      app_role: "main",
      display_name: name,
    },
  };
  if (email !== String(caller.email ?? "").toLowerCase()) {
    authUpdate.email = email;
    // Match the existing account-manager behavior and the project's confirmed
    // email setup, while keeping the profile email synchronized.
    authUpdate.email_confirm = true;
  }
  if (password) authUpdate.password = password;

  const updatedAuth = await authAdmin(
    `/admin/users/${encodeURIComponent(callerId)}`,
    "PUT",
    authUpdate,
  );
  if (!updatedAuth.ok) {
    return json(
      { error: errorMessage(updatedAuth.data, "Could not update auth user") },
      updatedAuth.status,
    );
  }

  const resultingEmail =
    typeof updatedAuth.data?.email === "string" && updatedAuth.data.email
      ? updatedAuth.data.email
      : email;
  const updatedProfile = await rest(
    `/profiles?id=eq.${encodeURIComponent(callerId)}`,
    "PATCH",
    { email: resultingEmail, display_name: name },
    "return=representation",
  );
  if (!updatedProfile.ok) {
    return json(
      {
        error: errorMessage(
          updatedProfile.data,
          "Auth user was updated but the profile could not be updated",
        ),
      },
      updatedProfile.status,
    );
  }

  return json({ ok: true, profile: updatedProfile.data?.[0] ?? null });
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
    // Upstream exceptions can contain emails, request bodies, or tokens.
    // Log only a fixed stage and a broad type, never the exception itself.
    console.error(
      JSON.stringify({
        stage: "unhandled",
        errorType: error instanceof Error ? "Error" : typeof error,
      }),
    );
    return json({ error: "Internal server error" }, 500);
  }
});
