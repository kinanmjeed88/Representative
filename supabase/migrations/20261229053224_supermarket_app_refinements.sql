alter table public.profiles alter column id set default gen_random_uuid();
alter table public.profiles add column if not exists pin text;
alter table public.profiles add column if not exists updated_at timestamptz not null default now();

alter table public.notifications add column if not exists type text not null default 'order';

create index if not exists idx_order_items_product_name on public.order_items (product_name);
create index if not exists idx_orders_created_at on public.orders (created_at desc);
create index if not exists idx_notifications_user_read on public.notifications (user_id, is_read, created_at desc);
create index if not exists idx_customers_name on public.customers (name);

create or replace function public.set_updated_at() returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists trg_profiles_updated_at on public.profiles;
create trigger trg_profiles_updated_at before update on public.profiles for each row execute function public.set_updated_at();
