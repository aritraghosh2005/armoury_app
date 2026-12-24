-- Armoury role cutover. Existing editors become read-only, never admins.
-- Preserve existing profiles, approvals, devices, inventory, and audit records.
alter table public.armoury_users drop constraint armoury_users_role_check;
update public.armoury_users set role = 'viewer' where role in ('editor', 'admin');
alter table public.armoury_users add constraint armoury_users_role_check
  check (role in ('viewer', 'admin', 'super_admin'));

delete from private.bootstrap_admin_allowlist where email <> 'aritraghosh.ag2005@gmail.com';
insert into private.bootstrap_admin_allowlist(email)
values ('aritraghosh.ag2005@gmail.com') on conflict do nothing;

update public.armoury_users p
set role = 'super_admin', account_status = 'active',
    approved_at = coalesce(p.approved_at, now()),
    approved_by = coalesce(p.approved_by, p.user_id)
from auth.users a
where p.user_id = a.id and a.email_confirmed_at is not null
  and p.email = lower(a.email) and p.email = 'aritraghosh.ag2005@gmail.com';

create unique index armoury_single_super_admin
  on public.armoury_users(role) where role = 'super_admin';

-- No client may directly read the access audit; the device-scoped RPC is the boundary.
drop policy if exists armoury_access_audit_admin_read on public.armoury_access_audit_log;
revoke all on public.armoury_access_audit_log from public, anon, authenticated;


create or replace function private.sync_auth_user_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  normalized_email text := lower(coalesce(new.email, ''));
  is_bootstrap_admin boolean;
begin
  is_bootstrap_admin := new.email_confirmed_at is not null and exists (
    select 1 from private.bootstrap_admin_allowlist a where a.email = normalized_email
  );

  insert into public.armoury_users(user_id, email, display_name, account_status, role,
                                   approved_at, approved_by)
  values (
    new.id,
    normalized_email,
    coalesce(new.raw_user_meta_data ->> 'full_name', new.raw_user_meta_data ->> 'name', ''),
    case when is_bootstrap_admin then 'active' else 'pending' end,
    case when is_bootstrap_admin then 'super_admin' else 'viewer' end,
    case when is_bootstrap_admin then now() end,
    case when is_bootstrap_admin then new.id end
  )
  on conflict (user_id) do update set
    email = excluded.email,
    display_name = case when excluded.display_name = '' then public.armoury_users.display_name
                        else excluded.display_name end,
    account_status = case when is_bootstrap_admin then 'active'
                          when public.armoury_users.role = 'super_admin'
                            or (public.armoury_users.email is distinct from excluded.email
                                and public.armoury_users.role = 'admin') then 'pending'
                          else public.armoury_users.account_status end,
    role = case when is_bootstrap_admin then 'super_admin'
                when public.armoury_users.role = 'super_admin' then 'viewer'
                when public.armoury_users.email is distinct from excluded.email
                  and public.armoury_users.role = 'admin' then 'viewer'
                else public.armoury_users.role end,
    approved_at = case when is_bootstrap_admin then coalesce(public.armoury_users.approved_at, now())
                       else public.armoury_users.approved_at end,
    approved_by = case when is_bootstrap_admin then coalesce(public.armoury_users.approved_by, new.id)
                       else public.armoury_users.approved_by end;

  return new;
end;
$$;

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

create or replace function public.armoury_register_device(
  p_device_id uuid, p_device_name text, p_platform text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  u public.armoury_users%rowtype;
  existing_user uuid;
begin
  if auth.uid() is null then raise exception using errcode = '42501', message = 'sign_in_required'; end if;
  select * into u from public.armoury_users where user_id = auth.uid() for no key update;
  if not found then raise exception using errcode = '42501', message = 'account_pending'; end if;
  if not exists (
    select 1 from auth.users au where au.id = u.user_id
      and au.email_confirmed_at is not null and lower(au.email) = u.email
  ) then raise exception using errcode = '42501', message = 'email_confirmation_required'; end if;
  insert into public.armoury_devices(device_id, user_id, device_name, platform)
  values (p_device_id, auth.uid(), left(coalesce(p_device_name, 'Armoury device'), 120), left(coalesce(p_platform, 'unknown'), 40))
  on conflict (device_id) do update set device_name = excluded.device_name,
    platform = excluded.platform, last_seen_at = now()
  where public.armoury_devices.user_id = excluded.user_id
    and not public.armoury_devices.revoked
  returning user_id into existing_user;
  if existing_user is null then
    raise exception using errcode = '42501', message = 'device_not_registered';
  end if;
  update public.armoury_users set last_seen_at = now() where user_id = auth.uid();
  return jsonb_build_object('registered', true, 'email', u.email,
    'displayName', u.display_name, 'status', u.account_status, 'role', u.role);
end;
$$;

create or replace function public.armoury_admin_list_users(p_device_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare actor record;
begin
  select * into actor from private.armoury_actor(p_device_id, false);
  if actor.role not in ('admin', 'super_admin') then
    raise exception using errcode = '42501', message = 'admin_required';
  end if;
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(jsonb_build_object(
      'userId', u.user_id, 'email', u.email, 'displayName', u.display_name,
      'emailConfirmed', au.email_confirmed_at is not null, 'status', u.account_status, 'role', u.role, 'createdAt', u.created_at,
      'lastSeenAt', u.last_seen_at,
      'devices', coalesce((select jsonb_agg(jsonb_build_object('name', d.device_name,
        'platform', d.platform, 'lastSeenAt', d.last_seen_at) order by d.last_seen_at desc)
        from public.armoury_devices d where d.user_id = u.user_id and not d.revoked), '[]'::jsonb)
    ) order by (u.account_status = 'pending') desc, u.created_at desc)
    from public.armoury_users u join auth.users au on au.id = u.user_id
  ), '[]'::jsonb));
