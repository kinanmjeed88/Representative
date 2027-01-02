-- Store-wide presentation preference for invoice and application digits.
-- Numeric columns and API payloads remain unchanged; this is display metadata.
-- The single global main profile owns the setting, matching prices_enabled.

alter table public.profiles
  add column if not exists digit_style text not null default 'arabic';

-- Preserve valid existing values if this additive migration is retried after
-- a partial deployment, while giving legacy rows the requested Arabic default.
update public.profiles
set digit_style = 'arabic'
where digit_style is null;

alter table public.profiles
  alter column digit_style set default 'arabic',
  alter column digit_style set not null;

do $migration$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_digit_style_check'
  ) then
    alter table public.profiles
      add constraint profiles_digit_style_check
      check (digit_style in ('arabic', 'latin'));
  end if;
end
$migration$;

-- Profile writes from authenticated clients remain denied by RLS. This narrow
-- security-definer RPC is the only client path for changing the store-wide
-- presentation preference and is restricted to the active global main account.
create or replace function public.set_digit_style(p_style text)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_style text := btrim(coalesce(p_style, ''));
begin
  if auth.uid() is null or not public.current_is_main() then
    raise exception 'فقط الحساب الرئيسي يمكن تغيير نمط الأرقام' using errcode = '42501';
  end if;
  if v_style not in ('arabic', 'latin') then
    raise exception 'نمط الأرقام غير صالح' using errcode = '22023';
  end if;

  update public.profiles
  set digit_style = v_style, updated_at = now()
  where id = auth.uid() and role = 'main';

  if not found then
    raise exception 'الملف الشخصي غير موجود' using errcode = '42501';
  end if;
end;
$function$;

revoke all on function public.set_digit_style(text) from public, anon;
grant execute on function public.set_digit_style(text) to authenticated;
