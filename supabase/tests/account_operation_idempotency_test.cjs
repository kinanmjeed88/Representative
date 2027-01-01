const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { PGlite } = require('@electric-sql/pglite');

const OPERATION = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const CALLER = '11111111-1111-4111-8111-111111111111';
const RESOURCE = '22222222-2222-4222-8222-222222222222';
const HASH = 'a'.repeat(64);
let db;

function pass(name) { console.log('PASS', name); }
async function asRole(role, action) {
  await db.exec(`set role ${role}`);
  try { return await action(); } finally { await db.exec('reset role'); }
}
async function expectFailure(action, pattern) {
  let error;
  try { await action(); } catch (caught) { error = caught; }
  assert(error, 'expected database failure');
  assert.match(String(error.message), pattern);
}

async function main() {
  db = new PGlite();
  await db.waitReady;
  await db.exec(`
    create role authenticated nologin;
    create role anon nologin;
    create role service_role nologin bypassrls;
  `);
  const migration = path.resolve(__dirname, '../migrations/20261230240000_account_operation_idempotency.sql');
  await db.exec(fs.readFileSync(migration, 'utf8'));

  await asRole('service_role', () => db.query(
    `insert into public.account_operations
      (operation_id,caller_id,action,request_hash,resource_id)
     values ($1,$2,'create',$3,$4)`,
    [OPERATION, CALLER, HASH, RESOURCE],
  ));
  pass('service_role can persist a pending operation binding');

  const pending = (await db.query('select * from public.account_operations where operation_id=$1', [OPERATION])).rows[0];
  assert.equal(pending.status, 'pending');
  assert.equal(pending.resource_id, RESOURCE);
  await expectFailure(
    () => db.query('update public.account_operations set completed_at=clock_timestamp() where operation_id=$1', [OPERATION]),
    /account_operations_completion_state|violates|check/i,
  );
  pass('pending operation cannot claim a completion timestamp');

  await db.query(
    `update public.account_operations
        set status='completed', completed_at=clock_timestamp(), result='{"verified":true}'::jsonb
      where operation_id=$1`,
    [OPERATION],
  );
  pass('service_role can store a verified completed result');

  await expectFailure(
    () => db.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id)
       values ($1,$2,'create',$3,$4)`,
      [OPERATION, CALLER, HASH, RESOURCE],
    ),
    /duplicate|unique/i,
  );
  pass('operation id primary key prevents duplicate bindings');

  await expectFailure(
    () => db.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id)
       values ($1,$2,'create','not-a-hash'::text,$3)`,
      ['bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', CALLER, RESOURCE],
    ),
    /request_hash|check/i,
  );
  pass('request hash format is enforced');

  await db.exec('grant select, insert, update, delete on public.account_operations to authenticated');
  const visible = await asRole('authenticated', () => db.query('select * from public.account_operations'));
  assert.equal(visible.rows.length, 0);
  await expectFailure(
    () => asRole('authenticated', () => db.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id)
       values ($1,$2,'create',$3,$4)`,
      ['cccccccc-cccc-4ccc-8ccc-cccccccccccc', CALLER, HASH, RESOURCE],
    )),
    /row-level security/i,
  );
  pass('authenticated API role cannot read or forge operation bindings');

  await db.exec('revoke all on public.account_operations from authenticated');
  console.log('ALL ACCOUNT OPERATION IDEMPOTENCY TESTS PASSED');
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
}).finally(async () => {
  if (db) await db.close();
});