end;
$$;

create or replace function public.armoury_admin_set_user(
  p_device_id uuid, p_target_id uuid, p_status text, p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor record;
  target public.armoury_users%rowtype;
  before_state jsonb;
  after_state jsonb;
  action_name text;
begin
  select * into actor from private.armoury_actor(p_device_id, false);
  if actor.role not in ('admin', 'super_admin') then
    raise exception using errcode = '42501', message = 'admin_required';
  end if;
  if p_status is null or p_status not in ('active', 'disabled')
      or p_role is null or p_role not in ('viewer', 'admin') then
    raise exception using errcode = '22023', message = 'invalid_access_assignment';
  end if;
  -- Reject peer/owner targets before locking them. Recheck after the lock so
  -- a simultaneous promotion cannot turn an allowed mutation into a peer edit.
  if actor.role = 'admin' and (p_role = 'admin' or exists (
    select 1 from public.armoury_users u where u.user_id = p_target_id and u.role <> 'viewer'
  )) then raise exception using errcode = '42501', message = 'super_admin_required'; end if;
  select * into target from public.armoury_users where user_id = p_target_id for no key update;
  if not found then raise exception using errcode = 'P0002', message = 'user_not_found'; end if;
  if target.role = 'super_admin' or exists (
    select 1 from private.bootstrap_admin_allowlist a where a.email = target.email
  ) then raise exception using errcode = '42501', message = 'super_admin_is_fixed'; end if;
  if actor.role = 'admin' and target.role <> 'viewer' then
    raise exception using errcode = '42501', message = 'super_admin_required';
  end if;
  if p_status = 'active' and not exists (
    select 1 from auth.users au where au.id = target.user_id
      and au.email_confirmed_at is not null and lower(au.email) = target.email
  ) then raise exception using errcode = '42501', message = 'email_confirmation_required'; end if;
  if target.account_status = 'pending' and p_role <> 'viewer' then
    raise exception using errcode = '22023', message = 'approve_before_promotion';
  end if;
  if target.account_status = p_status and target.role = p_role then
    return jsonb_build_object('updated', false, 'status', target.account_status, 'role', target.role);
  end if;
  before_state := jsonb_build_object('status', target.account_status, 'role', target.role);
  after_state := jsonb_build_object('status', p_status, 'role', p_role);
  action_name := case
    when target.account_status = 'pending' and p_status = 'active' then 'approve'
    when target.account_status = 'pending' and p_status = 'disabled' then 'reject'
    when p_status = 'disabled' then 'disable'
    when target.account_status = 'disabled' and p_status = 'active' then 'reactivate'
    when target.role = 'viewer' and p_role = 'admin' then 'promote'
    when target.role = 'admin' and p_role = 'viewer' then 'demote'
    else 'role_change' end;
  update public.armoury_users set account_status = p_status, role = p_role,
    approved_at = case when p_status = 'active' and account_status <> 'active' then now() else approved_at end,
    approved_by = case when p_status = 'active' and account_status <> 'active' then actor.user_id else approved_by end
    where user_id = p_target_id;
  insert into public.armoury_access_audit_log(actor_id, actor_email, target_id, target_email,
    action, before_state, after_state, device_id, device_name)
  values (actor.user_id, actor.email, p_target_id, target.email, action_name,
    before_state, after_state, p_device_id, actor.device_name);
  return jsonb_build_object('updated', true, 'status', p_status, 'role', p_role);
end;
$$;

create or replace function public.armoury_admin_audit(p_device_id uuid, p_limit integer default 100)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare actor record;
begin
  select * into actor from private.armoury_actor(p_device_id, false);
  if actor.role not in ('admin', 'super_admin') then
    raise exception using errcode = '42501', message = 'admin_required';
  end if;
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(jsonb_build_object('actorEmail', actor_email,
      'targetEmail', target_email, 'action', action, 'before', before_state,
      'after', after_state, 'deviceName', device_name, 'occurredAt', occurred_at)
      order by access_audit_id desc)
    from (select * from public.armoury_access_audit_log
      order by access_audit_id desc limit least(greatest(p_limit, 1), 500)) q
  ), '[]'::jsonb));
end;
$$;

-- PostgreSQL grants EXECUTE to PUBLIC on new functions by default.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as signature
    from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'armoury\_%' escape '\'
  loop
    execute format('revoke execute on function %s from public, anon', f.signature);
  end loop;
end
$$;


-- The audit table stores actor_email, not email.
create or replace function public.armoury_audit(p_device_id uuid, p_limit integer default 100)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare actor record;
begin
  select * into actor from private.armoury_actor(p_device_id, false);
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(jsonb_build_object('email', actor_email, 'displayName', display_name,
      'deviceName', device_name, 'action', action, 'componentName', component_name,
      'changedFields', changed_fields, 'revision', revision, 'occurredAt', occurred_at)
      order by audit_id desc)
    from (select * from public.armoury_audit_log order by audit_id desc
      limit least(greatest(p_limit, 1), 500)) q
  ), '[]'::jsonb));
end;
$$;
