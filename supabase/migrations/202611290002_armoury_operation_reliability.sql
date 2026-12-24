-- Prevent PL/pgSQL name ambiguity in the idempotency lookup and validate the client data contract.
create or replace function public.armoury_apply_operation(
  p_device_id uuid,
  p_operation_id uuid,
  p_component_id text,
  p_kind text,
  p_component jsonb default null,
  p_changes jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor record;
  current_row public.armoury_components%rowtype;
  response jsonb;
  previous_component_id text;
  component_data jsonb;
  field_name text;
  next_revision bigint;
  now_utc timestamptz := now();
begin
  if p_component_id is null or length(btrim(p_component_id)) not between 1 and 128 then
    raise exception using errcode = '22023', message = 'invalid_component_id';
  end if;
  if p_operation_id is null then
    raise exception using errcode = '22023', message = 'invalid_operation_id';
  end if;
  if p_kind is null or p_kind not in ('create', 'patch', 'delete', 'restore') then
    raise exception using errcode = '22023', message = 'invalid_operation_kind';
  end if;
  select * into actor from private.armoury_actor(p_device_id, true);

  -- The singleton row lock serializes accepted operations through commit. The
  -- feed's revision order therefore cannot skip a transaction allocated earlier.
  select revision into next_revision from private.armoury_sync_clock
    where singleton for update;
  select op.response, op.component_id into response, previous_component_id
  from private.armoury_applied_operations op where op.operation_id = p_operation_id;
  if found then
    if previous_component_id <> p_component_id then
      raise exception using errcode = '22023', message = 'operation_id_component_mismatch';
    end if;
    return response;
  end if;

  select * into current_row from public.armoury_components
    where id = p_component_id for update;

  if p_kind = 'create' then
    if found then
      if current_row.deleted then
        raise exception using errcode = '23505', message = 'component_id_tombstoned';
      end if;
      response := jsonb_build_object('revision', current_row.revision, 'id', p_component_id,
        'deleted', false, 'component', current_row.data);
      insert into private.armoury_applied_operations values (p_operation_id, p_component_id, response);
      return response;
    end if;
    if jsonb_typeof(coalesce(p_component, '{}'::jsonb)) <> 'object' then
      raise exception using errcode = '22023', message = 'invalid_component';
    end if;
    component_data := coalesce(p_component, '{}'::jsonb) - 'id' - 'created' - 'updated';
    component_data := component_data || jsonb_build_object('id', p_component_id,
      'created', now_utc, 'updated', now_utc);
  elsif p_kind = 'patch' then
    if not found or current_row.deleted then
      raise exception using errcode = 'P0002', message = 'component_not_active';
    end if;
    if jsonb_typeof(coalesce(p_changes, '{}'::jsonb)) <> 'object' then
      raise exception using errcode = '22023', message = 'invalid_component_patch';
    end if;
    for field_name in select jsonb_object_keys(coalesce(p_changes, '{}'::jsonb)) loop
      if field_name not in ('namespace', 'category', 'subcategory', 'name', 'qty', 'desc',
                            'pic', 'image', 'location', 'specs', 'status', 'tags') then
        raise exception using errcode = '22023', message = 'invalid_component_field';
      end if;
    end loop;
    component_data := (current_row.data || coalesce(p_changes, '{}'::jsonb))
      || jsonb_build_object('id', p_component_id, 'updated', now_utc);
  elsif p_kind = 'restore' then
    if not found or not current_row.deleted or current_row.purged
       or current_row.deleted_at <= now_utc - interval '7 days' then
      raise exception using errcode = 'P0002', message = 'archive_unavailable';
    end if;
    component_data := (current_row.data || coalesce(p_component, '{}'::jsonb) - 'id' - 'created')
      || jsonb_build_object('id', p_component_id,
        'created', current_row.data -> 'created', 'updated', now_utc);
  else
    if found and current_row.deleted then
      response := jsonb_build_object('revision', current_row.revision, 'id', p_component_id,
        'deleted', true, 'component', null);
      insert into private.armoury_applied_operations values (p_operation_id, p_component_id, response);
      return response;
    end if;
    update private.armoury_sync_clock set revision = revision + 1
      where singleton returning revision into next_revision;
    if current_row.id is null then
      insert into public.armoury_components(id, data, revision, deleted, deleted_at)
      values (p_component_id, '{}'::jsonb, next_revision, true, now_utc);
    else
      update public.armoury_components set revision = next_revision, deleted = true,
        deleted_at = now_utc where id = p_component_id;
    end if;
    insert into private.armoury_change_log(revision, component_id, deleted, data)
      values (next_revision, p_component_id, true, null);
    response := jsonb_build_object('revision', next_revision, 'id', p_component_id,
      'deleted', true, 'component', null);
    insert into public.armoury_audit_log(actor_id, actor_email, display_name, device_id,
      device_name, action, component_id, component_name, changed_fields, revision, operation_id)
    values (actor.user_id, actor.email, actor.display_name, p_device_id, actor.device_name,
      'delete', p_component_id, coalesce(current_row.data ->> 'name', ''), '[]'::jsonb,
      next_revision, p_operation_id) on conflict (operation_id, action) do nothing;
    insert into private.armoury_applied_operations values (p_operation_id, p_component_id, response);
    return response;
  end if;

  -- The Flutter decoder requires a number and a list (if present).
  if jsonb_typeof(component_data -> 'qty') not in ('number', 'null')
     or jsonb_typeof(component_data -> 'tags') not in ('array', 'null') then
    raise exception using errcode = '22023', message = 'invalid_component_shape';
  end if;
  update private.armoury_sync_clock set revision = revision + 1
    where singleton returning revision into next_revision;
  if p_kind = 'create' then
    insert into public.armoury_components(id, data, revision, deleted, deleted_at, purged)
      values (p_component_id, component_data, next_revision, false, null, false);
  else
    update public.armoury_components set data = component_data, revision = next_revision,
      deleted = false, deleted_at = null, purged = false where id = p_component_id;
  end if;
  insert into private.armoury_change_log(revision, component_id, deleted, data)
    values (next_revision, p_component_id, false, component_data);
  response := jsonb_build_object('revision', next_revision, 'id', p_component_id,
    'deleted', false, 'component', component_data);
  insert into public.armoury_audit_log(actor_id, actor_email, display_name, device_id,
    device_name, action, component_id, component_name, changed_fields, revision, operation_id)
  values (actor.user_id, actor.email, actor.display_name, p_device_id, actor.device_name,
    case p_kind when 'create' then 'create' when 'restore' then 'restore' else 'modify' end,
    p_component_id, coalesce(component_data ->> 'name', ''),
    case when p_kind = 'patch' then (select coalesce(jsonb_agg(k), '[]'::jsonb)
      from jsonb_object_keys(coalesce(p_changes, '{}'::jsonb)) k)
      else (select coalesce(jsonb_agg(k), '[]'::jsonb)
        from jsonb_object_keys(component_data - 'id' - 'created' - 'updated') k) end,
    next_revision, p_operation_id) on conflict (operation_id, action) do nothing;
  insert into private.armoury_applied_operations values (p_operation_id, p_component_id, response);
  return response;
end;
$$;

-- Restore writes to the same public audit table as other inventory changes.
create or replace function public.armoury_restore_archived(
  p_device_id uuid, p_component_id text, p_operation_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor record;
  existing public.armoury_components%rowtype;
  response jsonb;
  previous_component_id text;
  next_revision bigint;
  restored jsonb;
begin
  if p_operation_id is null then
    raise exception using errcode = '22023', message = 'invalid_operation_id';
  end if;
  select * into actor from private.armoury_actor(p_device_id, true);
  perform 1 from private.armoury_sync_clock where singleton for update;
  select o.response, o.component_id into response, previous_component_id from private.armoury_applied_operations o
    where o.operation_id = p_operation_id;
  if found then
    if previous_component_id <> p_component_id then
      raise exception using errcode = '22023', message = 'operation_id_component_mismatch';
    end if;
    return response;
  end if;
  select * into existing from public.armoury_components c
    where c.id = p_component_id for update;
  if not found or not existing.deleted or existing.purged
     or existing.deleted_at <= now() - interval '7 days' then
    raise exception using errcode = 'P0002', message = 'archive_unavailable';
  end if;
  update private.armoury_sync_clock set revision = revision + 1
    where singleton returning revision into next_revision;
  restored := existing.data || jsonb_build_object('updated', now());
  update public.armoury_components set data = restored, revision = next_revision,
    deleted = false, deleted_at = null where id = p_component_id;
  insert into private.armoury_change_log(revision, component_id, deleted, data)
    values (next_revision, p_component_id, false, restored);
  response := jsonb_build_object('revision', next_revision, 'id', p_component_id,
    'deleted', false, 'component', restored);
  insert into public.armoury_audit_log(actor_id, actor_email, display_name, device_id,
    device_name, action, component_id, component_name, changed_fields, revision, operation_id)
  values (actor.user_id, actor.email, actor.display_name, p_device_id, actor.device_name,
    'restore', p_component_id, coalesce(restored ->> 'name', ''), '[]'::jsonb,
    next_revision, p_operation_id) on conflict (operation_id, action) do nothing;
  insert into private.armoury_applied_operations values (p_operation_id, p_component_id, response);
  return response;
end;
$$;
