// Integration tests for account-manager's Auth/profile update compensation.
// The function and Supabase are both local stubs; no production request is made.
//
// Usage: npm exec --yes --package=deno -- node supabase/tests/account_manager_update_test.mjs
import http from 'node:http';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';

const DENO = process.env.DENO_BIN || 'deno';
const STUB_PORT = 4011;
const FUNCTION_PORT = 8000;
const APP_PROXY_PORT = 8001;
const MAIN_ID = '11111111-1111-1111-1111-111111111111';
const TARGET_ID = '22222222-2222-2222-2222-222222222222';
const OTHER_ID = '33333333-3333-3333-3333-333333333333';
const SECONDARY_ID = '44444444-4444-4444-4444-444444444444';
const OLD_EMAIL = 'old@example.test';
const NEW_EMAIL = 'new@example.test';
const DUMMY_KEY = 'local-account-manager-test-key';

const mainProfile = () => ({
  id: MAIN_ID,
  email: 'owner@example.test',
  display_name: 'Owner',
  role: 'main',
  parent_id: null,
  permissions: {},
  is_active: true,
  deleted_at: null,
});
const secondaryProfile = () => ({
  id: TARGET_ID,
  email: OLD_EMAIL,
  display_name: 'Staff',
  role: 'secondary',
  parent_id: MAIN_ID,
  permissions: { can_view_orders: true },
  is_active: true,
  deleted_at: null,
});

let state;
let scenario;
let requests;
let functionLogs = '';
let loseNextAppResponse = false;

function reset(nextScenario = {}) {
  scenario = nextScenario;
  requests = [];
  state = {
    operations: new Map(),
    auth: {
      id: TARGET_ID,
      email: OLD_EMAIL,
      password: 'old-password',
      authUpdateAttempted: false,
      restoreAttempted: false,
    },
    profile: secondaryProfile(),
  };
}

function send(res, status, value) {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(value));
}

function profileForId(id) {
  if (id === MAIN_ID) return mainProfile();
  if (id === OTHER_ID) {
    return {
      ...secondaryProfile(),
      id: OTHER_ID,
      parent_id: '55555555-5555-5555-5555-555555555555',
    };
  }
  if (id === SECONDARY_ID) {
    return { ...secondaryProfile(), id: SECONDARY_ID };
  }
  if (id === state.profile?.id) return state.profile;
  return null;
}

function record(req, body) {
  requests.push({
    method: req.method,
    path: req.url,
    bodyKeys: body && typeof body === 'object' ? Object.keys(body) : [],
    email: body && typeof body === 'object' ? body.email : undefined,
    id: body && typeof body === 'object' ? body.id : undefined,
    operationId: body && typeof body === 'object' ? body.operation_id : undefined,
    resourceId: body && typeof body === 'object' ? body.resource_id : undefined,
    requestHash: body && typeof body === 'object' ? body.request_hash : undefined,
    action: body && typeof body === 'object' ? body.action : undefined,
    apikey: req.headers.apikey,
    authorization: req.headers.authorization,
  });
}

