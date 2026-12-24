create or replace function public.armoury_list_archive(p_device_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare actor record;
begin
  select * into actor from private.armoury_actor(p_device_id, false);
  -- Archive visibility must not trigger inventory or media maintenance.
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'name', coalesce(data ->> 'name', ''),
      'qty', coalesce(data -> 'qty', '0'::jsonb), 'deletedAt', deleted_at)
      order by deleted_at desc)
    from public.armoury_components where deleted and not purged
      and deleted_at > now() - interval '7 days'
  ), '[]'::jsonb));
end;
$$;
