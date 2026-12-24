-- Privileged, idempotent seed entry point for the central starter catalog.
-- The deployment script uploads referenced photos first, then calls this RPC.
create or replace function public.armoury_seed_initial_catalog(p_components jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  seed_component jsonb;
  component_id text;
  component_data jsonb;
  next_revision bigint;
  inserted_count integer := 0;
  skipped_count integer := 0;
  seed_time timestamptz := now();
begin
  if auth.role() is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'service_role_required';
  end if;
  if jsonb_typeof(p_components) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'invalid_seed_catalog';
  end if;
  if jsonb_array_length(p_components) > 1000 then
    raise exception using errcode = '22023', message = 'invalid_seed_catalog';
  end if;

  -- Share the same serialization lock as ordinary inventory operations so
  -- seeded revisions are visible in a contiguous, correctly ordered feed.
  perform 1 from private.armoury_sync_clock where singleton for update;
  for seed_component in select value from jsonb_array_elements(p_components)
  loop
    if jsonb_typeof(seed_component) is distinct from 'object' then
      raise exception using errcode = '22023', message = 'invalid_seed_component';
    end if;
    component_id := seed_component ->> 'id';
    if component_id is null or length(btrim(component_id)) not between 1 and 128 then
      raise exception using errcode = '22023', message = 'invalid_seed_component_id';
    end if;
    if nullif(btrim(seed_component ->> 'name'), '') is null then
      raise exception using errcode = '22023', message = 'invalid_seed_component_name';
    end if;

    -- Preserve any existing active record or tombstone; seed reruns never
    -- overwrite users' inventory or resurrect a previously deleted ID.
    if exists (select 1 from public.armoury_components where id = component_id) then
      skipped_count := skipped_count + 1;
      continue;
    end if;

    -- CSV exports carry source timestamps. Older JSON seeds have neither.
    -- Revisions still use the serialized clock, never these source dates.
    if seed_component ? 'created' or seed_component ? 'updated' then
      if not (seed_component ?& array['created','updated'])
        or coalesce(seed_component ->> 'created','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
        or coalesce(seed_component ->> 'updated','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?(Z|[+]00:00)$'
        or (seed_component ->> 'created')::timestamptz > (seed_component ->> 'updated')::timestamptz then
        raise exception using errcode = '22023', message = 'invalid_seed_dates';
      end if;
      component_data := seed_component;
    else
      component_data := seed_component || jsonb_build_object('created', seed_time, 'updated', seed_time);
    end if;
    update private.armoury_sync_clock set revision = revision + 1
      where singleton returning revision into next_revision;
    insert into public.armoury_components(id, data, revision, deleted, deleted_at, purged)
      values (component_id, component_data, next_revision, false, null, false);
    insert into private.armoury_change_log(revision, component_id, deleted, data, purged)
      values (next_revision, component_id, false, component_data, false);
    inserted_count := inserted_count + 1;
  end loop;

  return jsonb_build_object('inserted', inserted_count, 'skipped', skipped_count);
end;
$$;

revoke all on function public.armoury_seed_initial_catalog(jsonb) from public, anon, authenticated;
grant execute on function public.armoury_seed_initial_catalog(jsonb) to service_role;
