create extension if not exists pgcrypto;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  display_name text,
  role text not null check (role in ('main','secondary')),
  parent_id uuid references public.profiles(id) on delete cascade,
  is_active boolean not null default true,
  permissions jsonb not null default '{"can_create_order":true,"can_view_products":true,"can_manage_products":false,"can_view_customers":true,"can_view_stats":false,"can_view_orders":true}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category text default '',
  price numeric(12,2) not null default 0,
  unit text default 'قطعة',
  stock int not null default 0,
  is_active boolean not null default true,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text default '',
  location text default '',
  notes text default '',
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number bigint generated always as identity,
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text not null,
  customer_phone text default '',
  customer_location text default '',
  created_by uuid references public.profiles(id),
  status text not null default 'pending' check (status in ('pending','confirmed','delivered','cancelled')),
  total numeric(12,2) not null default 0,
  notes text default '',
  created_at timestamptz not null default now()
);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  quantity int not null check (quantity > 0),
  unit_price numeric(12,2) not null default 0,
  subtotal numeric(12,2) not null default 0
);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  order_id uuid references public.orders(id) on delete cascade,
  title text not null,
  body text default '',
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

create index idx_profiles_parent on public.profiles(parent_id);
create index idx_orders_created on public.orders(created_at desc);
create index idx_orders_customer on public.orders(customer_id);
create index idx_orders_created_by on public.orders(created_by);
create index idx_order_items_order on public.order_items(order_id);
create index idx_notifications_user on public.notifications(user_id, is_read);
create index idx_customers_name on public.customers(name);
create index idx_products_active on public.products(is_active);

alter table public.profiles enable row level security;
alter table public.products enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.notifications enable row level security;

create policy profiles_auth_all on public.profiles for all to authenticated using (true) with check (true);
create policy products_auth_all on public.products for all to authenticated using (true) with check (true);
create policy customers_auth_all on public.customers for all to authenticated using (true) with check (true);
create policy orders_auth_all on public.orders for all to authenticated using (true) with check (true);
create policy order_items_auth_all on public.order_items for all to authenticated using (true) with check (true);
create policy notifications_auth_all on public.notifications for all to authenticated using (true) with check (true);

insert into public.products (name, category, price, unit, stock) values
('أرز بسمتي 5 كغ','مواد غذائية',18.00,'كيس',50),
('زيت نباتي 5 لتر','مواد غذائية',12.50,'قنينة',40),
('سكر أبيض 1 كغ','مواد غذائية',1.25,'كيس',100),
('طحين قمح 1 كغ','مواد غذائية',1.00,'كيس',100),
('حليب طازج 1 لتر','ألبان',2.00,'علبة',60),
('بيض مائدة 30 بيضة','ألبان',4.50,'طبق',30),
('خبز عربي 500 غ','مخبوزات',1.00,'ربطة',80),
('دجاج كامل 1 كغ','لحوم',6.50,'كغ',25),
('لحم بقري 1 كغ','لحوم',14.00,'كغ',15),
('طماطم 1 كغ','خضروات',1.50,'كغ',70),
('بطاطس 1 كغ','خضروات',1.00,'كغ',70),
('بصل 1 كغ','خضروات',0.75,'كغ',70),
('ماء معدني 1.5 لتر','مشروبات',0.50,'قنينة',200),
('عصير برتقال 1 لتر','مشروبات',2.25,'علبة',45),
('شاي أسود 250 غ','مواد غذائية',3.00,'علبة',35),
('قهوة مطحونة 250 غ','مواد غذائية',5.50,'علبة',30),
('معجون طماطم 400 غ','مواد غذائية',1.75,'علبة',50),
('صابون غسيل 200 غ','منظفات',1.00,'قطعة',90),
('سائل غسيل أطباق 500 مل','منظفات',2.00,'قنينة',60),
('أكياس نايلون','منظفات',0.25,'ربطة',150);
