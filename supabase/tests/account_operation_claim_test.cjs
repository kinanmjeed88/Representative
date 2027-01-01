const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { Client } = require('pg');

const CALLER = '11111111-1111-4111-8111-111111111111';
const OTHER_CALLER = '66666666-6666-4666-8666-666666666666';
const RESOURCE = '22222222-2222-4222-8222-222222222222';
const HASH_A = 'a'.repeat(64);
const HASH_B = 'b'.repeat(64);
const databaseUrl = process.env.TEST_DATABASE_URL;
let passed = 0;

function pass(name) {
  passed += 1;
  console.log('PASS', name);
}

async function expectFailure(action, pattern) {
  let error;
  try { await action(); } catch (caught) { error = caught; }
  assert(error, 'expected database failure');
  assert.match(String(error.message), pattern);
}

async function main() {
  if (!databaseUrl) throw new Error('TEST_DATABASE_URL is required for real Postgres claim tests');
  const admin = new Client({ connectionString: databaseUrl });
  const first = new Client({ connectionString: databaseUrl });
  const second = new Client({ connectionString: databaseUrl });
  const clients = [admin, first, second];
  await Promise.all(clients.map((client) => client.connect()));

  try {
    await admin.query(`
      create role authenticated nologin;
      create role anon nologin;
      create role service_role nologin bypassrls;
    `);
    const migration = path.resolve(__dirname, '../migrations/20261230240000_account_operation_idempotency.sql');
    await admin.query(fs.readFileSync(migration, 'utf8'));
    await first.query('set role service_role');
    await second.query('set role service_role');

    const operation = randomUUID();
    const resource = randomUUID();
    await first.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id)
       values ($1,$2,'update',$3,$4)`,
      [operation, CALLER, HASH_A, resource],
    );
    pass('clean migration creates an unclaimed pending binding');

    const claimTokenA = randomUUID();
    const claimTokenB = randomUUID();
    await expectFailure(
      () => first.query(
        'update public.account_operations set claim_token=$2 where operation_id=$1',
        [operation, claimTokenA],
      ),
      /account_operations_claim_state|check/i,
    );
    pass('claim token and timestamp must be stored together');

    const claim = (client, token) => client.query(
      `update public.account_operations
          set claim_token=$2, claimed_at=clock_timestamp()
        where operation_id=$1 and caller_id=$3 and status='pending' and claim_token is null
        returning *`,
      [operation, token, CALLER],
    );
    const claims = await Promise.all([claim(first, claimTokenA), claim(second, claimTokenB)]);
    assert.equal(claims.filter((result) => result.rows.length === 1).length, 1, JSON.stringify(claims));
    assert.equal(claims.filter((result) => result.rows.length === 0).length, 1, JSON.stringify(claims));
    const winner = claims.find((result) => result.rows.length === 1).rows[0].claim_token;
    const loser = winner === claimTokenA ? claimTokenB : claimTokenA;
    pass('concurrent compare-and-swap has exactly one claimant');

    await expectFailure(
      () => first.query(
        `insert into public.account_operations
          (operation_id,caller_id,action,request_hash,resource_id)
         values ($1,$2,'update',$3,$4)`,
        [operation, OTHER_CALLER, HASH_B, resource],
      ),
      /duplicate|unique/i,
    );
    await expectFailure(
      () => first.query(
        `insert into public.account_operations
          (operation_id,caller_id,action,request_hash,resource_id)
         values ($1,$2,'update',$3,$4)`,
        [operation, CALLER, HASH_B, resource],
      ),
      /duplicate|unique/i,
    );
    const original = await first.query('select caller_id,request_hash from public.account_operations where operation_id=$1', [operation]);
    assert.equal(original.rows[0].caller_id, CALLER);
    assert.equal(original.rows[0].request_hash, HASH_A);
    pass('same operation id cannot be reused by another caller or request');

    const fenced = await first.query(
      `update public.account_operations
          set status='completed', completed_at=clock_timestamp(), result='{"verified":true}'::jsonb
        where operation_id=$1 and claim_token=$2 returning *`,
      [operation, loser],
    );
    assert.equal(fenced.rows.length, 0);
    const completed = await first.query(
      `update public.account_operations
          set status='completed', completed_at=clock_timestamp(), result='{"verified":true}'::jsonb
        where operation_id=$1 and claim_token=$2 returning *`,
      [operation, winner],
    );
    assert.equal(completed.rows.length, 1);
    pass('completion is fenced to the claim owner');

    const releaseOperation = randomUUID();
    await first.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id)
       values ($1,$2,'delete',$3,$4)`,
      [releaseOperation, CALLER, HASH_A, randomUUID()],
    );
    await first.query(
      `update public.account_operations set claim_token=$2,claimed_at=clock_timestamp()
        where operation_id=$1 and claim_token is null`,
      [releaseOperation, claimTokenA],
    );
    const released = await first.query(
      `update public.account_operations set claim_token=null,claimed_at=null
        where operation_id=$1 and claim_token=$2 returning *`,
      [releaseOperation, claimTokenA],
    );
    assert.equal(released.rows.length, 1);
    assert.equal(released.rows[0].claim_token, null);
    const nextClaim = await second.query(
      `update public.account_operations set claim_token=$2,claimed_at=clock_timestamp()
        where operation_id=$1 and claim_token is null returning *`,
      [releaseOperation, claimTokenB],
    );
    assert.equal(nextClaim.rows.length, 1);
    pass('release permits a later retry without changing binding');

    const concurrentOperation = randomUUID();
    const insert = (client, caller, hash) => client.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id)
       values ($1,$2,'create',$3,$4)`,
      [concurrentOperation, caller, hash, randomUUID()],
    );
    const inserts = await Promise.allSettled([
      insert(first, CALLER, HASH_A),
      insert(second, OTHER_CALLER, HASH_B),
    ]);
    assert.equal(inserts.filter((result) => result.status === 'fulfilled').length, 1, JSON.stringify(inserts));
    assert.equal(inserts.filter((result) => result.status === 'rejected').length, 1, JSON.stringify(inserts));
    const concurrentRows = await first.query('select * from public.account_operations where operation_id=$1', [concurrentOperation]);
    assert.equal(concurrentRows.rows.length, 1);
    pass('concurrent insert cannot duplicate an operation id');

    await admin.query('grant select, insert, update, delete on public.account_operations to authenticated');
    await first.query('set role authenticated');
    const visible = await first.query('select * from public.account_operations');
    assert.equal(visible.rows.length, 0);
    await expectFailure(
      () => first.query(
        `insert into public.account_operations
          (operation_id,caller_id,action,request_hash,resource_id)
         values ($1,$2,'create',$3,$4)`,
        [randomUUID(), CALLER, HASH_A, randomUUID()],
      ),
      /row-level security/i,
    );
    const updated = await first.query('update public.account_operations set result=$1::jsonb', [{ verified: false }]);
    assert.equal(updated.rowCount, 0);
    const deleted = await first.query('delete from public.account_operations');
    assert.equal(deleted.rowCount, 0);
    await first.query('reset role');
    await admin.query('revoke all on public.account_operations from authenticated');
    pass('authenticated API role cannot read, forge, update, or delete bindings');

    await first.query('set role service_role');
    await expectFailure(
      () => first.query('delete from public.account_operations where operation_id=$1', [operation]),
      /permission denied/i,
    );
    await first.query('reset role');
    pass('service_role API grant cannot delete operation history');

    const rollbackOperation = randomUUID();
    await first.query('begin');
    await first.query('set role service_role');
    await first.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id)
       values ($1,$2,'create',$3,$4)`,
      [rollbackOperation, CALLER, HASH_A, randomUUID()],
    );
    await first.query(
      'update public.account_operations set claim_token=$2,claimed_at=clock_timestamp() where operation_id=$1',
      [rollbackOperation, claimTokenA],
    );
    await expectFailure(
      () => first.query('update public.account_operations set completed_at=clock_timestamp() where operation_id=$1', [rollbackOperation]),
      /account_operations_completion_state|check/i,
    );
    await first.query('rollback');
    await first.query('reset role');
    const rolledBack = await first.query('select 1 from public.account_operations where operation_id=$1', [rollbackOperation]);
    assert.equal(rolledBack.rows.length, 0);
    pass('failed claim/completion transaction rolls back atomically');

    await first.query('set role service_role');
    const completedGuardOperation = randomUUID();
    const completedGuardClaim = randomUUID();
    await first.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id,claim_token,claimed_at)
       values ($1,$2,'update',$3,$4,$5,clock_timestamp())`,
      [completedGuardOperation, CALLER, HASH_A, randomUUID(), completedGuardClaim],
    );
    await first.query(
      `update public.account_operations
          set status='completed',completed_at=clock_timestamp(),result='{"verified":true}'::jsonb,
              claim_token=null,claimed_at=null
        where operation_id=$1 and status='pending' and claim_token=$2`,
      [completedGuardOperation, completedGuardClaim],
    );
    const completedOverwrite = await first.query(
      `update public.account_operations
          set result='{"verified":false,"reconciliation_required":true}'::jsonb
        where operation_id=$1 and status='pending' and claim_token=$2`,
      [completedGuardOperation, completedGuardClaim],
    );
    assert.equal(completedOverwrite.rowCount, 0);
    const completedAfterOverwrite = await first.query(
      'select status,result from public.account_operations where operation_id=$1',
      [completedGuardOperation],
    );
    assert.equal(completedAfterOverwrite.rows[0].status, 'completed');
    assert.equal(completedAfterOverwrite.rows[0].result.verified, true);
    pass('completed bindings cannot be overwritten by a stale reconciliation write');

    const reconciliationOperation = randomUUID();
    const reconciliationClaim = randomUUID();
    await first.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id,claim_token,claimed_at)
       values ($1,$2,'update',$3,$4,$5,clock_timestamp())`,
      [reconciliationOperation, CALLER, HASH_A, randomUUID(), reconciliationClaim],
    );
    const wrongClaim = await first.query(
      `update public.account_operations
          set result='{"verified":false,"reconciliation_required":true}'::jsonb
        where operation_id=$1 and status='pending' and claim_token=$2`,
      [reconciliationOperation, randomUUID()],
    );
    assert.equal(wrongClaim.rowCount, 0);
    const missingClaim = await first.query(
      `update public.account_operations
          set result='{"verified":false,"reconciliation_required":true}'::jsonb
        where operation_id=$1 and status='pending' and claim_token is null`,
      [reconciliationOperation],
    );
    assert.equal(missingClaim.rowCount, 0);
    const reconciled = await first.query(
      `update public.account_operations
          set result='{"verified":false,"reconciliation_required":true}'::jsonb,
              claim_token=null,claimed_at=null
        where operation_id=$1 and status='pending' and claim_token=$2
        returning *`,
      [reconciliationOperation, reconciliationClaim],
    );
    assert.equal(reconciled.rowCount, 1);
    assert.equal(reconciled.rows[0].result.reconciliation_required, true);
    assert.equal(reconciled.rows[0].claim_token, null);
    const lateCompletion = await first.query(
      `update public.account_operations
          set status='completed',completed_at=clock_timestamp(),result='{"verified":true}'::jsonb
        where operation_id=$1 and status='pending' and claim_token=$2`,
      [reconciliationOperation, reconciliationClaim],
    );
    assert.equal(lateCompletion.rowCount, 0);
    pass('reconciliation requires the exact pending claim and fences late completion');

    const raceOperation = randomUUID();
    const raceClaim = randomUUID();
    await first.query(
      `insert into public.account_operations
        (operation_id,caller_id,action,request_hash,resource_id,claim_token,claimed_at)
       values ($1,$2,'update',$3,$4,$5,clock_timestamp())`,
      [raceOperation, CALLER, HASH_A, randomUUID(), raceClaim],
    );
    const raceResults = await Promise.all([
      first.query(
        `update public.account_operations
            set status='completed',completed_at=clock_timestamp(),result='{"verified":true}'::jsonb,
                claim_token=null,claimed_at=null
          where operation_id=$1 and status='pending' and claim_token=$2`,
        [raceOperation, raceClaim],
      ),
      second.query(
        `update public.account_operations
            set result='{"verified":false,"reconciliation_required":true}'::jsonb,
                claim_token=null,claimed_at=null
          where operation_id=$1 and status='pending' and claim_token=$2`,
        [raceOperation, raceClaim],
      ),
    ]);
    assert.equal(raceResults.reduce((sum, result) => sum + result.rowCount, 0), 1, JSON.stringify(raceResults));
    const raceRow = await first.query('select * from public.account_operations where operation_id=$1', [raceOperation]);
    assert.equal(raceRow.rows[0].claim_token, null);
    if (raceRow.rows[0].status === 'completed') {
      assert.equal(raceRow.rows[0].result.verified, true);
    } else {
      assert.equal(raceRow.rows[0].status, 'pending');
      assert.equal(raceRow.rows[0].result.reconciliation_required, true);
    }
    pass('concurrent completion and reconciliation have exactly one winner');
    await first.query('reset role');

    console.log(`ALL ${passed} REAL POSTGRES ACCOUNT CLAIM TESTS PASSED`);
  } finally {
    await Promise.all(clients.map((client) => client.end().catch(() => {})));
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
