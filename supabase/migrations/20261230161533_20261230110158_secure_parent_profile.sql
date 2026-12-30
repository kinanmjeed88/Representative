-- A secondary account may resolve its store only through an active,
-- non-deleted main parent. This also makes profiles_select fail closed for
-- an inactive/deleted parent without changing the policy itself.
create or replace function public.current_main_id()
returns uuid
language sql stable security definer
set search_path = public, pg_temp
as $function$
  select case
    when p.role = 'main' then p.id
    when p.role = 'secondary'
         and parent_profile.role = 'main'
         and parent_profile.is_active = true
         and parent_profile.deleted_at is null then parent_profile.id
    else null
  end
  from public.profiles p
  left join public.profiles parent_profile
    on parent_profile.id = p.parent_id
  where p.id = auth.uid()
    and p.is_active = true
    and p.deleted_at is null
  limit 1;
$function$;
