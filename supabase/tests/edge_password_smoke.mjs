// Local smoke test for the two Edge Functions' password rule.
//
// It starts a stub Supabase REST/Auth server on 127.0.0.1, runs each function
// with Deno against the stub, and checks that 5 characters are rejected while
// 6 and 8 characters are accepted. The keys below are dummy values used only
// against the local stub. It also checks key/header compatibility and fails
// closed when no low-privilege user-verification key is configured.
//
// Usage: DENO_BIN=deno node supabase/tests/edge_password_smoke.mjs
import http from 'node:http';
import { spawn } from 'node:child_process';

const DENO = process.env.DENO_BIN || 'deno';
const STUB_PORT = 4010;
const FUNCTION_PORT = 8000;
const MAIN_ID = '11111111-1111-1111-1111-111111111111';
const DUMMY_KEY = 'local-smoke-dummy-key';
const DUMMY_SECRET_KEY = 'sb_secret_local_smoke';
const DUMMY_PUBLISHABLE_KEY = 'sb_publishable_local_smoke';
const TOO_SHORT = 'Password must contain at least 6 characters';
const observedRequests = [];

const mainAuth = {
  id: MAIN_ID,
  email: 'owner@example.test',
  user_metadata: {},
  app_metadata: {},
};
const mainProfile = {
  id: MAIN_ID,
  role: 'main',
  parent_id: null,
  is_active: true,
  deleted_at: null,
  email: 'owner@example.test',
  display_name: 'Owner',
  permissions: {},
};
const authUsers = new Map([[MAIN_ID, mainAuth]]);
const profiles = new Map([[MAIN_ID, mainProfile]]);
const operations = new Map();

const stub = http.createServer((req, res) => {
  let raw = '';
  req.setEncoding('utf8');
  req.on('data', (chunk) => { raw += chunk; });
  req.on('end', () => {
    const send = (code, obj) => {
      res.writeHead(code, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(obj));
    };
    let body = {};
    try { body = raw ? JSON.parse(raw) : {}; } catch { body = {}; }
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    const path = url.pathname;
    observedRequests.push({
      method: req.method,
      path,
      apikey: req.headers.apikey,
      authorization: req.headers.authorization,
    });

    if (path === '/auth/v1/user') {
      return send(200, mainAuth);
    }
    if (path === '/auth/v1/admin/users' && req.method === 'POST') {
      const { password: _password, ...user } = body;
      const saved = { ...user, id: body.id };
      authUsers.set(saved.id, saved);
      return send(200, saved);
    }
    const authMatch = path.match(/^\/auth\/v1\/admin\/users\/([^/]+)$/);
    if (authMatch) {
      const id = decodeURIComponent(authMatch[1]);
      const existing = authUsers.get(id);
      if (req.method === 'GET') {
        return existing ? send(200, existing) : send(404, { error: 'User not found' });
      }
      if (req.method === 'PUT') {
        const { password: _password, ...changes } = body;
        const updated = { ...(existing || { id }), ...changes, id };
        authUsers.set(id, updated);
        return send(200, updated);
      }
      if (req.method === 'DELETE') {
        authUsers.delete(id);
        return send(200, { ok: true });
      }
    }
    if (path === '/rest/v1/profiles') {
      if (req.method === 'POST') {
        const saved = { ...body };
        profiles.set(saved.id, saved);
        return send(200, [saved]);
      }
      const id = (url.searchParams.get('id') || '').replace(/^eq\./, '');
      const saved = id ? profiles.get(id) : null;
      if (req.method === 'PATCH') {
        const updated = { ...(saved || { id }), ...body, id };
        profiles.set(id, updated);
        return send(200, [updated]);
      }
      return send(200, saved ? [saved] : []);
    }
    if (path === '/rest/v1/account_operations') {
      if (req.method === 'POST') {
        const saved = { ...body, completed_at: body.completed_at ?? null, result: body.result ?? null };
        operations.set(saved.operation_id, saved);
        return send(200, [saved]);
      }
      const id = (url.searchParams.get('operation_id') || '').replace(/^eq\./, '');
      const saved = id ? operations.get(id) : null;
      if (req.method === 'PATCH') {
        const updated = { ...(saved || { operation_id: id }), ...body };
        operations.set(id, updated);
        return send(200, [updated]);
      }
      return send(200, saved ? [saved] : []);
    }
    return send(200, []);
  });
});

function runFunction(file, overrides = {}) {
  const env = {
    ...process.env,
    SUPABASE_URL: `http://127.0.0.1:${STUB_PORT}`,
    SUPABASE_SERVICE_ROLE_KEY: DUMMY_KEY,
    ...overrides,
  };
  // Do not let host Supabase defaults change the local test mode.
  for (const name of [
    'SUPABASE_SECRET_KEYS',
    'SUPABASE_PUBLISHABLE_KEYS',
    'SUPABASE_ANON_KEY',
    'ACCOUNT_MANAGER_SERVICE_KEY',
  ]) {
    if (!(name in overrides)) delete env[name];
  }
  const child = spawn(DENO, ['run', '--allow-net', '--allow-env', file], {
    env,
    stdio: 'ignore',
  });
  return child;
}

async function waitForFunction() {
  for (let i = 0; i < 80; i++) {
    try {
      await fetch(`http://127.0.0.1:${FUNCTION_PORT}/`);
      return;
    } catch {
      await new Promise((r) => setTimeout(r, 250));
    }
  }
  throw new Error('Edge Function did not start');
}