const stub = http.createServer((req, res) => {
  let raw = '';
  req.on('data', (chunk) => { raw += chunk; });
  req.on('end', async () => {
    let body = null;
    if (raw) {
      try { body = JSON.parse(raw); } catch { body = null; }
    }
    record(req, body);
    const url = new URL(req.url || '/', `http://127.0.0.1:${STUB_PORT}`);
    const path = url.pathname;

    if (path === '/auth/v1/user') {
      const token = req.headers.authorization || '';
      if (token.includes('secondary-token')) {
        return send(res, 200, { id: SECONDARY_ID, email: OLD_EMAIL });
      }
      if (token.includes('invalid-token')) return send(res, 401, { error: 'invalid' });
      return send(res, 200, { id: MAIN_ID, email: 'owner@example.test' });
    }

    if (path === '/rest/v1/account_operations' && req.method === 'GET') {
      if (scenario.operationReadFailure) {
        return send(res, 500, { message: 'operation read unavailable' });
      }
      const operationId = (url.searchParams.get('operation_id') || '').replace(/^eq\./, '');
      const row = state.operations.get(operationId);
      return send(res, 200, row ? [row] : []);
    }

    if (path === '/rest/v1/account_operations' && req.method === 'POST') {
      if (scenario.operationCreateFailure) {
        return send(res, 500, { message: 'operation insert unavailable' });
      }
      const operationId = body?.operation_id;
      if (state.operations.has(operationId)) {
        return send(res, 409, { message: 'duplicate operation' });
      }
      const row = {
        ...body,
        status: body?.status || 'pending',
        created_at: new Date().toISOString(),
        completed_at: null,
      };
      state.operations.set(operationId, row);
      if (scenario.operationCreateCommittedButFailed) {
        return send(res, 500, { message: 'operation insert committed but response lost' });
      }
      return send(res, 201, [row]);
    }

    if (path === '/rest/v1/account_operations' && req.method === 'PATCH') {
      if (scenario.operationCompleteFailure) {
        return send(res, 500, { message: 'operation completion unavailable' });
      }
      const operationId = (url.searchParams.get('operation_id') || '').replace(/^eq\./, '');
      const row = state.operations.get(operationId);
      if (!row) return send(res, 200, []);
      const callerFilter = url.searchParams.get('caller_id');
      const statusFilter = url.searchParams.get('status');
      const claimFilter = url.searchParams.get('claim_token');
      if (callerFilter && row.caller_id !== callerFilter.replace(/^eq\./, '')) {
        return send(res, 200, []);
      }
      if (statusFilter && row.status !== statusFilter.replace(/^eq\./, '')) {
        return send(res, 200, []);
      }
      if (claimFilter === 'is.null' && row.claim_token != null) {
        return send(res, 200, []);
      }
      if (claimFilter?.startsWith('eq.') && row.claim_token !== claimFilter.slice(3)) {
        return send(res, 200, []);
      }
      Object.assign(row, body || {});
      return send(res, 200, [row]);
    }

    if (path === '/rest/v1/profiles' && req.method === 'GET') {
      const idValue = url.searchParams.get('id') || '';
      const id = idValue.startsWith('eq.') ? idValue.slice(3) : idValue;
      if (
        scenario.profileRereadFailureAfterUpdate &&
        id === TARGET_ID &&
        state.profile.email === NEW_EMAIL
      ) {
        return send(res, 500, { message: 'profile re-read unavailable' });
      }
      const profile = profileForId(id);
      if (scenario.profileInitialWrongId && id === TARGET_ID && profile) {
        return send(res, 200, [{ ...profile, id: OTHER_ID }]);
      }
      if (
        scenario.profileFinalNameMismatch &&
        id === TARGET_ID &&
        profile?.display_name === 'Staff Updated'
      ) {
        return send(res, 200, [{ ...profile, display_name: 'Unexpected' }]);
      }
      return send(res, 200, profile ? [profile] : []);
    }

    if (path === '/rest/v1/profiles' && req.method === 'POST') {
      if (
        !scenario.createProfileSuccess &&
        !scenario.createProfileMalformed &&
        !scenario.createProfileIgnored &&
        !scenario.createProfileCommittedButFailed
      ) {
        return send(res, 404, { message: 'profile create unavailable' });
      }
      const createdProfile = {
        id: body?.id,
        email: body?.email,
        display_name: body?.display_name,
        role: body?.role,
        parent_id: body?.parent_id,
        permissions: body?.permissions,
        is_active: body?.is_active,
        deleted_at: null,
      };
      if (!scenario.createProfileIgnored) {
        state.profile = scenario.createProfileMalformed
          ? { ...createdProfile, display_name: 'Unexpected' }
          : createdProfile;
      }
      return send(
        res,
        scenario.createProfileCommittedButFailed ? 500 : 200,
        [createdProfile],
      );
    }

    if (path === '/rest/v1/profiles' && req.method === 'PATCH') {
      if (scenario.profileNetworkFailure) {
        req.socket.destroy();
        return;
      }
      if (scenario.profileDuplicateFailure) {
        return send(res, 409, { message: 'duplicate profile email' });
      }
      if (scenario.profileFailure === 'http') {
        return send(res, 500, { message: 'profile unavailable' });
      }
      if (scenario.profileEmpty) return send(res, 200, []);
      const patchIdValue = url.searchParams.get('id') || '';
      const patchId = patchIdValue.startsWith('eq.') ? patchIdValue.slice(3) : patchIdValue;
      if (state.profile?.id !== patchId) return send(res, 200, []);
      state.profilePatchAttempted = true;
      Object.assign(state.profile, body || {});
      if (scenario.authRepairUnexpected) {
        state.auth.email = OLD_EMAIL;
        state.auth.repairReadArmed = true;
        state.auth.repairReadCount = 0;
      }
      if (scenario.profileWrongEmail) {
        state.profile.email = 'unexpected@example.test';
      }
      if (scenario.profileWrongName) {
        state.profile.display_name = 'Unexpected';
      }
      if (scenario.profileOwnerChanged) {
        state.profile.parent_id = OTHER_ID;
      }
      if (scenario.profileCommitAuthRollback) {
        state.auth.email = OLD_EMAIL;
        return send(res, 500, { message: 'profile committed but Auth reverted' });
      }
      if (scenario.profileCommittedButFailed) {
        return send(res, 500, { message: 'response lost after commit' });
      }
      return send(res, 200, [state.profile]);
    }

    if (path === '/auth/v1/admin/users' && req.method === 'POST') {
      if (scenario.concurrentCreateDelay) {
        await new Promise((resolve) => setTimeout(resolve, 250));
      }
      if (scenario.duplicateCreate) {
        return send(res, 422, { message: 'duplicate email' });
      }
      const user = {
        id: body?.id || TARGET_ID,
        email: scenario.createAuthEmailMismatch
          ? 'unexpected@example.test'
          : body?.email || NEW_EMAIL,
        app_metadata: body?.app_metadata || {},
        user_metadata: body?.user_metadata || {},
      };
      if (
        state.auth?.createAttempted &&
        state.auth.id === user.id &&
        !state.auth.deleted
      ) {
        // Model the Auth primary-key/email uniqueness check on a transport
        // retry; it must not create a second logical user.
        return send(res, 422, { message: 'duplicate email' });
      }
      state.auth = {
        ...state.auth,
        ...user,
        deleted: false,
        createAttempted: true,
        createCount: (state.auth?.createCount ?? 0) + 1,
      };
      if (scenario.createAuthNetworkFailure) {
        req.socket.destroy();
        return;
      }
      return send(
        res,
        200,
        scenario.createAuthReturnedIdMismatch ? { ...user, id: OTHER_ID } : user,
      );
    }

    const match = path.match(/^\/auth\/v1\/admin\/users\/([^/]+)$/);
    if (match) {
      const id = decodeURIComponent(match[1]);
      if (
        req.method === 'GET' &&
        scenario.createPreflightReadFailure &&
        !state.auth?.createAttempted &&
        !state.auth?.preflightReadFailed
      ) {
        state.auth = { ...(state.auth || {}), preflightReadFailed: true };
        return send(res, 500, { message: 'preflight auth read unavailable' });
      }
      if (id !== TARGET_ID && id !== OTHER_ID && id !== state.auth?.id) {
        return send(res, 404, { error: 'not found' });
      }
      if (req.method === 'GET') {
        if (scenario.createAuthReadFailure && state.auth?.createAttempted) {
          return send(res, 500, { message: 'created auth verification unavailable' });
        }
        if (state.auth?.deleted) {
          if (scenario.deleteVerifyFailure) {
            return send(res, 500, { message: 'delete verification unavailable' });
          }
          return send(res, 404, { error: 'not found' });
        }
        if (scenario.authReadFailure) return send(res, 500, { message: 'auth unavailable' });
        if (scenario.authRepairUnexpected && state.auth.repairReadArmed) {
          state.auth.repairReadCount = (state.auth.repairReadCount ?? 0) + 1;
          if (state.auth.repairReadCount >= 2) {
            return send(res, 200, { id, email: 'unrelated@example.test' });
          }
        }
        if (
          scenario.authRereadFailureAfterUpdate &&
          state.auth.authUpdateAttempted &&
          state.auth.email === NEW_EMAIL
        ) {
          return send(res, 500, { message: 'auth re-read unavailable' });
        }
        if (
          scenario.restoreReadFailure &&
          state.auth.restoreAttempted &&
          state.auth.email === OLD_EMAIL
        ) {
          return send(res, 500, { message: 'restore verification unavailable' });
        }
        return send(res, 200, {
          id,
          email: state.auth.email,
          app_metadata: state.auth.app_metadata || {},
          user_metadata: state.auth.user_metadata || {},
        });
      }
      if (req.method === 'PUT') {
        if (scenario.concurrentAuthDelay && body?.email === NEW_EMAIL) {
          await new Promise((resolve) => setTimeout(resolve, 250));
        }
        if (body?.email === NEW_EMAIL) state.auth.authUpdateAttempted = true;
        if (scenario.authStaleSuccess && body?.email === NEW_EMAIL) {
          return send(res, 200, { id, email: state.auth.email });
        }
        if (scenario.authNetworkFailure && body?.email === NEW_EMAIL) {
          state.auth.email = NEW_EMAIL;
          req.socket.destroy();
          return;
        }
        if (scenario.authEmailFailure && body?.email === NEW_EMAIL) {
          return send(res, 422, { message: 'duplicate email' });
        }
        if (body?.email === OLD_EMAIL && state.auth.email === NEW_EMAIL) {
          state.auth.restoreAttempted = true;
        }
        if (scenario.rollbackNetworkFailure && body?.email === OLD_EMAIL && state.auth.email === NEW_EMAIL) {
          state.auth.email = OLD_EMAIL;
          req.socket.destroy();
          return;
        }
        if (scenario.rollbackFailure && body?.email === OLD_EMAIL && state.auth.email === NEW_EMAIL) {
          return send(res, 500, { message: 'rollback unavailable' });
        }
        if (scenario.passwordFailure && body?.password) {
          return send(res, 500, { message: 'password unavailable' });
        }
        if (body?.email) {
          state.auth.email = body.email;
          if (scenario.authEmailCommittedButFailed) {
            return send(res, 500, { message: 'auth response lost after commit' });
          }
        }
        if (body?.password) state.auth.password = body.password;
        return send(res, 200, { id, email: state.auth.email });
      }
      if (req.method === 'DELETE') {
        if (scenario.concurrentDeleteDelay) {
          await new Promise((resolve) => setTimeout(resolve, 250));
        }
        if (scenario.cleanupFailure) return send(res, 500, { message: 'cleanup unavailable' });
        if (scenario.deleteFailure) return send(res, 500, { message: 'delete unavailable' });
        if (scenario.deleteIgnored) return send(res, 200, { id });
        if (scenario.deleteNetworkFailureNoCommit) {
          req.socket.destroy();
          return;
        }
        state.auth.deleted = true;
        // profiles.id references auth.users(id) on delete cascade.
        state.profile = null;
        if (scenario.deleteNetworkFailure) {
          req.socket.destroy();
          return;
        }
        return send(res, 200, { id });
      }
    }
    return send(res, 404, { error: `unhandled ${req.method} ${path}` });
  });
});

