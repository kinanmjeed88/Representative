const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { PGlite } = require('@electric-sql/pglite');

const MAIN = '10000000-0000-4000-8000-000000000001';
const SECONDARY = '10000000-0000-4000-8000-000000000002';
const SECONDARY_ALLOWED = '10000000-0000-4000-8000-000000000003';
const SECONDARY_CUSTOMER_ONLY = '10000000-0000-4000-8000-000000000004';
const SECONDARY_ALL = '10000000-0000-4000-8000-000000000005';
const SECONDARY_VIEW_ORDERS = '10000000-0000-4000-8000-000000000006';
const SECONDARY_EDIT_ORDERS = '10000000-0000-4000-8000-000000000010';
const SECONDARY_DELETE_ONLY = '10000000-0000-4000-8000-000000000011';
const SECONDARY_FULL_ACCESS = '10000000-0000-4000-8000-000000000012';
const SECONDARY_FULL_UPDATE = '10000000-0000-4000-8000-000000000013';
const SECONDARY_STATS_ONLY = '10000000-0000-4000-8000-000000000007';
const SECONDARY_INACTIVE = '10000000-0000-4000-8000-000000000008';
const SECONDARY_DELETED = '10000000-0000-4000-8000-000000000009';
let db;
let sequence = 0;
const results = [];

function id() {
  sequence += 1;
  return `00000000-0000-4000-8000-${String(sequence).padStart(12, '0')}`;
}
function orderNumber() { return -100000 - sequence; }
function pass(name, detail = '') { results.push({ name, result: 'passed', detail }); console.log('PASS', name, detail); }

async function asUser(uid, sql, params = []) {
  await db.exec('begin');
  await db.query("select set_config('app.uid', $1, true)", [uid]);
  await db.exec('set role authenticated');
  try {
    const result = await db.query(sql, params);
    await db.exec('commit');
    return result;
  } catch (error) {
    await db.exec('rollback');
    throw error;
  } finally {
    await db.exec('reset role');
  }
}
async function expectError(uid, sql, params, pattern) {
  let error;
  try { await asUser(uid, sql, params); } catch (e) { error = e; }
  assert(error, `expected error: ${pattern}`);
  assert.match(String(error.message), pattern);
  return error;
}
async function expectAnonError(sql, params, pattern) {
  let error;
  await db.exec('set role anon');
  try {
    await db.query(sql, params);
  } catch (e) {
    error = e;
  } finally {
    await db.exec('reset role');
  }
  assert(error, `expected anonymous call to fail: ${pattern}`);
  assert.match(String(error.message), pattern);
  return error;
}
async function rows(sql, params = []) { return (await db.query(sql, params)).rows; }
async function stock(productId) { return (await rows('select stock from public.products where id=$1', [productId]))[0].stock; }
async function state(orderId) { return (await rows('select state from public.order_stock_states where order_id=$1', [orderId]))[0]?.state; }
async function orderStatus(orderId) { return (await rows('select status from public.orders where id=$1', [orderId]))[0]?.status; }
async function deletionLog(orderId) { return (await rows('select * from public.order_deletion_log where order_id=$1', [orderId]))[0]; }

async function makeFixture({ state = 'deducted', status = 'pending', quantities = [2, 3], initialStock = 100 } = {}) {
  const productIds = quantities.map(() => id());
  const orderId = id();
  const customerName = `test-customer-${sequence}`;
  const total = quantities.reduce((a, b) => a + b, 0);
  const deducted = state === 'deducted' || state === 'unknown' ? total : 0;
  for (let i = 0; i < productIds.length; i++) {
    await db.query(
      'insert into public.products(id,name,price,stock,store_id,created_by) values($1,$2,1,$3,$4,$5)',
      [productIds[i], `test-product-${sequence}-${i}`, initialStock - deducted, MAIN, MAIN],
    );
  }
  await db.query(
    `insert into public.orders
      (id,order_number,customer_name,created_by,status,total,store_id,created_at)
     overriding system value values($1,$2,$3,$4,$5,0,$6,now())`,
    [orderId, orderNumber(), customerName, MAIN, status, MAIN],
  );
  for (let i = 0; i < productIds.length; i++) {
    await db.query(
      `insert into public.order_items(order_id,product_id,product_name,quantity,unit_price,subtotal,store_id)
       values($1,$2,$3,$4,1,$5,$6)`,
      [orderId, productIds[i], `test-product-${sequence}-${i}`, quantities[i], quantities[i], MAIN],
    );
  }
  await db.query('update public.order_stock_states set state=$2 where order_id=$1', [orderId, state]);
  return { orderId, productIds, quantities, initialStock, total, customerName };
}

async function linkCustomer(fixture, customerId = id()) {
  await db.query(
    `insert into public.customers(id,name,phone,location,store_id,created_by)
     values($1,$2,'master-phone','master-location',$3,$4)`,
    [customerId, fixture.customerName, MAIN, MAIN],
  );
  await db.query('update public.orders set customer_id=$2 where id=$1', [fixture.orderId, customerId]);
  return customerId;
}

async function customerExists(customerId) {
  return (await rows('select 1 from public.customers where id=$1', [customerId])).length === 1;
}

async function itemCount(orderId) {
  return (await rows('select count(*)::int as count from public.order_items where order_id=$1', [orderId]))[0].count;
}

