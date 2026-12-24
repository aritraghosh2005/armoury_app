-- Do not delete rows in storage.objects. Delete binary objects via Storage API
-- after the inventory transaction commits, with retries across worker runs.
create table private.armoury_media_gc (
  object_key text primary key,
  due_at timestamptz not null default now(),
  queued_at timestamptz not null default now()
);
revoke all on private.armoury_media_gc from public, anon, authenticated;

create or replace function private.armoury_delete_component_image(p_reference text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if p_reference like 'storage://component-images/%' then
    insert into private.armoury_media_gc(object_key)
    values (substr(p_reference, length('storage://component-images/') + 1))
    on conflict (object_key) do nothing;
  end if;
end;
$$;

-- A new catalog write may not link an object that is pending deletion or that
-- does not exist. Existing legacy paths and rows are not rewritten.
create function private.armoury_check_new_media_reference()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare ref text := new.data ->> 'image';
  key text;
begin
  if ref is null or ref not like 'storage://component-images/%' then return new; end if;
  if tg_op = 'UPDATE' and old.data ->> 'image' is not distinct from ref then return new; end if;
  key := substr(ref, length('storage://component-images/') + 1);
  if exists (select 1 from private.armoury_media_gc q where q.object_key = key)
    or not exists (select 1 from storage.objects o where o.bucket_id = 'component-images' and o.name = key)
  then raise exception using errcode = '22023', message = 'invalid_media_reference'; end if;
  return new;
end;
$$;
revoke execute on function private.armoury_check_new_media_reference() from public, anon, authenticated;
create trigger armoury_check_new_media_reference
before insert or update of data on public.armoury_components
for each row execute function private.armoury_check_new_media_reference();

create index armoury_component_media_reference_idx on public.armoury_components
  ((data ->> 'image')) where not purged;

create function public.armoury_authorize_media(p_device_id uuid, p_write boolean, p_path text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
begin
  if p_write is null or p_path is null or p_path !~ '^[A-Za-z0-9_-]{1,128}/[A-Za-z0-9_-]{1,128}\.(jpg|png|webp)$' then
    raise exception using errcode = '22023', message = 'invalid_media_request';
  end if;
  perform private.armoury_actor(p_device_id, p_write);
  if p_write then
    if exists (select 1 from private.armoury_media_gc q where q.object_key = p_path) then
      raise exception using errcode = '42501', message = 'media_access_denied';
    end if;
  elsif not exists (
    select 1 from public.armoury_components c where not c.deleted and not c.purged
      and c.data ->> 'image' = 'storage://component-images/' || p_path
  ) then
    raise exception using errcode = '42501', message = 'media_access_denied';
  end if;
  return jsonb_build_object('authorized', true);
end;
$$;
revoke execute on function public.armoury_authorize_media(uuid, boolean, text) from public, anon;
grant execute on function public.armoury_authorize_media(uuid, boolean, text) to authenticated;

create function public.armoury_media_gc_claim()
returns text[]
language sql security definer set search_path = ''
as $$
  with batch as (
    select q.object_key from private.armoury_media_gc q
    where q.due_at <= now() and not exists (
      select 1 from public.armoury_components c where not c.purged
        and c.data ->> 'image' = 'storage://component-images/' || q.object_key
    )
    order by q.due_at, q.queued_at limit 50 for update of q skip locked
  ), claimed as (
    update private.armoury_media_gc q set due_at = now() + interval '15 minutes'
    from batch where q.object_key = batch.object_key returning q.object_key
  )
  select coalesce(array_agg(object_key), array[]::text[]) from claimed
$$;

create function public.armoury_media_gc_finish(p_keys text[])
returns void
language sql security definer set search_path = ''
as $$
  delete from private.armoury_media_gc where object_key = any(p_keys)
$$;

revoke execute on function public.armoury_media_gc_claim(), public.armoury_media_gc_finish(text[])
  from public, anon, authenticated;
grant execute on function public.armoury_media_gc_claim(), public.armoury_media_gc_finish(text[])
  to service_role;
