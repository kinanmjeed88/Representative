-- Store preferences and a non-sensitive signup availability check.
-- This migration is additive: it does not reassign or delete business data.

alter table public.profiles
  add column if not exists prices_enabled boolean not null default true;

-- Only a boolean is exposed to signed-out users. No profile, email, or other
-- personal data is returned. The unique index and Auth trigger remain the
-- final enforcement even if a client races this availability check.
create or replace function public.main_account_exists()
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $function$
  select exists (
    select 1 from public.profiles where role = 'main'
  );
$function$;

revoke all on function public.main_account_exists() from public, anon;
grant execute on function public.main_account_exists() to anon, authenticated;

-- Profile updates remain denied to authenticated users through RLS. This
-- narrowly scoped RPC is the only client path for changing this preference,
-- and it is restricted to the active global main account.
create or replace function public.set_prices_enabled(p_enabled boolean)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
begin
  if auth.uid() is null or not public.current_is_main() then
    raise exception 'فقط الحساب الرئيسي يمكن تغيير إعداد الأسعار' using errcode = '42501';
  end if;

  update public.profiles
  set prices_enabled = p_enabled, updated_at = now()
  where id = auth.uid();

  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
end;
$function$;

revoke all on function public.set_prices_enabled(boolean) from public, anon;
grant execute on function public.set_prices_enabled(boolean) to authenticated;
