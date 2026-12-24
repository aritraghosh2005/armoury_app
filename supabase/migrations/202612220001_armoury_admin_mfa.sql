-- Enforce authenticator verification in the shared server-side actor guard.
create or replace function private.armoury_actor(p_device_id uuid, p_write boolean default false)
returns table(user_id uuid, email text, display_name text, role text, device_name text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile public.armoury_users%rowtype;
  registered_device public.armoury_devices%rowtype;
begin
  if auth.uid() is null then raise exception using errcode = '42501', message = 'sign_in_required'; end if;
  select * into profile from public.armoury_users u where u.user_id = auth.uid() for no key update;
  if not found then raise exception using errcode = '42501', message = 'account_pending'; end if;
  if profile.account_status = 'pending' then raise exception using errcode = '42501', message = 'account_pending'; end if;
  if profile.account_status <> 'active' then raise exception using errcode = '42501', message = 'account_disabled'; end if;
  if not exists (
    select 1 from auth.users au
    where au.id = profile.user_id and au.email_confirmed_at is not null
      and lower(au.email) = profile.email
  ) then raise exception using errcode = '42501', message = 'email_confirmation_required'; end if;
  if profile.role = 'super_admin' and not exists (
    select 1 from private.bootstrap_admin_allowlist a where a.email = profile.email
  ) then raise exception using errcode = '42501', message = 'admin_required'; end if;
  -- Device registration and access discovery remain available before MFA.
  -- Require AAL2 on the server for admin operations, including admin reads.
  if profile.role in ('admin', 'super_admin')
    and ((auth.jwt() ->> 'aal') is distinct from 'aal2'
         or not coalesce(auth.jwt() -> 'amr' @> '[{"method":"password"},{"method":"totp"}]'::jsonb, false)) then
    raise exception using errcode = '42501', message = 'admin_mfa_required';
  end if;
  if p_write is not false and profile.role not in ('admin', 'super_admin') then
    raise exception using errcode = '42501', message = 'read_only';
  end if;
  select * into registered_device from public.armoury_devices d
    where d.device_id = p_device_id and d.user_id = auth.uid() and not d.revoked for no key update;
  if not found then raise exception using errcode = '42501', message = 'device_not_registered'; end if;
  update public.armoury_devices set last_seen_at = now() where device_id = p_device_id;
  update public.armoury_users set last_seen_at = now() where public.armoury_users.user_id = auth.uid();
  return query select profile.user_id, profile.email, profile.display_name,
                      profile.role, registered_device.device_name;
end;
$$;