async function post(body) {
  const response = await fetch(`http://127.0.0.1:${FUNCTION_PORT}/`, {
    method: 'POST',
    headers: { Authorization: 'Bearer local-user-token', 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  return { status: response.status, json: await response.json() };
}

const cases = [
  { label: '5 characters', password: 'abcde', expectRejected: true },
  { label: '6 characters', password: 'abcdef', expectRejected: false },
  { label: '8 characters', password: 'abcdefgh', expectRejected: false },
];

const failures = [];
function check(name, ok, detail) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${detail ? ` (${detail})` : ''}`);
  if (!ok) failures.push(name);
}

async function runSuite(
  file,
  buildBody,
  label,
  overrides = {},
  expectedUserKey = DUMMY_PUBLISHABLE_KEY,
  legacyHeaderMode = false,
) {
  const requestStart = observedRequests.length;
  const child = runFunction(file, overrides);
  try {
    await waitForFunction();
    for (const c of cases) {
      const result = await post(buildBody(c.password));
      const rejected = result.status === 400 && result.json.error === TOO_SHORT;
      const accepted = result.status === 200 && result.json.ok === true;
      const ok = c.expectRejected ? rejected : accepted;
      check(`${label}: ${c.label} ${c.expectRejected ? 'rejected' : 'accepted'}`, ok, `HTTP ${result.status}`);
    }
    if (overrides.SUPABASE_SECRET_KEYS || legacyHeaderMode) {
      const suiteRequests = observedRequests.slice(requestStart);
      const adminRequests = suiteRequests.filter((request) =>
        request.path.startsWith('/rest/v1/') || request.path.startsWith('/auth/v1/admin/'));
      const userRequests = suiteRequests.filter((request) => request.path === '/auth/v1/user');
      const expectedAdminKey = legacyHeaderMode ? DUMMY_KEY : DUMMY_SECRET_KEY;
      const adminOk = adminRequests.length > 0 && adminRequests.every((request) =>
        request.apikey === expectedAdminKey &&
        (legacyHeaderMode
          ? request.authorization === `Bearer ${DUMMY_KEY}`
          : request.authorization === undefined));
      const userOk = userRequests.length > 0 && userRequests.every((request) =>
        request.apikey === expectedUserKey &&
        request.authorization === 'Bearer local-user-token');
      check(`${label}: ${legacyHeaderMode ? 'legacy' : 'current default'} keys use the correct headers`,
        adminOk && userOk, `admin=${adminRequests.length} user=${userRequests.length}`);
    }
  } finally {
    child.kill('SIGTERM');
    await new Promise((r) => setTimeout(r, 300));
  }
}

const accountManagerBody = (password, prefix = '33333333-3333-3333-3333-') => ({
  action: 'create', name: 'Staff', email: 'staff@example.test', password, permissions: {},
  operationId: `${prefix}${String(password.length).padStart(12, '0')}`,
});

async function runMissingUserKeyCase() {
  const requestStart = observedRequests.length;
  const child = runFunction('supabase/functions/account-manager/index.ts', {
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: DUMMY_SECRET_KEY }),
    SUPABASE_SERVICE_ROLE_KEY: DUMMY_SECRET_KEY,
    ACCOUNT_MANAGER_SERVICE_KEY: DUMMY_SECRET_KEY,
  });
  try {
    await waitForFunction();
    const result = await post(accountManagerBody('abcdef', '55555555-5555-5555-5555-'));
    check(
      'account-manager secret-only without low-privilege user key fails closed',
      result.status === 500 && observedRequests.length === requestStart,
      `HTTP ${result.status}`,
    );
  } finally {
    child.kill('SIGTERM');
    await new Promise((r) => setTimeout(r, 300));
  }
}

stub.listen(STUB_PORT, '127.0.0.1', async () => {
  try {
    await runSuite(
      'supabase/functions/account-manager/index.ts',
      accountManagerBody,
      'account-manager',
      {
        SUPABASE_SECRET_KEYS: JSON.stringify({ default: DUMMY_SECRET_KEY }),
        SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: DUMMY_PUBLISHABLE_KEY }),
      },
      DUMMY_PUBLISHABLE_KEY,
    );
    await runSuite(
      'supabase/functions/account-manager/index.ts',
      (password) => accountManagerBody(password, '44444444-4444-4444-4444-'),
      'account-manager secret admin + legacy user key',
      {
        SUPABASE_SECRET_KEYS: JSON.stringify({ default: DUMMY_SECRET_KEY }),
        SUPABASE_SERVICE_ROLE_KEY: DUMMY_KEY,
      },
      DUMMY_KEY,
    );
    await runSuite(
      'supabase/functions/main-account-settings/index.ts',
      (password) => ({ name: 'Owner', email: 'owner@example.test', password }),
      'main-account-settings',
      {},
      DUMMY_KEY,
      true,
    );
    await runMissingUserKeyCase();
  } catch (error) {
    failures.push(String(error));
    console.log(`FAIL ${String(error)}`);
  } finally {
    stub.close();
    console.log(failures.length === 0 ? 'All Edge password smoke checks passed.' : `${failures.length} check(s) failed.`);
    process.exitCode = failures.length === 0 ? 0 : 1;
  }
});
