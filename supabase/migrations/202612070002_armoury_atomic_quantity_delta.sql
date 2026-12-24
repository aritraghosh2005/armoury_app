-- Keep +/- actions relative to the shared stock count. Older clients and
-- the explicit quantity editor can continue sending absolute patches.
create or replace function public.armoury_adjust_quantity(
  p_device_id uuid, p_operation_id uuid, p_component_id text, p_delta integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  existing public.armoury_components%rowtype;
  base_quantity numeric;
  next_quantity numeric;
begin
  if p_component_id is null or length(btrim(p_component_id)) not between 1 and 128 then
    raise exception using errcode = '22023', message = 'invalid_component_id';
  end if;
  if p_operation_id is null then
    raise exception using errcode = '22023', message = 'invalid_operation_id';
  end if;
  if p_delta is null or p_delta not in (-1, 1) then
    raise exception using errcode = '22023', message = 'invalid_quantity_delta';
  end if;

  -- Keep the authorization, revision clock, and component lock in the same
  -- order as the existing inventory write path.
  perform private.armoury_actor(p_device_id, true);
  perform 1 from private.armoury_sync_clock where singleton for update;
  if exists (
    select 1 from private.armoury_applied_operations where operation_id = p_operation_id
  ) then
    -- Return the saved acknowledgement before checking the current quantity.
    -- The write path also enforces that the UUID belongs to the same item.
    return public.armoury_apply_operation(
      p_device_id, p_operation_id, p_component_id, 'patch', null, '{}'::jsonb
    );
  end if;

  select * into existing from public.armoury_components
    where id = p_component_id for update;
  if not found or existing.deleted then
    raise exception using errcode = 'P0002', message = 'component_not_active';
  end if;
  -- The legacy client shows one for a missing or null quantity.
  if coalesce(jsonb_typeof(existing.data -> 'qty'), 'null') not in ('number', 'null') then
    raise exception using errcode = '22023', message = 'invalid_existing_quantity';
  end if;
  base_quantity := coalesce((existing.data ->> 'qty')::numeric, 1);
  if base_quantity <> trunc(base_quantity) or base_quantity not between 0 and 2147483647 then
    raise exception using errcode = '22023', message = 'invalid_existing_quantity';
  end if;
  next_quantity := base_quantity + p_delta;
  if next_quantity not between 0 and 2147483647 then
    raise exception using errcode = '22023', message = 'quantity_out_of_range';
  end if;

  return public.armoury_apply_operation(
    p_device_id, p_operation_id, p_component_id, 'patch', null,
    jsonb_build_object('qty', next_quantity::integer)
  );
end;
$$;
revoke all on function public.armoury_adjust_quantity(uuid, uuid, text, integer) from public, anon;
grant execute on function public.armoury_adjust_quantity(uuid, uuid, text, integer) to authenticated;
