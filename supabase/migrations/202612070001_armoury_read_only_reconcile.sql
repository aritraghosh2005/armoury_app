-- A readable, device-scoped canonical record for repairing a local draft.
-- An archived or purged record intentionally does not include its payload.
create or replace function public.armoury_component_for_reconcile(
  p_device_id uuid, p_component_id text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  existing public.armoury_components%rowtype;
begin
  perform private.armoury_actor(p_device_id, false);
  if p_component_id is null or char_length(btrim(p_component_id)) not between 1 and 128 then
    raise exception using errcode = '22023', message = 'invalid_component_id';
  end if;
  select * into existing from public.armoury_components where id = p_component_id;
  if not found then
    return jsonb_build_object('id', p_component_id, 'found', false);
  end if;
  return jsonb_build_object('id', existing.id, 'found', true,
    'revision', existing.revision, 'deleted', existing.deleted,
    'purged', existing.purged, 'component', case when not existing.deleted then existing.data end);
end;
$$;
revoke all on function public.armoury_component_for_reconcile(uuid, text) from public, anon;
grant execute on function public.armoury_component_for_reconcile(uuid, text) to authenticated;