function runFunction() {
  const env = {
    ...process.env,
    SUPABASE_URL: `http://127.0.0.1:${STUB_PORT}`,
    SUPABASE_SERVICE_ROLE_KEY: DUMMY_KEY,
  };
  // Keep this suite in legacy mode even if the host has Supabase defaults.
  for (const name of [
    'SUPABASE_SECRET_KEYS',
    'SUPABASE_PUBLISHABLE_KEYS',
    'SUPABASE_ANON_KEY',
    'ACCOUNT_MANAGER_SERVICE_KEY',
  ]) delete env[name];
  const child = spawn(DENO, [
    'run', '--allow-net', '--allow-env', 'supabase/functions/account-manager/index.ts',
  ], {
    env,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  child.stdout.on('data', (chunk) => { functionLogs += chunk.toString(); });
  child.stderr.on('data', (chunk) => { functionLogs += chunk.toString(); });
  return child;
}

async function waitForFunction(child) {
  for (let i = 0; i < 100; i++) {
    if (child.exitCode !== null) throw new Error(`Function exited with ${child.exitCode}`);
    try {
      await fetch(`http://127.0.0.1:${FUNCTION_PORT}/`);
      return;
    } catch {
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
  }
  throw new Error('Edge Function did not start');
}

function operationIdFor(body) {
  const hex = createHash('sha256').update(JSON.stringify(body)).digest('hex');
  const variant = ((Number.parseInt(hex[16], 16) & 0x3) | 0x8).toString(16);
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-${variant}${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
}

async function post(body, token = 'main-token', options = {}) {
  const requestBody = {
    ...body,
    operationId: body.operationId ?? operationIdFor(body),
  };
  if (options.loseResponse) loseNextAppResponse = true;
  try {
    const response = await fetch(`http://127.0.0.1:${APP_PROXY_PORT}/`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(requestBody),
    });
    const text = await response.text();
    let json;
    try { json = JSON.parse(text); } catch { json = { raw: text }; }
    return { status: response.status, json };
  } catch (error) {
    if (options.loseResponse) return { status: 0, json: { error: 'app response lost' } };
    throw error;
  }
}

function updateBody(extra = {}) {
  return {
    action: 'update',
    id: TARGET_ID,
    name: 'Staff Updated',
    email: NEW_EMAIL,
    is_active: true,
    permissions: { can_view_orders: true },
    ...extra,
  };
}

function mutationCount() {
  return requests.filter((request) =>
    (request.method === 'PUT' || request.method === 'PATCH' || request.method === 'POST' || request.method === 'DELETE') &&
    !request.path.startsWith('/rest/v1/account_operations')
  ).length;
}

const failures = [];
async function test(name, fn) {
  try {
    await fn();
    console.log(`PASS ${name}`);
  } catch (error) {
    failures.push(name);
    console.log(`FAIL ${name}: ${error.stack || error}`);
  }
}
function assert(condition, message) {
  if (!condition) throw new Error(message);
}

stub.listen(STUB_PORT, '127.0.0.1', async () => {
  const appProxy = http.createServer((req, res) => {
    const upstream = http.request({
      host: '127.0.0.1',
      port: FUNCTION_PORT,
      path: req.url,
      method: req.method,
      headers: { ...req.headers, host: `127.0.0.1:${FUNCTION_PORT}` },
    }, (upstreamResponse) => {
      const chunks = [];
      upstreamResponse.on('data', (chunk) => chunks.push(chunk));
      upstreamResponse.on('end', () => {
        if (loseNextAppResponse) {
          loseNextAppResponse = false;
          req.socket.destroy();
          return;
        }
        res.writeHead(upstreamResponse.statusCode || 502, upstreamResponse.headers);
        res.end(Buffer.concat(chunks));
      });
    });
    upstream.on('error', () => send(res, 502, { error: 'local proxy unavailable' }));
    req.pipe(upstream);
  });
  await new Promise((resolve, reject) => {
    appProxy.once('error', reject);
    appProxy.listen(APP_PROXY_PORT, '127.0.0.1', resolve);
  });
  const child = runFunction();
  try {
    await waitForFunction(child);

    await test('create profile failure cleans up auth user and retry preserves identity', async () => {
      reset();
      const body = {
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: { can_view_orders: true },
      };
      const result = await post(body);
      assert(result.status === 404, `expected profile create failure, got ${result.status}`);
      const legacyAdmin = requests.find((request) =>
        request.method === 'POST' && request.path === '/auth/v1/admin/users');
      assert(legacyAdmin?.apikey === DUMMY_KEY &&
        legacyAdmin?.authorization === `Bearer ${DUMMY_KEY}`,
      'legacy service-role header compatibility changed');
      const legacyUser = requests.find((request) => request.path === '/auth/v1/user');
      assert(legacyUser?.apikey === DUMMY_KEY &&
        legacyUser?.authorization === 'Bearer main-token',
      'legacy user-verification header compatibility changed');
      assert(result.json.recovery === 'auth_user_deleted', JSON.stringify(result.json));
      assert(state.auth.deleted === true, 'Auth cleanup was not attempted');
      const stableId = result.json.operationId;
      scenario = { createProfileSuccess: true };
      const retry = await post(body);
      assert(retry.status === 200 && retry.json.ok === true, `create retry failed: ${JSON.stringify(retry)}`);
      assert(retry.json.id === stableId && state.auth.id === stableId, 'retry changed the Auth identity');
      assert(state.profile.id === stableId && state.profile.parent_id === MAIN_ID, 'retry changed profile ownership');
      assert(state.profile.permissions.can_view_orders === true, 'retry changed profile permissions');
      assert(state.operations.size === 1, 'retry created a second operation binding');
      const authIds = requests.filter((request) =>
        request.method === 'POST' && request.path === '/auth/v1/admin/users'
      ).map((request) => request.id);
      assert(new Set(authIds).size === 1, 'retry created a second Auth id');
    });

    await test('create cleanup failure is visible and safe', async () => {
      reset({ cleanupFailure: true });
      const result = await post({
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      });
      assert(result.status === 404, `expected profile create failure, got ${result.status}`);
      assert(result.json.recovery === 'auth_user_delete_failed', JSON.stringify(result.json));
      assert(functionLogs.includes(result.json.operationId), 'cleanup operation id missing from logs');
      assert(!functionLogs.includes('new-password'), 'password leaked into cleanup logs');
    });

    await test('duplicate create requires reconciliation instead of a blind retry', async () => {
      const body = {
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      };
      reset({ duplicateCreate: true });
      const result = await post(body);
      assert(result.status === 422, `expected duplicate rejection, got ${result.status}`);
      assert(result.json.recovery === 'manual_reconciliation_required', JSON.stringify(result.json));
      assert(result.json.operationId && functionLogs.includes(result.json.operationId), 'duplicate create operation id missing from logs');
      assert(!requests.some((request) => request.method === 'POST' && request.path.startsWith('/rest/v1/profiles')), 'profile write occurred after duplicate Auth response');

      reset({ operationCreateFailure: true });
      const noBinding = await post(body);
      assert(noBinding.status >= 400 && noBinding.json.recovery === 'manual_reconciliation_required', JSON.stringify(noBinding));
      assert(mutationCount() === 0, 'unpersisted operation binding allowed an Auth or Profile write');
    });

    await test('create success verifies the complete secondary profile', async () => {
      reset({ createProfileSuccess: true });
      const result = await post({
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: { can_view_orders: true },
        is_active: false,
      });
      assert(result.status === 200 && result.json.ok === true, JSON.stringify(result));
      assert(state.profile.id === result.json.id, 'created profile id mismatch');
      assert(state.profile.email === NEW_EMAIL, 'created profile email mismatch');
      assert(state.profile.display_name === 'Staff', 'created profile name mismatch');
      assert(state.profile.role === 'secondary' && state.profile.parent_id === MAIN_ID, 'created identity is not secondary/owned');
      assert(state.profile.is_active === false, 'created active state was not preserved');
      assert(state.profile.permissions.can_view_orders === true, 'created permissions were not preserved');
    });

    await test('malformed create profile response is cleaned up and not success', async () => {
      reset({ createProfileMalformed: true });
      const result = await post({
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      });
      assert(result.status !== 200 && result.json.ok !== true, 'malformed profile response was hidden');
      assert(result.json.recovery === 'auth_user_deleted', JSON.stringify(result.json));
      assert(state.auth.deleted === true && state.profile === null, 'cleanup did not remove the incomplete account');
    });

    await test('preflight read failure releases claim without writing or blocking retry', async () => {
      const body = {
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      };
      reset({ createPreflightReadFailure: true });
      const first = await post(body);
      assert(first.status === 500 && first.json.ok !== true, JSON.stringify(first));
      assert(first.json.recovery === 'manual_reconciliation_required', JSON.stringify(first));
      assert(!requests.some((request) => request.method !== 'GET' && (request.path.startsWith('/auth/v1/') || request.path.startsWith('/rest/v1/profiles'))), 'preflight failure performed an account mutation');
      assert(first.json.operationId && state.operations.get(first.json.operationId)?.claim_token == null, 'preflight failure retained its claim');
      scenario = { createProfileSuccess: true };
      const retry = await post(body);
      assert(retry.status === 200 && retry.json.ok === true, `preflight retry failed: ${JSON.stringify(retry)}`);
      assert(state.profile?.email === NEW_EMAIL, 'preflight retry did not create the profile');
    });

    await test('created Auth reread failure stops before a profile write', async () => {
      const body = {
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      };
      reset({ createAuthReadFailure: true });
      const result = await post(body);
      assert(result.status === 502 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery === 'manual_reconciliation_required', JSON.stringify(result.json));
      assert(!requests.some((request) => request.method === 'POST' && request.path.startsWith('/rest/v1/profiles')), 'profile write occurred after unverified Auth create');
      assert(state.operations.get(result.json.operationId)?.result?.reconciliation_required === true, 'unverified Auth create was not marked');
      const authWrites = requests.filter((request) => request.method === 'POST' && request.path === '/auth/v1/admin/users').length;
      const retry = await post(body);
      assert(retry.status === 409 && retry.json.recovery === 'manual_reconciliation_required', JSON.stringify(retry));
      assert(requests.filter((request) => request.method === 'POST' && request.path === '/auth/v1/admin/users').length === authWrites, 'unverified Auth retry repeated create');
    });

    await test('created Auth email mismatch is not hidden', async () => {
      const body = {
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      };
      reset({ createAuthEmailMismatch: true });
      const result = await post(body);
      assert(result.status === 502 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery === 'manual_reconciliation_required', JSON.stringify(result.json));
      assert(!requests.some((request) => request.method === 'POST' && request.path.startsWith('/rest/v1/profiles')), 'profile write occurred for mismatched Auth email');

      reset({ createAuthReturnedIdMismatch: true });
      const mismatch = await post(body);
      assert(mismatch.status === 502 && mismatch.json.recovery === 'manual_reconciliation_required', JSON.stringify(mismatch));
      const stableId = mismatch.json.operationId;
      assert(state.auth.id === stableId, 'test did not commit the requested Auth id');
      assert(state.operations.get(stableId)?.result?.reconciliation_required === true, 'identity mismatch was not marked for reconciliation');
      const authWrites = requests.filter((request) =>
        request.method === 'POST' && request.path === '/auth/v1/admin/users'
      ).length;
      const retry = await post(body);
      assert(retry.status === 409 && retry.json.recovery === 'manual_reconciliation_required', JSON.stringify(retry));
      assert(requests.filter((request) =>
        request.method === 'POST' && request.path === '/auth/v1/admin/users'
      ).length === authWrites, 'identity-mismatch retry repeated Auth create');
    });

    await test('ambiguous Auth create and lost app response reuse one stable id', async () => {
      const body = {
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      };
      reset({ createAuthNetworkFailure: true, createProfileSuccess: true });
      const transport = await post(body);
      assert(transport.status === 200 && transport.json.ok === true, JSON.stringify(transport));
      assert(state.auth.createCount === 1, 'transport retry created a second logical Auth user');
      assert(state.profile?.id === state.auth.id && state.profile.email === NEW_EMAIL, 'transport recovery did not converge');

      reset({ createProfileSuccess: true });
      const lost = await post(body, 'main-token', { loseResponse: true });
      assert(lost.status === 0, `expected the app response to be lost, got ${lost.status}`);
      const afterLoss = requests.filter((request) =>
        request.method === 'POST' && request.path === '/auth/v1/admin/users'
      );
      assert(afterLoss.length === 1, 'the lost-response request did not create exactly one Auth row');
      const stableId = afterLoss[0].id;
      const retry = await post(body);
      assert(retry.status === 200 && retry.json.ok === true && retry.json.verified === true, JSON.stringify(retry));
      assert(retry.json.id === stableId && state.auth.id === stableId, 'client retry changed the Auth id');
      const authCreates = requests.filter((request) =>
        request.method === 'POST' && request.path === '/auth/v1/admin/users'
      );
      const profileCreates = requests.filter((request) =>
        request.method === 'POST' && request.path === '/rest/v1/profiles'
      );
      assert(authCreates.length === 1, `client retry repeated Auth create: ${authCreates.length}`);
      assert(profileCreates.length === 1, `client retry repeated Profile create: ${profileCreates.length}`);
      assert(state.profile?.id === stableId && state.profile.parent_id === MAIN_ID, 'client retry duplicated or changed the profile');
      assert(state.operations.get(stableId)?.status === 'completed', 'operation result was not stored as completed');
    });

    await test('successful profile representation without persistence is cleaned up', async () => {
      reset({ createProfileIgnored: true });
      state.profile = null;
      const result = await post({
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      });
      assert(result.status !== 200 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery === 'auth_user_deleted', JSON.stringify(result.json));
      assert(state.auth.deleted === true && state.profile === null, 'unpersisted profile was not cleaned up');
    });

    await test('committed profile with lost create response is verified once', async () => {
      reset({ createProfileCommittedButFailed: true });
      const result = await post({
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: {},
      });
      assert(result.status === 200 && result.json.ok === true && result.json.verified === true, JSON.stringify(result));
      assert(state.profile?.email === NEW_EMAIL && state.auth.deleted !== true, 'verified create was incorrectly cleaned up');
      assert(!requests.some((request) => request.method === 'DELETE'), 'verified create issued a cleanup DELETE');
    });

    await test('create rejects malformed permission and active fields before Auth writes', async () => {
      reset({ createProfileSuccess: true });
      const base = { action: 'create', name: 'Staff', email: NEW_EMAIL, password: 'new-password' };
      const badPermissions = await post({ ...base, permissions: [] });
      const badActive = await post({ ...base, is_active: 'yes' });
      assert(badPermissions.status === 400 && badActive.status === 400, 'malformed create fields were accepted');
      assert(!requests.some((request) => request.method === 'POST' && request.path.startsWith('/auth/v1/admin/users')), 'invalid create reached Auth');
    });

    await test('full success and idempotent retry', async () => {
      reset();
      const body = updateBody();
      const first = await post(body);
      assert(first.status === 200 && first.json.ok === true, `first response ${first.status}`);
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'email did not converge');
      assert(state.profile.display_name === 'Staff Updated', 'profile name did not update');
      const writes = mutationCount();
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `retry response ${second.status}`);
      assert(mutationCount() === writes, 'idempotent retry performed another write');
      const reused = await post({
        ...body,
        name: 'Changed payload',
        operationId: first.json.operationId,
      });
      assert(reused.status === 409 && reused.json.recovery === 'manual_reconciliation_required', JSON.stringify(reused));
      assert(state.profile.display_name === 'Staff Updated', 'reused operationId changed the account');
      assert(mutationCount() === writes, 'mismatched operation payload caused a write');

      const operation = state.operations.get(first.json.operationId);
      const verifiedResult = operation.result;
      operation.result = { verified: false };
      const invalidResult = await post(body);
      assert(invalidResult.status === 502 && invalidResult.json.recovery === 'manual_reconciliation_required', JSON.stringify(invalidResult));
      assert(mutationCount() === writes, 'unverified completed result allowed a write');
      operation.result = verifiedResult;
    });

    await test('profile failure restores old email and retry succeeds', async () => {
      reset({ profileFailure: 'http' });
      const body = updateBody();
      const first = await post(body);
      assert(first.status === 500, `expected profile failure, got ${first.status}`);
      assert(first.json.recovery?.authEmail === 'auth_email_restored', JSON.stringify(first.json));
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'old email was not restored');
      scenario = {};
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `retry failed ${second.status}`);
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'retry did not converge');
    });

    await test('restore failure is traceable and retry converges', async () => {
      reset({ profileFailure: 'http', rollbackFailure: true });
      const body = updateBody();
      const first = await post(body);
      assert(first.status === 500, `expected restore failure, got ${first.status}`);
      assert(first.json.recovery?.authEmail === 'auth_email_restore_failed', JSON.stringify(first.json));
      assert(first.json.recovery?.authEmailRestored === false, 'restore failure was hidden');
      assert(state.auth.email === NEW_EMAIL && state.profile.email === OLD_EMAIL, 'unexpected partial state');
      assert(functionLogs.includes(first.json.operationId), 'operation id missing from safe logs');
      assert(!functionLogs.includes(NEW_EMAIL) && !functionLogs.includes('old-password'), 'sensitive data in logs');
      scenario = {};
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `retry failed ${second.status}`);
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'retry did not repair mismatch');
    });

    await test('profile network failure still restores old email', async () => {
      reset({ profileNetworkFailure: true });
      const result = await post(updateBody());
      assert(result.status === 502, `expected network failure, got ${result.status}`);
      assert(result.json.recovery?.authEmail === 'auth_email_restored', JSON.stringify(result.json));
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'network failure left a mismatch');
    });

    await test('committed auth email with lost response is compensated', async () => {
      reset({ authNetworkFailure: true });
      const result = await post(updateBody());
      assert(result.status === 502, `expected auth network failure, got ${result.status}`);
      assert(result.json.recovery === 'auth_email_restored', JSON.stringify(result.json));
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'ambiguous Auth response was not compensated');
    });

    await test('successful Auth response with stale reread is manual', async () => {
      reset({ authStaleSuccess: true });
      const result = await post(updateBody());
      assert(result.status === 502 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery?.stage === 'auth_email_update_unexpected_state', JSON.stringify(result.json));
      assert(!requests.some((request) => request.method === 'PATCH' && request.path.startsWith('/rest/v1/profiles')), 'stale Auth response allowed a profile write');
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'stale Auth response changed state');
    });

    await test('duplicate auth email does not write profile', async () => {
      reset({ authEmailFailure: true });
      const result = await post(updateBody());
      assert(result.status === 422, `expected duplicate rejection, got ${result.status}`);
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'duplicate changed state');
      assert(!requests.some((request) => request.method === 'PATCH' && request.path.startsWith('/rest/v1/profiles')), 'profile PATCH occurred after Auth rejection');
    });

    await test('duplicate profile email restores old email', async () => {
      reset({ profileDuplicateFailure: true });
      const result = await post(updateBody());
      assert(result.status === 409, `expected duplicate profile rejection, got ${result.status}`);
      assert(result.json.recovery?.authEmail === 'auth_email_restored', JSON.stringify(result.json));
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'duplicate profile left a mismatch');
    });

    await test('invalid email is rejected before mutations', async () => {
      reset();
      const result = await post(updateBody({ email: 'not-an-email' }));
      assert(result.status === 400, `expected invalid email rejection, got ${result.status}`);
      assert(mutationCount() === 0, 'invalid email caused a mutation');
    });

    await test('delete failure is visible and a later retry can succeed', async () => {
      reset({ deleteFailure: true });
      const body = { action: 'delete', id: TARGET_ID };
      const first = await post(body);
      assert(first.status === 500, `expected delete failure, got ${first.status}`);
      assert(first.json.recovery === 'manual_reconciliation_required', JSON.stringify(first.json));
      assert(state.auth.deleted !== true && state.profile !== null, 'failed delete changed state');
      scenario = {};
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `delete retry failed: ${JSON.stringify(second)}`);
      assert(state.auth.deleted === true && state.profile === null, 'delete did not cascade the profile');
      const repeated = await post(body);
      assert(repeated.status === 200 && repeated.json.ok === true && repeated.json.verified === true, `completed delete retry failed: ${JSON.stringify(repeated)}`);
      assert(state.auth.deleted === true && state.profile === null, 'completed delete retry changed account state');
    });

    await test('lost delete response is verified once without a second DELETE', async () => {
      reset({ deleteNetworkFailure: true });
      const body = { action: 'delete', id: TARGET_ID };
      const first = await post(body);
      assert(first.status === 200 && first.json.ok === true && first.json.verified === true, JSON.stringify(first));
      assert(state.auth.deleted === true && state.profile === null, 'test did not commit the delete');
      assert(state.operations.get(first.json.operationId)?.resource_id === TARGET_ID, 'delete binding used the operation id instead of the target resource id');
      const writes = mutationCount();
      const repeated = await post(body);
      assert(repeated.status === 200 && repeated.json.ok === true && repeated.json.verified === true, `completed lost-response delete retry failed: ${JSON.stringify(repeated)}`);
      assert(repeated.json.recovery === undefined, 'completed delete retry became manual');
      assert(mutationCount() === writes, 'repeated missing-account request issued another DELETE');
      const crossTarget = await post({
        action: 'delete', id: OTHER_ID, operationId: first.json.operationId,
      });
      assert(crossTarget.status === 404 && crossTarget.json.recovery === 'manual_reconciliation_required', JSON.stringify(crossTarget));
      assert(!requests.some((request) => request.method === 'DELETE' && request.path.includes(OTHER_ID)), 'reused operationId deleted a different account');
      assert(mutationCount() === writes, 'cross-target retry caused a write');
    });

    await test('successful delete response without an actual delete is not success', async () => {
      reset({ deleteIgnored: true });
      const body = { action: 'delete', id: TARGET_ID };
      const result = await post(body);
      assert(result.status === 502 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery === 'manual_reconciliation_required', JSON.stringify(result.json));
      assert(result.json.status === 'account_still_present', JSON.stringify(result.json));
      assert(state.auth.deleted !== true && state.profile !== null, 'stub unexpectedly deleted the account');
      assert(state.operations.get(result.json.operationId)?.result?.reconciliation_required === true, 'ambiguous delete was not marked');
      const deletes = requests.filter((request) => request.method === 'DELETE').length;
      const retry = await post(body);
      assert(retry.status === 409 && retry.json.recovery === 'manual_reconciliation_required', JSON.stringify(retry));
      assert(requests.filter((request) => request.method === 'DELETE').length === deletes, 'ambiguous delete retry repeated DELETE');
    });

    await test('delete verification read failure is manual even after a committed delete', async () => {
      reset({ deleteVerifyFailure: true });
      const body = { action: 'delete', id: TARGET_ID };
      const result = await post(body);
      assert(result.status === 502 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery === 'manual_reconciliation_required', JSON.stringify(result.json));
      assert(result.json.status === 'unverified', JSON.stringify(result.json));
      assert(state.auth.deleted === true && state.profile === null, 'test did not commit the delete');
      assert(state.operations.get(result.json.operationId)?.result?.reconciliation_required === true, 'unverified delete was not marked');
      const writes = mutationCount();
      const pendingRetry = await post(body);
      assert(pendingRetry.status === 404 && pendingRetry.json.recovery === 'manual_reconciliation_required', JSON.stringify(pendingRetry));
      assert(mutationCount() === writes, 'pending delete retry issued another write');
    });

    await test('delete transport failure without a committed delete requires reconciliation', async () => {
      reset({ deleteNetworkFailureNoCommit: true });
      const body = { action: 'delete', id: TARGET_ID };
      const first = await post(body);
      assert(first.status === 502 && first.json.ok !== true, JSON.stringify(first));
      assert(first.json.recovery === 'manual_reconciliation_required', JSON.stringify(first));
      assert(state.auth.deleted !== true && state.profile !== null, 'transport failure unexpectedly deleted the account');
      const operation = state.operations.get(first.json.operationId);
      assert(operation?.result?.reconciliation_required === true, 'ambiguous transport delete was not marked');
      assert(operation.claim_token == null, 'reconciliation marker retained a claim');
      const deletes = requests.filter((request) => request.method === 'DELETE').length;
      const retry = await post(body);
      assert(retry.status === 409 && retry.json.recovery === 'manual_reconciliation_required', JSON.stringify(retry));
      assert(requests.filter((request) => request.method === 'DELETE').length === deletes, 'ambiguous transport retry repeated DELETE');
    });

    await test('delete refuses an Auth/profile email mismatch before DELETE', async () => {
      reset();
      state.auth.email = 'unexpected@example.test';
      const writes = mutationCount();
      const result = await post({ action: 'delete', id: TARGET_ID });
      assert(result.status === 502 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery === 'manual_reconciliation_required', JSON.stringify(result.json));
      assert(mutationCount() === writes, 'mismatched identity caused a DELETE');
    });

    await test('secondary caller cannot manage accounts', async () => {
      reset();
      const result = await post(updateBody(), 'secondary-token');
      assert(result.status === 403, `expected 403, got ${result.status}`);
      assert(mutationCount() === 0, 'secondary caller caused a mutation');
    });

    await test('cross-account target is denied', async () => {
      reset();
      const result = await post(updateBody({ id: OTHER_ID }));
      assert(result.status === 404, `expected 404, got ${result.status}`);
      assert(mutationCount() === 0, 'cross-account target caused a mutation');
    });

    await test('invalid session is denied', async () => {
      reset();
      const result = await post(updateBody(), 'invalid-token');
      assert(result.status === 401, `expected 401, got ${result.status}`);
      assert(mutationCount() === 0, 'invalid session caused a mutation');
    });

    await test('role and parent identity cannot be injected', async () => {
      reset();
      const result = await post(updateBody({ role: 'main', parent_id: OTHER_ID }));
      assert(result.status === 200 && result.json.ok === true, `identity update failed ${result.status}`);
      assert(state.profile.role === 'secondary' && state.profile.parent_id === MAIN_ID, 'identity fields were changed');
    });

    await test('empty profile representation is not success', async () => {
      reset({ profileEmpty: true });
      const result = await post(updateBody());
      assert(result.status === 502, `empty representation should map to 502, got ${result.status}`);
      assert(result.json.recovery?.authEmail === 'auth_email_restored', JSON.stringify(result.json));
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'empty PATCH was not compensated');
    });

    await test('committed profile with lost response is retryable', async () => {
      reset({ profileCommittedButFailed: true });
      const body = updateBody();
      const first = await post(body);
      assert(first.status === 500, `expected lost response, got ${first.status}`);
      assert(first.json.recovery?.authEmail === 'retry_same_request', JSON.stringify(first.json));
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'committed state was rolled back');
      scenario = {};
      const writes = mutationCount();
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `retry failed ${second.status}`);
      assert(mutationCount() === writes, 'retry repeated committed writes');
    });

    await test('committed profile and repaired Auth remain retryable after ambiguous responses', async () => {
      reset({ profileCommitAuthRollback: true });
      const body = updateBody();
      const first = await post(body);
      assert(first.status !== 200 && first.json.ok !== true, JSON.stringify(first));
      assert(first.json.recovery?.retry === 'retry_same_request', JSON.stringify(first.json));
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'repair did not converge');
      scenario = {};
      const writes = mutationCount();
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `retry failed: ${JSON.stringify(second)}`);
      assert(mutationCount() === writes, 'retry repeated writes after verified convergence');
    });

    await test('password failure keeps consistent email state and retries', async () => {
      reset({ passwordFailure: true });
      const body = updateBody({ password: 'new-password' });
      const first = await post(body);
      assert(first.status === 500, `expected password failure, got ${first.status}`);
      assert(first.json.recovery?.stage === 'auth_password_update', JSON.stringify(first.json));
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'password failure rolled back email/profile');
      assert(state.auth.password === 'old-password', 'password failure changed password');
      scenario = {};
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `password retry failed ${second.status}`);
      assert(state.auth.password === 'new-password', 'password retry did not update password');
    });

    await test('password is untouched when profile update fails', async () => {
      reset({ profileFailure: 'http' });
      const body = updateBody({ password: 'new-password' });
      const first = await post(body);
      assert(first.status === 500, `expected profile failure, got ${first.status}`);
      assert(state.auth.password === 'old-password', 'password changed before profile succeeded');
      assert(!requests.some((request) => request.bodyKeys.includes('password') && request.email === NEW_EMAIL), 'password was sent with email update');
      scenario = {};
      const second = await post(body);
      assert(second.status === 200 && state.auth.password === 'new-password', 'password retry did not complete');
    });

    await test('auth re-read failure is manual and identical retry converges', async () => {
      reset({ authRereadFailureAfterUpdate: true });
      const body = updateBody();
      const first = await post(body);
      assert(first.status !== 200 && first.json.ok !== true, 'unverified Auth update was reported as success');
      assert(first.json.recovery?.stage === 'auth_email_reread_failed', JSON.stringify(first.json));
      assert(first.json.operationId && functionLogs.includes(first.json.operationId), 'operation id missing from recovery log');
      assert(state.auth.email === NEW_EMAIL && state.profile.email === OLD_EMAIL, 'test did not create the intended partial state');
      const operation = state.operations.get(first.json.operationId);
      assert(operation?.result?.reconciliation_required === true, 'update failure did not persist its reconciliation marker');
      assert(operation?.claim_token == null, 'update failure retained a stale claim');
      scenario = {};
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `retry after re-read failure failed: ${JSON.stringify(second)}`);
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'retry did not synchronize emails');
      assert(state.operations.get(first.json.operationId)?.result?.verified === true, 'verified retry did not clear the reconciliation marker');
    });

    await test('profile re-read failure after commit is manual and retry is idempotent', async () => {
      reset({ profileCommittedButFailed: true, profileRereadFailureAfterUpdate: true });
      const body = updateBody();
      const first = await post(body);
      assert(first.status !== 200 && first.json.ok !== true, 'unverified profile update was reported as success');
      assert(first.json.recovery?.stage === 'profile_update_reread_failed', JSON.stringify(first.json));
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'test did not commit both sides');
      assert(state.operations.get(first.json.operationId)?.result?.reconciliation_required === true, 'profile re-read failure did not persist its marker');
      scenario = {};
      const writes = mutationCount();
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, `retry after profile re-read failure failed: ${JSON.stringify(second)}`);
      assert(mutationCount() === writes, 'idempotent retry repeated committed writes');
      assert(state.operations.get(first.json.operationId)?.result?.verified === true, 'verified retry did not clear the profile marker');
    });

    await test('restore verification failure requires manual reconciliation', async () => {
      reset({ profileFailure: 'http', restoreReadFailure: true });
      const first = await post(updateBody());
      assert(first.status !== 200 && first.json.ok !== true, 'unverified compensation was reported as success');
      assert(first.json.recovery?.authEmail === 'auth_email_restore_failed', JSON.stringify(first.json));
      assert(first.json.recovery?.authEmailRestored === false, 'restore verification failure was hidden');
      assert(first.json.operationId && functionLogs.includes(first.json.operationId), 'restore operation id missing from logs');
      scenario = {};
      const second = await post(updateBody());
      assert(second.status === 200 && second.json.ok === true, `retry after restore verification failure failed: ${JSON.stringify(second)}`);
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'retry did not converge after manual recovery state');
    });

    await test('lost compensation response is verified before reporting restored', async () => {
      reset({ profileFailure: 'http', rollbackNetworkFailure: true });
      const first = await post(updateBody());
      assert(first.status === 500, `expected profile failure, got ${first.status}`);
      assert(first.json.recovery?.authEmail === 'auth_email_restored', JSON.stringify(first.json));
      assert(state.auth.email === OLD_EMAIL && state.profile.email === OLD_EMAIL, 'compensation did not restore both sides');
      scenario = {};
      const second = await post(updateBody());
      assert(second.status === 200 && second.json.ok === true, 'retry after lost compensation response failed');
    });

    await test('ambiguous auth response is not hidden when both sides already match', async () => {
      reset({ authNetworkFailure: true });
      state.profile = {
        ...secondaryProfile(),
        email: NEW_EMAIL,
        display_name: 'Staff Updated',
        permissions: { can_view_orders: true },
      };
      const body = updateBody();
      const first = await post(body);
      assert(first.status !== 200 && first.json.ok !== true, 'ambiguous Auth response was hidden by success');
      assert(first.json.recovery?.authEmail === 'retry_same_request', JSON.stringify(first.json));
      scenario = {};
      const writes = mutationCount();
      const second = await post(body);
      assert(second.status === 200 && second.json.ok === true, 'retry after ambiguous Auth response failed');
      assert(mutationCount() === writes, 'retry repeated writes after verified convergence');
    });

    await test('unexpected final email mismatch is never a success', async () => {
      reset({ profileWrongEmail: true });
      const first = await post(updateBody());
      assert(first.status !== 200 && first.json.ok !== true, 'mismatched Auth/profile state was reported as success');
      assert(first.json.recovery?.stage === 'profile_update_unexpected_state', JSON.stringify(first.json));
      assert(first.json.operationId && functionLogs.includes(first.json.operationId), 'mismatch operation id missing from logs');
      scenario = {};
      const second = await post(updateBody());
      assert(second.status === 200 && second.json.ok === true, 'retry could not repair the tested mismatch');
      assert(state.auth.email === NEW_EMAIL && state.profile.email === NEW_EMAIL, 'retry left emails different');
    });

    await test('patch response with wrong profile fields is not success', async () => {
      reset({ profileWrongName: true });
      const first = await post(updateBody());
      assert(first.status !== 200 && first.json.ok !== true, 'wrong profile fields were reported as success');
      assert(first.json.recovery?.stage === 'profile_update_unexpected_state', JSON.stringify(first.json));
      scenario = {};
      const second = await post(updateBody());
      assert(second.status === 200 && second.json.ok === true, `retry after wrong profile fields failed: ${JSON.stringify(second)}`);
      assert(state.profile.display_name === 'Staff Updated', 'retry did not restore requested profile fields');
    });

    await test('final profile verification failure is not hidden by matching emails', async () => {
      reset({ profileFinalNameMismatch: true });
      const first = await post(updateBody());
      assert(first.status !== 200 && first.json.ok !== true, 'final profile mismatch was reported as success');
      assert(first.json.recovery?.stage === 'final_profile_verification_failed', JSON.stringify(first.json));
      scenario = {};
      const second = await post(updateBody());
      assert(second.status === 200 && second.json.ok === true, `retry after final verification failure failed: ${JSON.stringify(second)}`);
    });

    await test('mismatched initial profile id is rejected before Auth writes', async () => {
      reset({ profileInitialWrongId: true });
      const result = await post(updateBody());
      assert(result.status === 404 && result.json.ok !== true, JSON.stringify(result));
      assert(!requests.some((request) =>
        request.path.startsWith('/auth/v1/admin/users/') && request.method !== 'GET'
      ), 'mismatched profile id allowed an Auth write');
      assert(!requests.some((request) => request.method === 'PATCH' && request.path.startsWith('/rest/v1/profiles')), 'mismatched profile id allowed a Profile write');
    });

    await test('profile ownership change during update fails closed', async () => {
      reset({ profileOwnerChanged: true });
      const result = await post(updateBody());
      assert(result.status !== 200 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery?.stage === 'profile_update_reread_failed', JSON.stringify(result.json));
      assert(state.profile.parent_id === OTHER_ID, 'test did not change profile ownership');
    });

    await test('unexpected Auth state during repair prevents another write', async () => {
      reset({ profileCommittedButFailed: true, authRepairUnexpected: true });
      const result = await post(updateBody());
      assert(result.status !== 200 && result.json.ok !== true, JSON.stringify(result));
      assert(result.json.recovery?.stage === 'profile_update_auth_repair_failed', JSON.stringify(result.json));
      const authWrites = requests.filter((request) =>
        request.method === 'PUT' && request.path.startsWith('/auth/v1/admin/users/') && request.email === NEW_EMAIL
      );
      assert(authWrites.length === 1, `repair overwrote unexpected Auth state: ${JSON.stringify(authWrites)}`);
    });

    await test('unrelated pre-existing mismatch fails closed without writes', async () => {
      reset();
      state.auth.email = 'unrelated@example.test';
      const before = mutationCount();
      const result = await post(updateBody());
      assert(result.status === 409 && result.json.recovery === 'manual_reconciliation_required', JSON.stringify(result));
      assert(result.json.ok !== true, 'pre-existing mismatch was reported as success');
      assert(mutationCount() === before, 'pre-existing mismatch caused a write');
    });

    await test('concurrent same operation id has one claimant and no duplicate writes', async () => {
      reset({ concurrentAuthDelay: true });
      const body = updateBody();
      const results = await Promise.all([post(body), post(body)]);
      const authWrites = requests.filter((request) =>
        request.method === 'PUT' && request.path.startsWith('/auth/v1/admin/users/') && request.email === NEW_EMAIL
      );
      const profileWrites = requests.filter((request) =>
        request.method === 'PATCH' && request.path.startsWith('/rest/v1/profiles')
      );
      assert(results.filter((result) => result.status === 200 && result.json.ok === true).length === 1, JSON.stringify(results));
      assert(results.filter((result) => result.status === 409 && result.json.recovery === 'manual_reconciliation_required').length === 1, JSON.stringify(results));
      assert(authWrites.length === 1, `concurrent Auth writes: ${authWrites.length}`);
      assert(profileWrites.length === 1, `concurrent profile writes: ${profileWrites.length}`);
      assert(state.operations.size === 1, 'concurrent requests created duplicate operation rows');
    });

    await test('concurrent create has one Auth and one Profile write', async () => {
      reset({ createProfileSuccess: true, concurrentCreateDelay: true });
      const body = {
        action: 'create', name: 'Staff', email: NEW_EMAIL,
        password: 'new-password', permissions: { can_view_orders: true },
      };
      const results = await Promise.all([post(body), post(body)]);
      const authWrites = requests.filter((request) =>
        request.method === 'POST' && request.path === '/auth/v1/admin/users'
      );
      const profileWrites = requests.filter((request) =>
        request.method === 'POST' && request.path === '/rest/v1/profiles'
      );
      assert(results.filter((result) => result.status === 200 && result.json.ok === true).length === 1, JSON.stringify(results));
      assert(results.filter((result) => result.status === 409 && result.json.recovery === 'manual_reconciliation_required').length === 1, JSON.stringify(results));
      assert(authWrites.length === 1, `concurrent Auth creates: ${authWrites.length}`);
      assert(profileWrites.length === 1, `concurrent Profile creates: ${profileWrites.length}`);
      assert(state.operations.size === 1, 'concurrent creates duplicated the operation binding');
    });

    await test('concurrent delete issues one DELETE and one verified retry result', async () => {
      reset({ concurrentDeleteDelay: true });
      const body = { action: 'delete', id: TARGET_ID };
      const results = await Promise.all([post(body), post(body)]);
      const deletes = requests.filter((request) =>
        request.method === 'DELETE' && request.path.startsWith('/auth/v1/admin/users/')
      );
      assert(results.filter((result) => result.status === 200 && result.json.ok === true).length === 1, JSON.stringify(results));
      assert(results.filter((result) => result.status === 409 && result.json.recovery === 'manual_reconciliation_required').length === 1, JSON.stringify(results));
      assert(deletes.length === 1, `concurrent deletes: ${deletes.length}`);
      assert(state.auth.deleted === true && state.profile === null, 'concurrent delete did not converge');
      assert(state.operations.size === 1, 'concurrent deletes duplicated the operation binding');
    });
  } catch (error) {
    failures.push(String(error));
    console.log(`FAIL harness: ${error.stack || error}`);
  } finally {
    child.kill('SIGTERM');
    appProxy.close();
    stub.close();
    await new Promise((resolve) => setTimeout(resolve, 200));
    if (!functionLogs.includes('old-password') && !functionLogs.includes('new-password')) {
      console.log('PASS logs contain no test passwords');
    } else {
      failures.push('password log leakage');
      console.log('FAIL logs contain no test passwords');
    }
    console.log(failures.length === 0 ? 'All account-manager update tests passed.' : `${failures.length} test(s) failed.`);
    process.exitCode = failures.length === 0 ? 0 : 1;
  }
});
