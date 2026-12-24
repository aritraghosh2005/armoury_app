-- Shared editorial copy for the website. The JSON file remains the seed/fallback
-- until the administrator saves the first edit through the web editor.
create table if not exists public.armoury_site_content (
  singleton boolean primary key default true check (singleton),
  content jsonb not null check (jsonb_typeof(content) = 'object'),
  updated_at timestamptz not null default now(),
  updated_by uuid not null references auth.users(id)
);

alter table public.armoury_site_content enable row level security;
revoke all on public.armoury_site_content from anon, authenticated;

create or replace function public.armoury_get_site_content(p_device_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare actor record;
begin
  select * into actor from private.armoury_actor(p_device_id, false);
  return (select content from public.armoury_site_content where singleton = true);
end;
$$;

create or replace function public.armoury_update_site_content(p_device_id uuid, p_content jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare actor record;
begin
  select * into actor from private.armoury_actor(p_device_id, true);
  if actor.role <> 'admin' or not exists (
    select 1 from private.bootstrap_admin_allowlist a where a.email = actor.email
  ) then raise exception using errcode = '42501', message = 'admin_required'; end if;
  if jsonb_typeof(p_content) <> 'object' then
    raise exception using errcode = '22023', message = 'content_must_be_object';
  end if;
  insert into public.armoury_site_content(singleton, content, updated_at, updated_by)
  values (true, p_content, now(), actor.user_id)
  on conflict (singleton) do update
    set content = excluded.content, updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;
  return p_content;
end;
$$;

revoke all on function public.armoury_get_site_content(uuid) from public, anon;
revoke all on function public.armoury_update_site_content(uuid, jsonb) from public, anon;
grant execute on function public.armoury_get_site_content(uuid) to authenticated;
grant execute on function public.armoury_update_site_content(uuid, jsonb) to authenticated;
