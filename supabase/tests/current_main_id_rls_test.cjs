const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { PGlite } = require('@electric-sql/pglite');

const ids = {
  activeParent: '10000000-0000-0000-0000-000000000001',
  inactiveParent: '10000000-0000-0000-0000-000000000002',
  deletedParent: '10000000-0000-0000-0000-000000000003',
  activeSecondary: '10000000-0000-0000-0000-000000000004',
  inactiveParentSecondary: '10000000-0000-0000-0000-000000000005',
  deletedParentSecondary: '10000000-0000-0000-0000-000000000006',
  noPermissionSecondary: '10000000-0000-0000-0000-000000000007',
  inactiveSecondary: '10000000-0000-0000-0000-000000000008',
  otherMain: '10000000-0000-0000-0000-000000000009',
};
const customerIds = {
  active: '20000000-0000-0000-0000-000000000001',
  inactive: '20000000-0000-0000-0000-000000000002',
  deleted: '20000000-0000-0000-0000-000000000003',
  other: '20000000-0000-0000-0000-000000000004',
};

async function main() {
  const db = new PGlite();
  await db.waitReady;
  await db.exec(`
    create role authenticated nologin;
    create schema auth;
    create function auth.uid() returns uuid language sql stable as $uid$
      select nullif(current_setting('app.uid', true), '')::uuid
    $uid$;

    create table public.profiles (
      id uuid primary key,
      email text not null default '',
      display_name text not null default '',
      role text not null,
      parent_id uuid,
      is_active boolean not null default true,
      deleted_at timestamptz,
      permissions jsonb not null default '{}'::jsonb
    );
    create table public.customers (
      id uuid primary key,
      store_id uuid,
      name text not null,
      created_by uuid
    );
    alter table public.profiles enable row level security;
    alter table public.customers enable row level security;
    grant select, insert, update, delete on public.profiles to authenticated;
    grant select, insert, update, delete on public.customers to authenticated;
    grant execute on function auth.uid() to authenticated;

    create or replace function public.current_main_id()
    returns uuid language sql stable security definer
    set search_path = public, pg_temp as $fn$
      select case when p.role = 'main' then p.id else p.parent_id end
      from public.profiles p
      where p.id = auth.uid() and p.is_active = true and p.deleted_at is null
      limit 1;
    $fn$;
    create or replace function public.current_is_main()
    returns boolean language sql stable security definer
    set search_path = public, pg_temp as $fn$
      select coalesce((select p.role = 'main' from public.profiles p
        where p.id = auth.uid() and p.is_active = true and p.deleted_at is null
        limit 1), false);
    $fn$;
    create or replace function public.current_has_permission(p_permission text)
    returns boolean language sql stable security definer
    set search_path = public, pg_temp as $fn$
      select case when p.role = 'main' then true
        else coalesce((p.permissions ->> p_permission)::boolean, false) end
      from public.profiles p
      where p.id = auth.uid() and p.is_active = true and p.deleted_at is null
      limit 1;
    $fn$;
    grant execute on function public.current_main_id() to authenticated;
    grant execute on function public.current_is_main() to authenticated;
    grant execute on function public.current_has_permission(text) to authenticated;

    create policy profiles_select on public.profiles for select to authenticated using (
      id = auth.uid()
      or (public.current_is_main() and parent_id = auth.uid() and deleted_at is null)
      or (role = 'main' and id = public.current_main_id())
    );
    create policy profiles_deny_insert on public.profiles for insert to authenticated with check (false);
    create policy profiles_deny_update on public.profiles for update to authenticated using (false) with check (false);
    create policy profiles_deny_delete on public.profiles for delete to authenticated using (false);

    create policy customers_select on public.customers for select to authenticated using (
      store_id = public.current_main_id() and (
        public.current_is_main()
        or public.current_has_permission('can_view_customers')
        or public.current_has_permission('can_create_order')
        or public.current_has_permission('can_edit_customers')
        or public.current_has_permission('can_delete_customers')
        or public.current_has_permission('can_edit_orders')
      )
    );
    create policy customers_insert on public.customers for insert to authenticated with check (
      store_id = public.current_main_id() and created_by = auth.uid()
      and (public.current_is_main() or public.current_has_permission('can_create_order'))
    );
    create policy customers_update on public.customers for update to authenticated using (
      store_id = public.current_main_id()
      and (public.current_is_main() or public.current_has_permission('can_edit_customers'))
    ) with check (
      store_id = public.current_main_id()
      and (public.current_is_main() or public.current_has_permission('can_edit_customers'))
    );
    create policy customers_delete on public.customers for delete to authenticated using (false);
  `);

  const profileRows = [
    [ids.activeParent, 'active-parent', 'main', null, true, null, '{}'],
    [ids.inactiveParent, 'inactive-parent', 'main', null, false, null, '{}'],
    [ids.deletedParent, 'deleted-parent', 'main', null, true, '2026-01-01', '{}'],
    [ids.activeSecondary, 'active-secondary', 'secondary', ids.activeParent, true, null, '{"can_view_customers":true}'],
    [ids.inactiveParentSecondary, 'inactive-parent-secondary', 'secondary', ids.inactiveParent, true, null, '{"can_view_customers":true}'],
    [ids.deletedParentSecondary, 'deleted-parent-secondary', 'secondary', ids.deletedParent, true, null, '{"can_view_customers":true}'],
    [ids.noPermissionSecondary, 'no-permission-secondary', 'secondary', ids.activeParent, true, null, '{}'],
    [ids.inactiveSecondary, 'inactive-secondary', 'secondary', ids.activeParent, false, null, '{"can_view_customers":true}'],
    [ids.otherMain, 'other-main', 'main', null, true, null, '{}'],
  ];
  for (const [id, name, role, parent, active, deleted, permissions] of profileRows) {
    await db.query(
      'insert into public.profiles(id,email,display_name,role,parent_id,is_active,deleted_at,permissions) values ($1,$2,$3,$4,$5,$6,$7,$8::jsonb)',
      [id, `${name}@example.test`, name, role, parent, active, deleted, permissions],
    );
  }
  for (const [id, store] of [
    [customerIds.active, ids.activeParent],
    [customerIds.inactive, ids.inactiveParent],
    [customerIds.deleted, ids.deletedParent],
    [customerIds.other, ids.otherMain],
  ]) {
    await db.query('insert into public.customers(id,store_id,name) values ($1,$2,$3)', [id, store, id]);
  }

  async function asUser(uid, sql) {
    await db.exec('begin');
    try {
      await db.query("select set_config('app.uid', $1, true)", [uid]);
      await db.exec('set role authenticated');
      return (await db.query(sql)).rows;
    } finally {
      await db.exec('rollback; reset role;');
    }
  }
  async function snapshot(uid) {
    return {
      currentMainId: (await asUser(uid, 'select public.current_main_id() as id'))[0]?.id ?? null,
      profiles: (await asUser(uid, 'select id, role, is_active, deleted_at is not null as deleted from public.profiles order by id')).map((r) => r.id),
      customers: (await asUser(uid, 'select id, store_id from public.customers order by id')).map((r) => r.id),
    };
  }

  const current = {
    activeParent: await snapshot(ids.activeSecondary),
    inactiveParent: await snapshot(ids.inactiveParentSecondary),
    deletedParent: await snapshot(ids.deletedParentSecondary),
    noPermission: await snapshot(ids.noPermissionSecondary),
    inactiveCaller: await snapshot(ids.inactiveSecondary),
  };

  // These assertions document the actual vulnerable behavior before any fix.
  assert.equal(current.activeParent.currentMainId, ids.activeParent);
  assert.deepEqual(current.activeParent.customers, [customerIds.active]);
  assert.equal(current.inactiveParent.currentMainId, ids.inactiveParent);
  assert(current.inactiveParent.profiles.includes(ids.inactiveParent));
  assert.deepEqual(current.inactiveParent.customers, [customerIds.inactive]);
  assert.equal(current.deletedParent.currentMainId, ids.deletedParent);
  assert(current.deletedParent.profiles.includes(ids.deletedParent));
  assert.deepEqual(current.deletedParent.customers, [customerIds.deleted]);
  assert.deepEqual(current.noPermission.customers, []);

  // Apply only the migration under test. The existing profiles_select policy
  // is intentionally unchanged so this verifies the smallest safe fix.
  const migrationPath = path.resolve(
    __dirname,
    '../migrations/20261230161533_20261230110158_secure_parent_profile.sql',
  );
  await db.exec(fs.readFileSync(migrationPath, 'utf8'));

  const fixed = {
    activeParent: await snapshot(ids.activeSecondary),
    inactiveParent: await snapshot(ids.inactiveParentSecondary),
    deletedParent: await snapshot(ids.deletedParentSecondary),
    noPermission: await snapshot(ids.noPermissionSecondary),
    inactiveCaller: await snapshot(ids.inactiveSecondary),
  };
  assert.equal(fixed.activeParent.currentMainId, ids.activeParent);
  assert.deepEqual(fixed.activeParent.customers, [customerIds.active]);
  assert(fixed.activeParent.profiles.includes(ids.activeParent));
  assert.equal(fixed.inactiveParent.currentMainId, null);
  assert(!fixed.inactiveParent.profiles.includes(ids.inactiveParent));
  assert.deepEqual(fixed.inactiveParent.customers, []);
  assert.equal(fixed.deletedParent.currentMainId, null);
  assert(!fixed.deletedParent.profiles.includes(ids.deletedParent));
  assert.deepEqual(fixed.deletedParent.customers, []);
  assert.deepEqual(fixed.noPermission.customers, []);
  assert(!fixed.noPermission.customers.includes(customerIds.other));

  const result = { current, fixed, assertions: 'passed' };
  fs.writeFileSync('/tmp/representative-current-main-id-results.json', JSON.stringify(result, null, 2));
  console.log(JSON.stringify(result, null, 2));
  await db.close();
}

main().catch((error) => { console.error(error); process.exitCode = 1; });
