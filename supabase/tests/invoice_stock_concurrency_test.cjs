const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { Client } = require('pg');

const MAIN = '10000000-0000-4000-8000-000000000001';
const databaseUrl = process.env.TEST_DATABASE_URL;
let orderSequence = 0;

function orderNumber() {
  orderSequence += 1;
  return -900000 - orderSequence;
}

async function main() {
  if (!databaseUrl) {
    throw new Error('TEST_DATABASE_URL is required for the disposable Postgres concurrency test');
  }

  const admin = new Client({ connectionString: databaseUrl });
  const first = new Client({ connectionString: databaseUrl });
  const second = new Client({ connectionString: databaseUrl });
  const clients = [admin, first, second];
  await Promise.all(clients.map((client) => client.connect()));

  try {
    // This test always runs against the disposable CI database, never the
    // Supabase project. The auth.uid shim is the same test double used by the
    // isolated PGlite suite; row locks and transactions are real Postgres.
    await admin.query(`
      create role authenticated nologin;
      create role anon nologin;
      create role service_role nologin;
      create schema auth;
      create table auth.users (
        id uuid primary key,
        email text,
        raw_user_meta_data jsonb not null default '{}'::jsonb
      );
      create function auth.uid() returns uuid language sql stable as $uid$
        select nullif(current_setting('app.uid', true), '')::uuid
      $uid$;
      grant usage on schema auth to authenticated, anon;
      grant execute on function auth.uid() to authenticated, anon;
      create publication supabase_realtime;
    `);

    const migrationDir = path.resolve(__dirname, '../migrations');
    // Never replay the comments-only deprecation notice as a migration.
    const files = fs.readdirSync(migrationDir)
      .filter((file) => file.endsWith('.sql') && file !== '20261230223000_cancel_order_stock_and_edit_guard.sql')
      .sort();
    for (const file of files) {
      const sql = fs.readFileSync(path.join(migrationDir, file), 'utf8');
      try {
        await admin.query(sql);
      } catch (error) {
        throw new Error(`migration ${file} failed: ${error.message}`);
      }
    }

    // Insert Auth first with no app_role so the provisioning trigger does not
    // create a second profile; then create the single test main profile.
    await admin.query(
      'insert into auth.users(id,email,raw_user_meta_data) values($1,$2,$3::jsonb)',
      [MAIN, 'main@test.invalid', '{}'],
    );
    await admin.query(
      `insert into public.profiles(id,email,display_name,role,parent_id,is_active,permissions)
       values($1,$2,'Test Main','main',null,true,'{}'::jsonb)`,
      [MAIN, 'main@test.invalid'],
    );

    async function makeOrder(quantities) {
      const productIds = quantities.map(() => randomUUID());
      const orderId = randomUUID();
      const total = quantities.reduce((sum, quantity) => sum + quantity, 0);
      for (let index = 0; index < productIds.length; index += 1) {
        await admin.query(
          `insert into public.products(id,name,price,stock,store_id,created_by)
           values($1,$2,1,$3,$4,$4)`,
          [productIds[index], `concurrency-product-${orderSequence}-${index}`, 100 - quantities[index], MAIN],
        );
      }
      await admin.query(
        `insert into public.orders
          (id,order_number,customer_name,created_by,status,total,store_id,created_at)
         overriding system value values($1,$2,$3,$4,'pending',$5,$6,now())`,
        [orderId, orderNumber(), `concurrency-customer-${orderSequence}`, MAIN, total, MAIN],
      );
      for (let index = 0; index < productIds.length; index += 1) {
        await admin.query(
          `insert into public.order_items
            (order_id,product_id,product_name,quantity,unit_price,subtotal,store_id)
           values($1,$2,$3,$4,1,$5,$6)`,
          [orderId, productIds[index], `concurrency-product-${orderSequence}-${index}`, quantities[index], quantities[index], MAIN],
        );
      }
      await admin.query(
        'update public.order_stock_states set state=$2 where order_id=$1',
        [orderId, 'deducted'],
      );
      return { orderId, productIds, quantities };
    }

    async function stock(productId) {
      const result = await admin.query('select stock from public.products where id=$1', [productId]);
      return result.rows[0].stock;
    }

    async function asMain(client, sql, params) {
      await client.query('begin');
      await client.query("select set_config('app.uid', $1, true)", [MAIN]);
      await client.query('set role authenticated');
      try {
        const result = await client.query(sql, params);
        await client.query('commit');
        return result;
      } catch (error) {
        await client.query('rollback');
        throw error;
      } finally {
        await client.query('reset role');
      }
    }

    // Two requests for the same order and choice must serialize on the order
    // row. The loser sees the committed deletion log and retries idempotently.
    const repeated = await makeOrder([2, 3]);
    const repeatedResults = await Promise.allSettled([
      asMain(first, 'select public.delete_order($1::uuid,$2::boolean)', [repeated.orderId, true]),
      asMain(second, 'select public.delete_order($1::uuid,$2::boolean)', [repeated.orderId, true]),
    ]);
    assert(repeatedResults.every((result) => result.status === 'fulfilled'), JSON.stringify(repeatedResults));
    for (let index = 0; index < repeated.productIds.length; index += 1) {
      assert.equal(await stock(repeated.productIds[index]), 100);
    }
    const repeatedLog = await admin.query('select * from public.order_deletion_log where order_id=$1', [repeated.orderId]);
    assert.equal(repeatedLog.rows.length, 1);
    assert.equal(repeatedLog.rows[0].stock_changed, true);
    console.log('PASS concurrent identical delete retries restore exactly once');

    // Cancellation and deletion may win in either order, but stock can never be
    // restored twice and the deletion must still commit.
    const raced = await makeOrder([4]);
    const raceResults = await Promise.allSettled([
      asMain(first, `select public.update_order_status($1::uuid,'cancelled'::text)`, [raced.orderId]),
      asMain(second, 'select public.delete_order($1::uuid,$2::boolean)', [raced.orderId, true]),
    ]);
    assert.equal(raceResults[1].status, 'fulfilled', JSON.stringify(raceResults));
    assert.equal(await stock(raced.productIds[0]), 100);
    const racedOrder = await admin.query('select 1 from public.orders where id=$1', [raced.orderId]);
    assert.equal(racedOrder.rows.length, 0);
    const racedLog = await admin.query('select * from public.order_deletion_log where order_id=$1', [raced.orderId]);
    assert.equal(racedLog.rows.length, 1);
    console.log('PASS concurrent cancellation/deletion cannot double-restore stock');

    // A race between different choices has one winner. The loser must not
    // silently overwrite the choice or perform a second stock transition.
    const choiceRace = await makeOrder([2]);
    const choiceResults = await Promise.allSettled([
      asMain(first, 'select public.delete_order($1::uuid,$2::boolean)', [choiceRace.orderId, true]),
      asMain(second, 'select public.delete_order($1::uuid,$2::boolean)', [choiceRace.orderId, false]),
    ]);
    assert.equal(choiceResults.filter((result) => result.status === 'fulfilled').length, 1, JSON.stringify(choiceResults));
    const choiceLog = await admin.query('select * from public.order_deletion_log where order_id=$1', [choiceRace.orderId]);
    assert.equal(choiceLog.rows.length, 1);
    const expectedStock = choiceLog.rows[0].restore_requested ? 100 : 98;
    assert.equal(await stock(choiceRace.productIds[0]), expectedStock);
    console.log('PASS concurrent different choices have exactly one winner');

    // Two main-account reviews of the same unknown invoice serialize on the
    // order row. Exactly one documented decision can resolve it; the loser
    // cannot repeat a deduction or restoration.
    const reviewRace = await makeOrder([2, 3]);
    await admin.query('update public.order_stock_states set state=$2 where order_id=$1', [reviewRace.orderId, 'unknown']);
    const reviewResults = await Promise.allSettled([
      asMain(first, 'select public.review_order_stock($1::uuid,$2::text,$3::text,$4::text,$5::text)', [reviewRace.orderId, 'deducted', 'physical_count', 'review-count-a', '']),
      asMain(second, 'select public.review_order_stock($1::uuid,$2::text,$3::text,$4::text,$5::text)', [reviewRace.orderId, 'not_deducted', 'documented_review', 'review-document-b', '']),
    ]);
    assert.equal(reviewResults.filter((result) => result.status === 'fulfilled').length, 1, JSON.stringify(reviewResults));
    assert.equal(reviewResults.filter((result) => result.status === 'rejected').length, 1, JSON.stringify(reviewResults));
    const reviewFailure = reviewResults.find((result) => result.status === 'rejected');
    assert.match(String(reviewFailure.reason.message), /مسبقاً/);
    const resolvedReview = await admin.query('select state from public.order_stock_states where order_id=$1', [reviewRace.orderId]);
    assert(['deducted', 'not_deducted'].includes(resolvedReview.rows[0].state));
    const reviewLog = await admin.query('select * from public.order_stock_review_log where order_id=$1', [reviewRace.orderId]);
    assert.equal(reviewLog.rows.length, 1);
    assert.equal(reviewLog.rows[0].review_status, 'resolved');
    assert.equal(reviewLog.rows[0].stock_changed, false);
    for (let index = 0; index < reviewRace.productIds.length; index += 1) {
      assert.equal(await stock(reviewRace.productIds[index]), 100 - reviewRace.quantities[index]);
    }
    console.log('PASS concurrent unknown-stock reviews have exactly one winner');

    console.log('ALL 4 REAL POSTGRES CONCURRENCY TESTS PASSED');
  } finally {
    await Promise.all(clients.map((client) => client.end().catch(() => {})));
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
