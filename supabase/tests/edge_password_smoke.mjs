// Local smoke test for the two Edge Functions' password rule.
//
// It starts a stub Supabase REST/Auth server on 127.0.0.1, runs each function
// with Deno against the stub, and checks that 5 characters are rejected while
// 6 and 8 characters are accepted. The key below is a dummy value that is only
// used against the local stub. No request leaves this machine.
//
// Usage: DENO_BIN=deno node supabase/tests/edge_password_smoke.mjs
import http from 'node:http';
import { spawn } from 'node:child_process';

const DENO = process.env.DENO_BIN || 'deno';
const STUB_PORT = 4010;
const FUNCTION_PORT = 8000;
const MAIN_ID = '11111111-1111-1111-1111-111111111111';
const DUMMY_KEY = 'local-smoke-dummy-key';
const TOO_SHORT = 'Password must contain at least 6 characters';

const stub = http.createServer((req, res) => {
  req.resume();
  req.on('end', () => {
    const send = (code, obj) => {
      res.writeHead(code, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(obj));
    };
    const url = req.url || '';
    if (url.startsWith('/auth/v1/user')) return send(200, { id: MAIN_ID, email: 'owner@example.test', user_metadata: {} });
    if (url.startsWith('/rest/v1/profiles')) {
      return send(200, [{ id: MAIN_ID, role: 'main', parent_id: null, is_active: true, deleted_at: null, email: 'owner@example.test', display_name: 'Owner', permissions: {} }]);
    }
    if (url.startsWith('/auth/v1/admin/users') && req.method === 'POST') {
      return send(200, { id: '22222222-2222-2222-2222-222222222222', email: 'staff@example.test' });
    }
    if (url.startsWith('/auth/v1/admin/users')) return send(200, { id: MAIN_ID, email: 'owner@example.test' });
    return send(200, []);
  });
});

function runFunction(file) {
  const child = spawn(DENO, ['run', '--allow-net', '--allow-env', file], {
    env: { ...process.env, SUPABASE_URL: `http://127.0.0.1:${STUB_PORT}`, SUPABASE_SERVICE_ROLE_KEY: DUMMY_KEY },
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

async function runSuite(file, buildBody, label) {
  const child = runFunction(file);
  try {
    await waitForFunction();
    for (const c of cases) {
      const result = await post(buildBody(c.password));
      const rejected = result.status === 400 && result.json.error === TOO_SHORT;
      const accepted = result.status === 200 && result.json.ok === true;
      const ok = c.expectRejected ? rejected : accepted;
      check(`${label}: ${c.label} ${c.expectRejected ? 'rejected' : 'accepted'}`, ok, `HTTP ${result.status}`);
    }
  } finally {
    child.kill('SIGTERM');
    await new Promise((r) => setTimeout(r, 300));
  }
}

stub.listen(STUB_PORT, '127.0.0.1', async () => {
  try {
    await runSuite(
      'supabase/functions/account-manager/index.ts',
      (password) => ({ action: 'create', name: 'Staff', email: 'staff@example.test', password, permissions: {} }),
      'account-manager',
    );
    await runSuite(
      'supabase/functions/main-account-settings/index.ts',
      (password) => ({ name: 'Owner', email: 'owner@example.test', password }),
      'main-account-settings',
    );
  } catch (error) {
    failures.push(String(error));
    console.log(`FAIL ${String(error)}`);
  } finally {
    stub.close();
    console.log(failures.length === 0 ? 'All Edge password smoke checks passed.' : `${failures.length} check(s) failed.`);
    process.exitCode = failures.length === 0 ? 0 : 1;
  }
});