async function main() {
  db = new PGlite();
  await db.waitReady;
  await db.exec(`
    create role authenticated nologin;
    create role anon nologin;
    create role service_role nologin;
    create schema auth;
    create table auth.users (id uuid primary key, email text, raw_user_meta_data jsonb not null default '{}'::jsonb);
    create function auth.uid() returns uuid language sql stable as $uid$
      select nullif(current_setting('app.uid', true), '')::uuid
    $uid$;
    create publication supabase_realtime;
  `);
  const dir = path.resolve(__dirname, '../migrations');
  // This file is a comments-only deprecation notice, not a migration to
  // replay. The reviewed implementation is 20261230235900.
  const files = fs.readdirSync(dir)
    .filter(f => f.endsWith('.sql') && f !== '20261230223000_cancel_order_stock_and_edit_guard.sql')
    .sort();
  for (const file of files) {
    let sql = fs.readFileSync(path.join(dir, file), 'utf8');
    sql = sql.replace(/create extension if not exists pgcrypto;/g, '');
    await db.exec(sql);
  }
  await db.query(
    'insert into auth.users(id,email,raw_user_meta_data) values($1,$2,$3::jsonb)',
    [MAIN, 'main@test.invalid', JSON.stringify({ app_role: 'main', display_name: 'Test Main' })],
  );
  const secondaryProfiles = [
    [SECONDARY, { can_delete_orders: false }],
    [SECONDARY_ALLOWED, { can_delete_orders: true }],
    [SECONDARY_CUSTOMER_ONLY, { can_delete_customers: true, can_delete_orders: false }],
    [SECONDARY_ALL, { can_delete_customers: true, can_delete_orders: true }],
    [SECONDARY_VIEW_ORDERS, { can_view_orders: true }],
    [SECONDARY_EDIT_ORDERS, { can_edit_orders: true }],
    [SECONDARY_DELETE_ONLY, { can_delete_orders: true }],
    [SECONDARY_FULL_ACCESS, { can_full_access: true }],
    [SECONDARY_FULL_UPDATE, { can_view_orders: true }],
    [SECONDARY_STATS_ONLY, { can_view_stats: true }],
    [SECONDARY_INACTIVE, { can_view_orders: true }],
    [SECONDARY_DELETED, { can_view_orders: true }],
  ];
  for (const [uid, permissions] of secondaryProfiles) {
    await db.query('insert into auth.users(id,email,raw_user_meta_data) values($1,$2,$3::jsonb)', [uid, `${uid}@test.invalid`, JSON.stringify({ app_role: 'secondary' })]);
    await db.query(
      `insert into public.profiles(id,email,display_name,role,parent_id,is_active,permissions)
       values($1,$2,'Test Secondary','secondary',$3,true,$4::jsonb)`,
      [uid, `${uid}@test.invalid`, MAIN, JSON.stringify(permissions)],
    );
  }
  await db.query(
    'update public.profiles set is_active=false where id=$1',
    [SECONDARY_INACTIVE],
  );
  await db.query(
    'update public.profiles set deleted_at=now() where id=$1',
    [SECONDARY_DELETED],
  );
  pass('migration replay and isolated profiles');

  // New RPC-created invoices record a verified deduction.
  const createProduct = id();
  await db.query('insert into public.products(id,name,price,stock,store_id,created_by) values($1,$2,2,20,$3,$4)', [createProduct, 'rpc-product', MAIN, MAIN]);
  const created = await asUser(MAIN, `select public.create_order_v2($1::text,$2::text,$3::text,$4::text,$5::jsonb,$6::uuid) as id`, [
    'rpc-customer-unique', '', '', '', JSON.stringify([{ product_id: createProduct, quantity: 4 }]), null,
  ]);
  const createdId = created.rows[0].id;
  assert.equal(await stock(createProduct), 16);
  assert.equal(await state(createdId), 'deducted');
  pass('RPC creation records deducted state and deducts stock once');

  // Explicit UUID identity remains authoritative, and an unchanged linked name
  // keeps the UUID while taking authoritative master phone/location values.
  const identityCustomerA = id();
  const identityCustomerB = id();
  const identityProduct = id();
  await db.query(
    `insert into public.customers(id,name,phone,location,store_id,created_by)
     values($1,'identity-a','phone-a','location-a',$3,$4),
           ($2,'identity-b','phone-b','location-b',$3,$4)`,
    [identityCustomerA, identityCustomerB, MAIN, MAIN],
  );
  await db.query('insert into public.products(id,name,price,stock,store_id,created_by) values($1,$2,3,20,$3,$4)', [identityProduct, 'identity-product', MAIN, MAIN]);
  const identityCreated = await asUser(MAIN, `select public.create_order_v2($1::text,$2::text,$3::text,$4::text,$5::jsonb,$6::uuid) as id`, [
    'identity-b', 'ignored', 'ignored', '', JSON.stringify([{ product_id: identityProduct, quantity: 1 }]), identityCustomerA,
  ]);
  const identityOrderId = identityCreated.rows[0].id;
  const identityOrder = (await rows('select customer_id,customer_name,customer_phone from public.orders where id=$1', [identityOrderId]))[0];
  assert.equal(identityOrder.customer_id, identityCustomerA);
  assert.equal(identityOrder.customer_name, 'identity-a');
  assert.equal(identityOrder.customer_phone, 'phone-a');
  await asUser(MAIN, `select public.update_order($1::uuid,$2::text,'ignored'::text,'ignored'::text,''::text,$3::jsonb,null::uuid)`, [
    identityOrderId, 'identity-a', JSON.stringify([{ product_id: identityProduct, quantity: 1 }]),
  ]);
  const identityUpdated = (await rows('select customer_id,customer_phone,customer_location from public.orders where id=$1', [identityOrderId]))[0];
  assert.equal(identityUpdated.customer_id, identityCustomerA);
  assert.equal(identityUpdated.customer_phone, 'phone-a');
  assert.equal(identityUpdated.customer_location, 'location-a');
  pass('customer UUID and unchanged linked identity fixes are preserved');

  // Active delete with return restores the exact sum, including duplicate lines.
  const withReturn = await makeFixture({ quantities: [2, 3] });
  // Make the two lines belong to one product to exercise aggregation.
  await db.query('update public.order_items set product_id=$2 where order_id=$1 and product_id=$3', [withReturn.orderId, withReturn.productIds[0], withReturn.productIds[1]]);
  await db.query('delete from public.products where id=$1', [withReturn.productIds[1]]);
  // The FK sets the second line's product_id to null; instead use two lines on
  // the remaining product explicitly for the duplicate-line case.
  await db.query('update public.order_items set product_id=$2 where order_id=$1', [withReturn.orderId, withReturn.productIds[0]]);
  await db.query('update public.products set stock=95 where id=$1', [withReturn.productIds[0]]);
  await asUser(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [withReturn.orderId]);
  assert.equal(await stock(withReturn.productIds[0]), 100);
  assert.equal(await orderStatus(withReturn.orderId), undefined);
  assert.equal((await deletionLog(withReturn.orderId)).stock_changed, true);
  await asUser(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [withReturn.orderId]);
  assert.equal(await stock(withReturn.productIds[0]), 100);
  pass('delete with return aggregates duplicate items and retry is idempotent');

  // Active delete without return never changes stock.
  const withoutReturn = await makeFixture({ quantities: [4] });
  const beforeWithout = await stock(withoutReturn.productIds[0]);
  await asUser(MAIN, 'select public.delete_order($1::uuid,false::boolean)', [withoutReturn.orderId]);
  assert.equal(await stock(withoutReturn.productIds[0]), beforeWithout);
  assert.equal((await deletionLog(withoutReturn.orderId)).restore_requested, false);
  assert.equal((await deletionLog(withoutReturn.orderId)).stock_changed, false);
  pass('delete without return leaves stock unchanged');

  // Cancellation restores once; repeated cancellation does not restore again.
  const cancel = await makeFixture({ quantities: [2, 3] });
  const beforeCancel = await stock(cancel.productIds[0]);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'cancelled'::text)`, [cancel.orderId]);
  assert.equal(await stock(cancel.productIds[0]), beforeCancel + 2);
  assert.equal(await state(cancel.orderId), 'restored');
  assert.equal(await orderStatus(cancel.orderId), 'cancelled');
  await asUser(MAIN, `select public.update_order_status($1::uuid,'cancelled'::text)`, [cancel.orderId]);
  assert.equal(await stock(cancel.productIds[0]), beforeCancel + 2);
  pass('cancellation restores once and repeated cancellation is a no-op');

  // Cancelled delete with return cannot restore a second time.
  const cancelledDelete = await makeFixture({ state: 'restored', status: 'cancelled', quantities: [5] });
  const beforeCancelledDelete = await stock(cancelledDelete.productIds[0]);
  await asUser(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [cancelledDelete.orderId]);
  assert.equal(await stock(cancelledDelete.productIds[0]), beforeCancelledDelete);
  pass('cancelled delete with return does not repeat restoration');

  // Cancelled delete without return also leaves stock unchanged.
  const cancelledNoReturn = await makeFixture({ state: 'restored', status: 'cancelled', quantities: [5] });
  const beforeCancelledNoReturn = await stock(cancelledNoReturn.productIds[0]);
  await asUser(MAIN, 'select public.delete_order($1::uuid,false::boolean)', [cancelledNoReturn.orderId]);
  assert.equal(await stock(cancelledNoReturn.productIds[0]), beforeCancelledNoReturn);
  pass('cancelled delete without return leaves stock unchanged');

  // Unknown state fails closed for return/cancel, but explicit no-return delete is safe.
  const unknown = await makeFixture({ state: 'unknown', quantities: [4] });
  const beforeUnknown = await stock(unknown.productIds[0]);
  await expectError(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [unknown.orderId], /غير معروفة/);
  assert.equal(await stock(unknown.productIds[0]), beforeUnknown);
  assert.equal(await orderStatus(unknown.orderId), 'pending');
  await expectError(MAIN, `select public.update_order_status($1::uuid,'cancelled'::text)`, [unknown.orderId], /غير معروفة/);
  assert.equal(await stock(unknown.productIds[0]), beforeUnknown);
  await asUser(MAIN, 'select public.delete_order($1::uuid,false::boolean)', [unknown.orderId]);
  assert.equal(await stock(unknown.productIds[0]), beforeUnknown);
  assert.equal((await deletionLog(unknown.orderId)).previous_stock_state, 'unknown');
  pass('unknown state never auto-restores and no-return deletion is explicit');

  // Unknown provenance blocks edits and every real status transition before
  // any customer, item, stock, or status write can commit.
  const unknownEdit = await makeFixture({ state: 'unknown', quantities: [2] });
  const unknownEditStock = await stock(unknownEdit.productIds[0]);
  const unknownEditItems = await itemCount(unknownEdit.orderId);
  await expectError(MAIN, `select public.update_order($1::uuid,$2::text,''::text,''::text,''::text,$3::jsonb,null::uuid)`, [
    unknownEdit.orderId, unknownEdit.customerName, JSON.stringify([{ product_id: unknownEdit.productIds[0], quantity: 1 }]),
  ], /غير معروفة/);
  await expectError(MAIN, `select public.update_order_status($1::uuid,'confirmed'::text)`, [unknownEdit.orderId], /غير معروفة/);
  await expectError(MAIN, `select public.update_order_status($1::uuid,null::text)`, [unknownEdit.orderId], /حالة غير صالحة/);
  assert.equal(await stock(unknownEdit.productIds[0]), unknownEditStock);
  assert.equal(await itemCount(unknownEdit.orderId), unknownEditItems);
  assert.equal(await orderStatus(unknownEdit.orderId), 'pending');
  pass('unknown edits and status transitions fail closed without writes');

  // A lost product link cannot be silently ignored during restoration.
  const lostProduct = await makeFixture({ quantities: [2] });
  await db.query('update public.order_items set product_id=null where order_id=$1', [lostProduct.orderId]);
  const lostProductStock = await stock(lostProduct.productIds[0]);
  await expectError(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [lostProduct.orderId], /فقدت ارتباطها/);
  assert.equal(await stock(lostProduct.productIds[0]), lostProductStock);
  assert.equal(await orderStatus(lostProduct.orderId), 'pending');
  pass('lost product links fail closed instead of skipping restoration');

  // Even an explicit no-return delete cannot cascade across a mismatched item
  // store; tenant integrity is checked before any deletion.
  const crossStore = await makeFixture({ quantities: [1] });
  await db.query('update public.order_items set store_id=$2 where order_id=$1', [crossStore.orderId, SECONDARY_ALLOWED]);
  const crossStoreStock = await stock(crossStore.productIds[0]);
  await expectError(MAIN, 'select public.delete_order($1::uuid,false::boolean)', [crossStore.orderId], /لا تنتمي/);
  assert.equal(await stock(crossStore.productIds[0]), crossStoreStock);
  assert.equal(await orderStatus(crossStore.orderId), 'pending');
  pass('cross-store items block both deletion choices');

  // not_deducted never creates stock on delete or cancellation/reactivation.
  const notDeducted = await makeFixture({ state: 'not_deducted', quantities: [4] });
  const beforeNotDeducted = await stock(notDeducted.productIds[0]);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'cancelled'::text)`, [notDeducted.orderId]);
  assert.equal(await stock(notDeducted.productIds[0]), beforeNotDeducted);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'pending'::text)`, [notDeducted.orderId]);
  assert.equal(await stock(notDeducted.productIds[0]), beforeNotDeducted);
  await asUser(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [notDeducted.orderId]);
  assert.equal(await stock(notDeducted.productIds[0]), beforeNotDeducted);
  pass('not_deducted never creates stock');

  // Reactivation reserves stock and rolls back all changes on insufficient stock.
  const reactivate = await makeFixture({ state: 'restored', status: 'cancelled', quantities: [5] });
  const beforeReactivate = await stock(reactivate.productIds[0]);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'pending'::text)`, [reactivate.orderId]);
  assert.equal(await stock(reactivate.productIds[0]), beforeReactivate - 5);
  assert.equal(await state(reactivate.orderId), 'deducted');
  pass('reactivation reserves restored stock once');

  const insufficientA = id();
  const insufficientB = id();
  const insufficientOrder = id();
  await db.query('insert into public.products(id,name,price,stock,store_id,created_by) values($1::uuid,$2::text,1,10,$3::uuid,$4::uuid),($5::uuid,$6::text,1,0,$3::uuid,$4::uuid)', [insufficientA, 'insufficient-a', MAIN, MAIN, insufficientB, 'insufficient-b']);
  await db.query(`insert into public.orders(id,order_number,customer_name,created_by,status,store_id) overriding system value values($1::uuid,$2::bigint,'insufficient-customer',$3::uuid,'cancelled',$4::uuid)`, [insufficientOrder, orderNumber(), MAIN, MAIN]);
  await db.query(`insert into public.order_items(order_id,product_id,product_name,quantity,store_id) values($1::uuid,$2::uuid,'a'::text,5::int,$4::uuid),($1::uuid,$3::uuid,'b'::text,1::int,$4::uuid)`, [insufficientOrder, insufficientA, insufficientB, MAIN]);
  await db.query(`update public.order_stock_states set state='restored' where order_id=$1`, [insufficientOrder]);
  const stockABefore = await stock(insufficientA);
  await expectError(MAIN, `select public.update_order_status($1::uuid,'pending'::text)`, [insufficientOrder], /غير كافٍ/);
  assert.equal(await stock(insufficientA), stockABefore);
  assert.equal(await stock(insufficientB), 0);
  assert.equal(await orderStatus(insufficientOrder), 'cancelled');
  assert.equal(await state(insufficientOrder), 'restored');
  pass('failed reactivation rolls back all stock and status changes');

  // Secondary without permission is rejected; an explicitly permitted secondary can delete.
  const denied = await makeFixture({ quantities: [1] });
  const deniedBefore = await stock(denied.productIds[0]);
  await expectError(SECONDARY, 'select public.delete_order($1::uuid,false::boolean)', [denied.orderId], /صلاحية حذف/);
  assert.equal(await stock(denied.productIds[0]), deniedBefore);
  assert.equal(await orderStatus(denied.orderId), 'pending');
  const allowed = await makeFixture({ quantities: [1] });
  await asUser(SECONDARY_ALLOWED, 'select public.delete_order($1::uuid,false::boolean)', [allowed.orderId]);
  assert.equal(await orderStatus(allowed.orderId), undefined);
  pass('delete permissions enforce secondary denial and explicit allowance');

  // A different choice on retry is rejected without another stock change.
  const retryChoice = await makeFixture({ quantities: [2] });
  await asUser(MAIN, 'select public.delete_order($1::uuid,false::boolean)', [retryChoice.orderId]);
  const retryStock = await stock(retryChoice.productIds[0]);
  await expectError(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [retryChoice.orderId], /مسبقاً/);
  assert.equal(await stock(retryChoice.productIds[0]), retryStock);
  pass('retry with a different choice cannot change stock');

  // A failure during restoration rolls back earlier product updates and the delete.
  const restoreFailure = await makeFixture({ quantities: [2, 3] });
  await db.query('update public.products set store_id=null where id=$1', [restoreFailure.productIds[1]]);
  const failureStockA = await stock(restoreFailure.productIds[0]);
  const failureStockB = await stock(restoreFailure.productIds[1]);
  const restoreError = await expectError(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [restoreFailure.orderId], /المادة المرتبطة بالفاتورة غير موجودة في المتجر/);
  assert.match(restoreError.message, /المادة المرتبطة بالفاتورة غير موجودة في المتجر/);
  assert.equal(await stock(restoreFailure.productIds[0]), failureStockA);
  assert.equal(await stock(restoreFailure.productIds[1]), failureStockB);
  assert.equal(await orderStatus(restoreFailure.orderId), 'pending');
  assert.equal(await state(restoreFailure.orderId), 'deducted');
  assert.equal(await deletionLog(restoreFailure.orderId), undefined);
  pass('failed stock restoration rolls back stock and preserves the invoice');

  // Cancelling/editing guards and active edits preserve the state machine.
  const cancelledEdit = await makeFixture({ state: 'restored', status: 'cancelled', quantities: [2] });
  const cancelledEditStock = await stock(cancelledEdit.productIds[0]);
  await expectError(
    MAIN,
    `select public.update_order($1::uuid,$2::text,''::text,''::text,''::text,$3::jsonb,null::uuid)`,
    [cancelledEdit.orderId, cancelledEdit.customerName, JSON.stringify([{ product_id: cancelledEdit.productIds[0], quantity: 1 }])],
    /ملغاة/,
  );
  assert.equal(await stock(cancelledEdit.productIds[0]), cancelledEditStock);
  assert.equal(await orderStatus(cancelledEdit.orderId), 'cancelled');
  pass('cancelled invoices cannot be edited or have stock changed');

  const edited = await makeFixture({ quantities: [2] });
  const editedBefore = await stock(edited.productIds[0]);
  await asUser(
    MAIN,
    `select public.update_order($1::uuid,$2::text,''::text,''::text,''::text,$3::jsonb,null::uuid)`,
    [edited.orderId, edited.customerName, JSON.stringify([{ product_id: edited.productIds[0], quantity: 1 }])],
  );
  assert.equal(await stock(edited.productIds[0]), editedBefore + 1);
  assert.equal(await state(edited.orderId), 'deducted');
  pass('active edit restores old items and reserves the new items atomically');

  // Multiple distinct products are restored independently and exactly once.
  const multiple = await makeFixture({ quantities: [2, 4] });
  const multipleBefore = await Promise.all(multiple.productIds.map(stock));
  await asUser(MAIN, 'select public.delete_order($1::uuid,true::boolean)', [multiple.orderId]);
  for (let i = 0; i < multiple.productIds.length; i++) {
    assert.equal(await stock(multiple.productIds[i]), multipleBefore[i] + multiple.quantities[i]);
  }
  pass('delete with return handles multiple distinct products');

  // Customer deletion passes the caller's choice through to every invoice.
  const customerWithReturn = await makeFixture({ quantities: [2] });
  const customerWithReturnId = await linkCustomer(customerWithReturn);
  const customerReturnStock = await stock(customerWithReturn.productIds[0]);
  await asUser(MAIN, 'select public.delete_customer($1::uuid,true::boolean)', [customerWithReturnId]);
  assert.equal(await stock(customerWithReturn.productIds[0]), customerReturnStock + 2);
  assert.equal(await orderStatus(customerWithReturn.orderId), undefined);
  assert.equal(await customerExists(customerWithReturnId), false);
  assert.equal((await deletionLog(customerWithReturn.orderId)).restore_requested, true);

  const customerWithoutReturn = await makeFixture({ quantities: [2] });
  const customerWithoutReturnId = await linkCustomer(customerWithoutReturn);
  const customerNoReturnStock = await stock(customerWithoutReturn.productIds[0]);
  await asUser(MAIN, 'select public.delete_customer($1::uuid,false::boolean)', [customerWithoutReturnId]);
  assert.equal(await stock(customerWithoutReturn.productIds[0]), customerNoReturnStock);
  assert.equal(await orderStatus(customerWithoutReturn.orderId), undefined);
  assert.equal((await deletionLog(customerWithoutReturn.orderId)).restore_requested, false);
  pass('customer deletion honors both explicit stock choices');

  // Old/null customer-delete calls fail closed and leave the customer intact.
  const shimCustomerId = id();
  await db.query('insert into public.customers(id,name,store_id,created_by) values($1,$2,$3,$4)', [shimCustomerId, 'customer-shim', MAIN, MAIN]);
  await expectError(MAIN, 'select public.delete_customer($1::uuid,null::boolean)', [shimCustomerId], /اختر صراحة/);
  await expectError(MAIN, 'select public.delete_customer($1::uuid)', [shimCustomerId], /permission denied|اختيار صريح/);
  assert.equal(await customerExists(shimCustomerId), true);
  pass('customer deletion requires an explicit non-null choice');

  // If a later invoice is unknown, an earlier restoration is rolled back too.
  const customerRollback = await makeFixture({ quantities: [2] });
  const customerUnknown = await makeFixture({ state: 'unknown', quantities: [3] });
  const customerRollbackId = await linkCustomer(customerRollback);
  await db.query('update public.orders set customer_id=$2 where id=$1', [customerUnknown.orderId, customerRollbackId]);
  await db.query(`update public.orders set created_at='2026-01-01'::timestamptz where id=$1`, [customerRollback.orderId]);
  await db.query(`update public.orders set created_at='2026-01-02'::timestamptz where id=$1`, [customerUnknown.orderId]);
  const rollbackStockA = await stock(customerRollback.productIds[0]);
  const rollbackStockB = await stock(customerUnknown.productIds[0]);
  await expectError(MAIN, 'select public.delete_customer($1::uuid,true::boolean)', [customerRollbackId], /غير معروفة/);
  assert.equal(await stock(customerRollback.productIds[0]), rollbackStockA);
  assert.equal(await stock(customerUnknown.productIds[0]), rollbackStockB);
  assert.equal(await orderStatus(customerRollback.orderId), 'pending');
  assert.equal(await orderStatus(customerUnknown.orderId), 'pending');
  assert.equal(await customerExists(customerRollbackId), true);
  assert.equal(await deletionLog(customerRollback.orderId), undefined);
  assert.equal(await deletionLog(customerUnknown.orderId), undefined);
  pass('customer deletion rolls back earlier invoices when a later state is unknown');

  // Customer-delete permission never implicitly grants invoice-delete permission.
  const deniedCustomer = await makeFixture({ quantities: [1] });
  const deniedCustomerId = await linkCustomer(deniedCustomer);
  await expectError(SECONDARY_CUSTOMER_ONLY, 'select public.delete_customer($1::uuid,false::boolean)', [deniedCustomerId], /صلاحية حذف الفواتير/);
  assert.equal(await customerExists(deniedCustomerId), true);
  assert.equal(await orderStatus(deniedCustomer.orderId), 'pending');
  const allowedCustomer = await makeFixture({ quantities: [1] });
  const allowedCustomerId = await linkCustomer(allowedCustomer);
  const allowedCustomerStock = await stock(allowedCustomer.productIds[0]);
  await asUser(SECONDARY_ALL, 'select public.delete_customer($1::uuid,false::boolean)', [allowedCustomerId]);
  assert.equal(await orderStatus(allowedCustomer.orderId), undefined);
  assert.equal(await stock(allowedCustomer.productIds[0]), allowedCustomerStock);
  pass('customer and invoice permissions remain independent and fail closed');

  // Unknown-stock review is read-only until a main account records a documented
  // decision. It never changes product balances or other invoices.
  const reviewFixture = await makeFixture({ state: 'unknown', quantities: [2, 3] });
  const reviewStockBefore = await Promise.all(reviewFixture.productIds.map(stock));
  const reviewDetail = await asUser(MAIN, 'select * from public.get_order_stock_review($1::uuid)', [reviewFixture.orderId]);
  const reviewRow = reviewDetail.rows[0];
  const reviewOrderNumber = (await rows('select order_number from public.orders where id=$1', [reviewFixture.orderId]))[0].order_number;
  assert.equal(reviewRow.stock_state, 'unknown');
  assert.equal(reviewRow.order_number, reviewOrderNumber);
  assert.equal(reviewRow.customer_name, reviewFixture.customerName);
  const reviewItems = typeof reviewRow.items === 'string' ? JSON.parse(reviewRow.items) : reviewRow.items;
  assert.equal(reviewItems.length, 2);
  assert.deepEqual(reviewItems.map(item => item.quantity), [2, 3]);
  assert.equal(await state(reviewFixture.orderId), 'unknown');
  assert.deepEqual(await Promise.all(reviewFixture.productIds.map(stock)), reviewStockBefore);
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId])).length, 0);
  pass('unknown review exposes invoice/items without changing stock or state');

  // Statistics permission is not invoice/items permission. This regression
  // test fails if the security-definer RPC is broadened to stats-only users.
  await expectError(
    SECONDARY_STATS_ONLY,
    'select * from public.get_order_stock_review($1::uuid)',
    [reviewFixture.orderId],
    /صلاحية عرض تفاصيل المخزون/,
  );
  pass('stats-only secondary cannot read invoice review details');

  // A secondary with invoice-read permission may inspect the review, but the
  // separate reconciliation RPC remains main-account-only.
  const secondaryReview = await asUser(
    SECONDARY_VIEW_ORDERS,
    'select * from public.get_order_stock_review($1::uuid)',
    [reviewFixture.orderId],
  );
  assert.equal(secondaryReview.rows[0].stock_state, 'unknown');
  assert.equal(secondaryReview.rows[0].items.length, 2);
  await expectError(
    SECONDARY_VIEW_ORDERS,
    'select public.review_order_stock($1::uuid,$2::text,$3::text,$4::text,$5::text)',
    [reviewFixture.orderId, 'deducted', 'physical_count', 'secondary-count', ''],
    /فقط الحساب الرئيسي/,
  );
  assert.equal(await state(reviewFixture.orderId), 'unknown');
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId])).length, 0);
  pass('invoice-view secondary can read but cannot reconcile stock');

  // Edit/delete order permissions already imply invoice read access in the
  // existing RLS policy, so the definer review RPC must not be narrower.
  for (const uid of [SECONDARY_EDIT_ORDERS, SECONDARY_ALLOWED]) {
    const permittedReview = await asUser(
      uid,
      'select * from public.get_order_stock_review($1::uuid)',
      [reviewFixture.orderId],
    );
    assert.equal(permittedReview.rows[0].stock_state, 'unknown');
    await expectError(
      uid,
      'select public.review_order_stock($1::uuid,$2::text,$3::text,$4::text,$5::text)',
      [reviewFixture.orderId, 'deducted', 'physical_count', 'secondary-count', ''],
      /فقط الحساب الرئيسي/,
    );
  }
  pass('edit/delete order permissions retain read access without reconciliation rights');

  await expectError(
    SECONDARY_INACTIVE,
    'select * from public.get_order_stock_review($1::uuid)',
    [reviewFixture.orderId],
    /صلاحية عرض تفاصيل المخزون/,
  );
  await expectError(
    SECONDARY_DELETED,
    'select * from public.get_order_stock_review($1::uuid)',
    [reviewFixture.orderId],
    /صلاحية عرض تفاصيل المخزون/,
  );
  await expectAnonError(
    'select public.get_order_stock_review($1::uuid)',
    [reviewFixture.orderId],
    /permission denied/,
  );
  pass('inactive, deleted, and anonymous callers cannot read review details');

  // A row from another store must not become visible through the definer RPC.
  const foreignOrderId = id();
  await db.query(
    `insert into public.orders
      (id,order_number,customer_name,created_by,status,total,store_id,created_at)
     overriding system value values($1,$2,'foreign-store-customer',$3,'pending',0,$4,now())`,
    [foreignOrderId, -700000 - sequence, MAIN, SECONDARY_VIEW_ORDERS],
  );
  await expectError(
    MAIN,
    'select * from public.get_order_stock_review($1::uuid)',
    [foreignOrderId],
    /غير موجودة في هذا المتجر/,
  );
  pass('cross-store invoice review is denied without exposing its rows');

  await expectError(
    SECONDARY,
    'select public.review_order_stock($1::uuid,$2::text,$3::text,$4::text,$5::text)',
    [reviewFixture.orderId, 'deducted', 'physical_count', 'unauthorized-count', ''],
    /فقط الحساب الرئيسي/,
  );
  assert.equal(await state(reviewFixture.orderId), 'unknown');
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId])).length, 0);
  pass('secondary account cannot resolve unknown stock');

  const keepUnknownSql = 'select public.review_order_stock($1::uuid,$2::text,$3::text,$4::text,$5::text)';
  const keepUnknownParams = [reviewFixture.orderId, 'keep_unknown', 'review_note', 'manual-note-1', 'reviewed without stock change'];
  await asUser(MAIN, keepUnknownSql, keepUnknownParams);
  await asUser(MAIN, keepUnknownSql, keepUnknownParams);
  let reviewLogs = await rows('select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId]);
  assert.equal(reviewLogs.length, 1);
  assert.equal(reviewLogs[0].review_status, 'pending');
  assert.equal(reviewLogs[0].decision, 'keep_unknown');
  assert.equal(reviewLogs[0].reviewed_by, MAIN);
  assert.equal(reviewLogs[0].stock_changed, false);
  assert.equal(await state(reviewFixture.orderId), 'unknown');
  assert.deepEqual(await Promise.all(reviewFixture.productIds.map(stock)), reviewStockBefore);
  pass('keep_unknown records an audited review and identical retry is idempotent');

  const resolveSql = 'select public.review_order_stock($1::uuid,$2::text,$3::text,$4::text,$5::text)';

  // Idempotency is scoped to the reviewer. A historical/different reviewer's
  // identical pending note must remain visible as its own append-only review,
  // rather than being silently mistaken for this reviewer's retry.
  const reviewerRetry = await makeFixture({ state: 'unknown', quantities: [1] });
  const otherReviewer = id();
  const reviewerOrderNumber = (await rows('select order_number from public.orders where id=$1', [reviewerRetry.orderId]))[0].order_number;
  await db.query(
    `insert into public.order_stock_review_log
      (order_id,order_number,store_id,reviewed_by,review_status,decision,evidence_type,evidence_ref,note,previous_state,new_state,stock_changed)
     values ($1,$2,$3,$4,'pending','keep_unknown','review_note','shared-note','same note','unknown','unknown',false)`,
    [reviewerRetry.orderId, reviewerOrderNumber, MAIN, otherReviewer],
  );
  await asUser(MAIN, keepUnknownSql, [reviewerRetry.orderId, 'keep_unknown', 'review_note', 'shared-note', 'same note']);
  const reviewerLogs = await rows('select reviewed_by from public.order_stock_review_log where order_id=$1', [reviewerRetry.orderId]);
  assert.equal(reviewerLogs.length, 2);
  assert.deepEqual(new Set(reviewerLogs.map((row) => row.reviewed_by)), new Set([MAIN, otherReviewer]));
  pass('different reviewers do not collapse into one idempotent keep_unknown audit row');

  // Missing items, lost product links, and cross-store products must never be
  // "resolved" by a privileged caller. Each failure leaves state/log untouched.
  const emptyReview = await makeFixture({ state: 'unknown', quantities: [] });
  await expectError(MAIN, resolveSql, [emptyReview.orderId, 'deducted', 'physical_count', 'empty-items', ''], /بنود الفاتورة/);
  assert.equal(await state(emptyReview.orderId), 'unknown');
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [emptyReview.orderId])).length, 0);

  const lostLinkReview = await makeFixture({ state: 'unknown', quantities: [2] });
  await db.query('update public.order_items set product_id=null where order_id=$1', [lostLinkReview.orderId]);
  await expectError(MAIN, resolveSql, [lostLinkReview.orderId, 'deducted', 'physical_count', 'lost-link', ''], /بنود الفاتورة/);
  assert.equal(await state(lostLinkReview.orderId), 'unknown');
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [lostLinkReview.orderId])).length, 0);

  const foreignProductReview = await makeFixture({ state: 'unknown', quantities: [2] });
  await db.query('update public.products set store_id=$2 where id=$1', [foreignProductReview.productIds[0], SECONDARY]);
  await expectError(MAIN, resolveSql, [foreignProductReview.orderId, 'deducted', 'physical_count', 'foreign-product', ''], /بنود الفاتورة/);
  assert.equal(await state(foreignProductReview.orderId), 'unknown');
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [foreignProductReview.orderId])).length, 0);
  pass('empty, unlinked, and cross-store items fail closed without review writes');

  await asUser(MAIN, resolveSql, [reviewFixture.orderId, 'deducted', 'physical_count', 'count-sheet-1', 'verified physical count']);
  assert.equal(await state(reviewFixture.orderId), 'deducted');
  assert.deepEqual(await Promise.all(reviewFixture.productIds.map(stock)), reviewStockBefore);
  reviewLogs = await rows('select * from public.order_stock_review_log where order_id=$1 order by reviewed_at, id', [reviewFixture.orderId]);
  assert.equal(reviewLogs.length, 2);
  assert.equal(reviewLogs[1].review_status, 'resolved');
  assert.equal(reviewLogs[1].previous_state, 'unknown');
  assert.equal(reviewLogs[1].new_state, 'deducted');
  assert.equal(reviewLogs[1].reviewed_by, MAIN);
  // Repeating the exact resolved request is safe and does not append a second
  // resolution or move stock; a different decision remains forbidden.
  await asUser(MAIN, resolveSql, [reviewFixture.orderId, 'deducted', 'physical_count', 'count-sheet-1', 'verified physical count']);
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId])).length, 2);
  assert.deepEqual(await Promise.all(reviewFixture.productIds.map(stock)), reviewStockBefore);
  await expectError(MAIN, resolveSql, [reviewFixture.orderId, 'not_deducted', 'documented_review', 'second-decision', ''], /مسبقاً/);
  assert.equal(await state(reviewFixture.orderId), 'deducted');
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId])).length, 2);
  assert.deepEqual(await Promise.all(reviewFixture.productIds.map(stock)), reviewStockBefore);
  pass('authorized resolution is atomic, audited, and cannot be applied twice');

  // Once provenance is resolved, the existing state machine still performs each
  // stock transition exactly once; reconciliation itself did not move stock.
  const reviewedLifecycle = await makeFixture({ state: 'unknown', quantities: [2, 3] });
  const lifecycleInitial = await Promise.all(reviewedLifecycle.productIds.map(stock));
  await asUser(MAIN, resolveSql, [reviewedLifecycle.orderId, 'deducted', 'physical_count', 'lifecycle-count', '']);
  assert.deepEqual(await Promise.all(reviewedLifecycle.productIds.map(stock)), lifecycleInitial);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'cancelled'::text)`, [reviewedLifecycle.orderId]);
  assert.equal(await state(reviewedLifecycle.orderId), 'restored');
  assert.deepEqual(await Promise.all(reviewedLifecycle.productIds.map(stock)), [lifecycleInitial[0] + 2, lifecycleInitial[1] + 3]);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'cancelled'::text)`, [reviewedLifecycle.orderId]);
  assert.deepEqual(await Promise.all(reviewedLifecycle.productIds.map(stock)), [lifecycleInitial[0] + 2, lifecycleInitial[1] + 3]);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'pending'::text)`, [reviewedLifecycle.orderId]);
  assert.equal(await state(reviewedLifecycle.orderId), 'deducted');
  assert.deepEqual(await Promise.all(reviewedLifecycle.productIds.map(stock)), lifecycleInitial);
  await asUser(MAIN, `select public.update_order_status($1::uuid,'pending'::text)`, [reviewedLifecycle.orderId]);
  assert.deepEqual(await Promise.all(reviewedLifecycle.productIds.map(stock)), lifecycleInitial);
  pass('resolved unknown invoice cannot duplicate later restore or reserve operations');

  // Duplicate product lines remain visible and are never used to recalculate stock.
  const duplicateReview = await makeFixture({ state: 'unknown', quantities: [2, 4] });
  await db.query('update public.order_items set product_id=$2 where order_id=$1 and product_id=$3', [duplicateReview.orderId, duplicateReview.productIds[0], duplicateReview.productIds[1]]);
  const duplicateBefore = await Promise.all(duplicateReview.productIds.map(stock));
  const otherUnknown = await makeFixture({ state: 'unknown', quantities: [1] });
  const otherStock = await stock(otherUnknown.productIds[0]);
  await asUser(MAIN, resolveSql, [duplicateReview.orderId, 'not_deducted', 'documented_review', 'review-document-2', 'duplicate lines reviewed']);
  assert.equal(await state(duplicateReview.orderId), 'not_deducted');
  assert.deepEqual(await Promise.all(duplicateReview.productIds.map(stock)), duplicateBefore);
  assert.equal(await itemCount(duplicateReview.orderId), 2);
  assert.equal(await state(otherUnknown.orderId), 'unknown');
  assert.equal(await stock(otherUnknown.productIds[0]), otherStock);
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [otherUnknown.orderId])).length, 0);
  pass('multi-item and duplicate-product review preserves balances and other invoices');

  // Force a failure after the state update but before the audit insert. The
  // surrounding RPC transaction must roll back both the state and any log row.
  const atomicReview = await makeFixture({ state: 'unknown', quantities: [2] });
  const atomicStock = await stock(atomicReview.productIds[0]);
  await db.query(`
    create or replace function public.fail_unknown_review_test() returns trigger
    language plpgsql as $fn$
    begin
      if new.evidence_ref = 'fail-midway' then
        raise exception 'forced review failure';
      end if;
      return new;
    end;
    $fn$
  `);
  await db.query(`
    create trigger fail_unknown_review_test
    before insert on public.order_stock_review_log
    for each row execute function public.fail_unknown_review_test()
  `);
  await expectError(MAIN, resolveSql, [atomicReview.orderId, 'deducted', 'physical_count', 'fail-midway', ''], /forced review failure/);
  await db.query('drop trigger fail_unknown_review_test on public.order_stock_review_log');
  await db.query('drop function public.fail_unknown_review_test()');
  assert.equal(await state(atomicReview.orderId), 'unknown');
  assert.equal(await stock(atomicReview.productIds[0]), atomicStock);
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [atomicReview.orderId])).length, 0);
  pass('mid-reconciliation failure rolls back state and audit writes completely');

  // Fail before the state write as well: neither the audit row nor a partial
  // provenance decision may survive the failed transaction.
  const atomicStateFailure = await makeFixture({ state: 'unknown', quantities: [2] });
  const atomicStateStock = await stock(atomicStateFailure.productIds[0]);
  await db.query(`
    create or replace function public.fail_unknown_state_update_test() returns trigger
    language plpgsql as $fn$
    begin
      if old.order_id = '${atomicStateFailure.orderId}'::uuid then
        raise exception 'forced state update failure';
      end if;
      return new;
    end;
    $fn$
  `);
  await db.query(`
    create trigger fail_unknown_state_update_test
    before update on public.order_stock_states
    for each row execute function public.fail_unknown_state_update_test()
  `);
  await expectError(
    MAIN,
    resolveSql,
    [atomicStateFailure.orderId, 'deducted', 'physical_count', 'state-failure', ''],
    /forced state update failure/,
  );
  await db.query('drop trigger fail_unknown_state_update_test on public.order_stock_states');
  await db.query('drop function public.fail_unknown_state_update_test()');
  assert.equal(await state(atomicStateFailure.orderId), 'unknown');
  assert.equal(await stock(atomicStateFailure.productIds[0]), atomicStateStock);
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [atomicStateFailure.orderId])).length, 0);
  pass('failure before state update leaves no partial review or stock change');

  // The audit trail is append-only even for the database owner.
  await assert.rejects(
    db.query('update public.order_stock_review_log set note=$1 where order_id=$2', ['changed', reviewFixture.orderId]),
    /لا يمكن تعديله أو حذفه/,
  );
  await assert.rejects(
    db.query('delete from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId]),
    /لا يمكن تعديله أو حذفه/,
  );
  assert.equal((await rows('select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId])).length, 2);
  pass('review history cannot be updated or deleted');

  // API roles cannot use metadata tables or internal helpers, and cannot
  // bypass the RPC with direct order deletes.
  const privileges = (await rows(`
    select
      has_table_privilege('authenticated','public.order_stock_states','SELECT') as state_select,
      has_table_privilege('authenticated','public.order_deletion_log','SELECT') as log_select,
      has_table_privilege('authenticated','public.order_stock_review_log','SELECT') as review_log_select,
      has_function_privilege('authenticated','public.get_order_stock_review(uuid)','EXECUTE') as review_read_execute,
      has_function_privilege('authenticated','public.review_order_stock(uuid,text,text,text,text)','EXECUTE') as review_execute,
      has_function_privilege('authenticated','public.prevent_order_stock_review_log_change()','EXECUTE') as review_guard_execute,
      has_function_privilege('authenticated','public.restore_order_stock(uuid)','EXECUTE') as restore_execute,
      has_function_privilege('authenticated','public.reserve_order_stock(uuid)','EXECUTE') as reserve_execute,
      has_function_privilege('authenticated','public.delete_order(uuid,boolean)','EXECUTE') as delete_execute,
      has_function_privilege('authenticated','public.delete_order(uuid)','EXECUTE') as old_delete_execute,
      has_function_privilege('authenticated','public.delete_customer(uuid,boolean)','EXECUTE') as customer_delete_execute,
      has_function_privilege('authenticated','public.delete_customer(uuid)','EXECUTE') as old_customer_delete_execute,
      has_table_privilege('authenticated','public.orders','DELETE') as order_delete,
      has_table_privilege('authenticated','public.orders','UPDATE') as order_update,
      has_table_privilege('authenticated','public.order_items','DELETE') as item_delete
  `))[0];
  assert.equal(privileges.state_select, false);
  assert.equal(privileges.log_select, false);
  assert.equal(privileges.review_log_select, false);
  assert.equal(privileges.review_read_execute, true);
  assert.equal(privileges.review_execute, true);
  assert.equal(privileges.review_guard_execute, false);
  assert.equal(privileges.restore_execute, false);
  assert.equal(privileges.reserve_execute, false);
  assert.equal(privileges.delete_execute, true);
  assert.equal(privileges.old_delete_execute, false);
  assert.equal(privileges.customer_delete_execute, true);
  assert.equal(privileges.old_customer_delete_execute, false);
  assert.equal(privileges.order_delete, false);
  assert.equal(privileges.order_update, false);
  assert.equal(privileges.item_delete, false);
  pass('RLS and grants keep metadata/internal helpers private and deletes RPC-only');

  // Prove the deny-API policy itself, not merely missing table grants. Grant
  // DML only inside this disposable database, verify API rows stay invisible
  // and writes are rejected/no-op, then restore the least-privilege grants.
  await db.query('grant select, insert, update, delete on public.order_stock_review_log to authenticated');
  try {
    const apiVisible = await asUser(MAIN, 'select * from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId]);
    assert.equal(apiVisible.rows.length, 0);
    await expectError(
      MAIN,
      `insert into public.order_stock_review_log
        (order_id,order_number,store_id,reviewed_by,review_status,decision,previous_state,new_state)
       values ($1,$2,$3,$4,'pending','keep_unknown','unknown','unknown')`,
      [reviewFixture.orderId, reviewOrderNumber, MAIN, MAIN],
      /row-level security/,
    );
    await asUser(MAIN, 'update public.order_stock_review_log set note=$1 where order_id=$2', ['api-change', reviewFixture.orderId]);
    await asUser(MAIN, 'delete from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId]);
    const afterApiWrites = await rows('select note from public.order_stock_review_log where order_id=$1', [reviewFixture.orderId]);
    assert.equal(afterApiWrites.length, 2);
    assert(afterApiWrites.every((row) => row.note !== 'api-change'));
  } finally {
    await db.query('revoke all on public.order_stock_review_log from authenticated');
  }
  pass('deny-API RLS blocks select/insert/update/delete even with temporary grants');

  // Store-wide numeral preference: legacy rows default to Arabic, only the
  // active main account can change it, and invalid/secondary writes fail closed.
  const initialDigitStyle = (await rows(
    'select digit_style from public.profiles where id=$1', [MAIN],
  ))[0].digit_style;
  assert.equal(initialDigitStyle, 'arabic');
  const secondaryDigitStyle = (await rows(
    'select digit_style from public.profiles where id=$1', [SECONDARY_VIEW_ORDERS],
  ))[0].digit_style;
  assert.equal(secondaryDigitStyle, 'arabic');
  await asUser(MAIN, 'select public.set_digit_style($1::text)', ['latin']);
  assert.equal((await rows(
    'select digit_style from public.profiles where id=$1', [MAIN],
  ))[0].digit_style, 'latin');
  await expectError(
    SECONDARY_VIEW_ORDERS,
    'select public.set_digit_style($1::text)',
    ['arabic'],
    /الحساب الرئيسي/,
  );
  await expectError(
    MAIN,
    'select public.set_digit_style($1::text)',
    ['fullwidth'],
    /نمط الأرقام غير صالح/,
  );
  await expectAnonError(
    'select public.set_digit_style($1::text)',
    ['arabic'],
    /permission denied/,
  );
  assert.equal((await rows(
    'select digit_style from public.profiles where id=$1', [MAIN],
  ))[0].digit_style, 'latin');
  // The deny-update RLS policy filters this direct write to zero rows. It must
  // not become a second client path around the main-account RPC.
  await asUser(
    MAIN,
    'update public.profiles set digit_style=$1 where id=$2',
    ['arabic', MAIN],
  );
  assert.equal((await rows(
    'select digit_style from public.profiles where id=$1', [MAIN],
  ))[0].digit_style, 'latin');
  const digitStylePrivileges = (await rows(`
    select
      has_function_privilege('authenticated','public.set_digit_style(text)','EXECUTE') as authenticated_execute,
      has_function_privilege('anon','public.set_digit_style(text)','EXECUTE') as anon_execute
  `))[0];
  assert.equal(digitStylePrivileges.authenticated_execute, true);
  assert.equal(digitStylePrivileges.anon_execute, false);
  pass('store-wide digit style defaults, RPC authorization, RLS, and privileges');

  // Full access: the trigger expands a lone can_full_access key (insert and
  // update paths) to every permission in the stored profile.
  const fullPermissions = (await rows(
    'select permissions from public.profiles where id=$1',
    [SECONDARY_FULL_ACCESS],
  ))[0].permissions;
  for (const key of [
    'can_create_order', 'can_view_products', 'can_manage_products',
    'can_view_customers', 'can_view_stats', 'can_view_orders',
    'can_edit_customers', 'can_delete_customers', 'can_edit_orders',
    'can_delete_orders', 'can_full_access',
  ]) {
    assert.equal(fullPermissions[key], true, `full access must grant ${key}`);
  }
  await db.query(
    'update public.profiles set permissions=$2::jsonb where id=$1',
    [SECONDARY_FULL_UPDATE, JSON.stringify({ can_full_access: true })],
  );
  const updatedFullPermissions = (await rows(
    'select permissions from public.profiles where id=$1',
    [SECONDARY_FULL_UPDATE],
  ))[0].permissions;
  assert.equal(updatedFullPermissions.can_delete_orders, true);
  assert.equal(updatedFullPermissions.can_manage_products, true);
  pass('full-access permission expands to every key on insert and update');

  // Edit-only and delete-only secondaries can do exactly one of the two.
  const editOnly = await makeFixture({ quantities: [2] });
  const editOnlyStockBefore = await stock(editOnly.productIds[0]);
  await asUser(
    SECONDARY_EDIT_ORDERS,
    `select public.update_order($1::uuid,$2::text,''::text,''::text,''::text,$3::jsonb,null::uuid)`,
    [editOnly.orderId, editOnly.customerName, JSON.stringify([{ product_id: editOnly.productIds[0], quantity: 1 }])],
  );
  assert.equal(await stock(editOnly.productIds[0]), editOnlyStockBefore + 1);
  await expectError(
    SECONDARY_EDIT_ORDERS,
    'select public.delete_order($1::uuid,false::boolean)',
    [editOnly.orderId],
    /صلاحية حذف/,
  );
  pass('secondary with edit permission can update but not delete invoices');

  const deleteOnly = await makeFixture({ quantities: [1] });
  await expectError(
    SECONDARY_DELETE_ONLY,
    `select public.update_order($1::uuid,$2::text,''::text,''::text,''::text,$3::jsonb,null::uuid)`,
    [deleteOnly.orderId, deleteOnly.customerName, JSON.stringify([{ product_id: deleteOnly.productIds[0], quantity: 1 }])],
    /صلاحية تعديل/,
  );
  await asUser(SECONDARY_DELETE_ONLY, 'select public.delete_order($1::uuid,false::boolean)', [deleteOnly.orderId]);
  assert.equal(await orderStatus(deleteOnly.orderId), undefined);
  pass('secondary with delete permission can delete but not update invoices');

  // Full access also receives the operational main-only abilities, while a
  // plain secondary keeps being denied and nothing changes on failure.
  const fullFixture = await makeFixture({ quantities: [2] });
  await asUser(
    SECONDARY_FULL_ACCESS,
    `select public.update_order($1::uuid,$2::text,''::text,''::text,''::text,$3::jsonb,null::uuid)`,
    [fullFixture.orderId, fullFixture.customerName, JSON.stringify([{ product_id: fullFixture.productIds[0], quantity: 1 }])],
  );
  await asUser(SECONDARY_FULL_ACCESS, `select public.update_order_status($1::uuid,'confirmed'::text)`, [fullFixture.orderId]);
  assert.equal(await orderStatus(fullFixture.orderId), 'confirmed');
  await expectError(
    SECONDARY_VIEW_ORDERS,
    `select public.update_order_status($1::uuid,'pending'::text)`,
    [fullFixture.orderId],
    /الحساب الرئيسي/,
  );
  await asUser(SECONDARY_FULL_ACCESS, 'select public.delete_order($1::uuid,false::boolean)', [fullFixture.orderId]);
  assert.equal(await orderStatus(fullFixture.orderId), undefined);
  pass('full-access secondary can update, change status, and delete invoices');

  // Store display preferences live on the main row: a full-access secondary
  // changes the main profile's values, a plain secondary changes nothing.
  await expectError(
    SECONDARY_VIEW_ORDERS,
    'select public.set_prices_enabled(true::boolean)',
    [],
    /الحساب الرئيسي/,
  );
  await asUser(SECONDARY_FULL_ACCESS, 'select public.set_prices_enabled(false::boolean)');
  assert.equal(
    (await rows('select prices_enabled from public.profiles where id=$1', [MAIN]))[0].prices_enabled,
    false,
  );
  await asUser(SECONDARY_FULL_ACCESS, `select public.set_digit_style('arabic'::text)`);
  assert.equal(
    (await rows('select digit_style from public.profiles where id=$1', [MAIN]))[0].digit_style,
    'arabic',
  );
  await asUser(MAIN, 'select public.set_prices_enabled(true::boolean)');
  pass('full-access secondary manages store display preferences on the main profile');

  // Product images: the column round-trips a public URL and the sane-check
  // constraint rejects anything that is not an https URL.
  const imageProduct = id();
  const imageUrl = 'https://example.supabase.co/storage/v1/object/public/product-images/x/y.jpg';
  await db.query(
    'insert into public.products(id,name,price,stock,store_id,created_by,image_url) values($1,$2,1,5,$3,$4,$5)',
    [imageProduct, 'image-product', MAIN, MAIN, imageUrl],
  );
  assert.equal(
    (await rows('select image_url from public.products where id=$1', [imageProduct]))[0].image_url,
    imageUrl,
  );
  await expectError(
    MAIN,
    'insert into public.products(id,name,price,stock,store_id,created_by,image_url) values($1,$2,1,5,$3,$4,$5)',
    [id(), 'bad-image-product', MAIN, MAIN, 'http://example.invalid/not-https.jpg'],
    /products_image_url_sane/,
  );
  pass('product image_url stores public URLs and rejects non-https values');

  fs.writeFileSync('/tmp/representative-invoice-stock-results.json', JSON.stringify(results, null, 2));
  console.log(`ALL ${results.length} INVOICE STOCK TESTS PASSED`);
  await db.close();
}

main().catch(async (error) => {
  console.error(error);
  if (db) await db.close();
  process.exit(1);
});
