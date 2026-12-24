-- Run only after migrations, on a disposable synthetic database. All fixtures roll back.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(2);
set local lock_timeout = '5s';
set local statement_timeout = '25s';
select 1 from private.armoury_sync_clock where singleton for update;
do $qa$
begin
  if exists(select 1 from public.armoury_components where deleted and not purged and deleted_at <= now() - interval '7 days') then
    raise exception 'Unexpected pre-existing expired fixture; maintenance test intentionally stopped';
  end if;
end $qa$;
insert into auth.users(id,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data)
values ('add80000-0000-4000-8000-000000000001','archive-boundary@example.test',now(),'{}','{}');
update public.armoury_users set account_status='active', role='viewer'
  where user_id='add80000-0000-4000-8000-000000000001';
insert into storage.objects(bucket_id,name) values ('component-images','qa-dec08-archive-at/probe.png');
insert into public.armoury_components(id,data,revision,deleted,deleted_at) values
('qa-dec08-archive-old','{"name":"Old","qty":2}',-91001,true,now()-interval '7 days 1 second'),
('qa-dec08-archive-at','{"name":"At","qty":3,"image":"storage://component-images/qa-dec08-archive-at/probe.png"}',-91002,true,now()-interval '7 days'),
('qa-dec08-archive-new','{"name":"New","qty":4}',-91003,true,now()-interval '7 days'+interval '1 second');
insert into private.armoury_change_log(revision,component_id,deleted,data)
select revision,id,deleted,data from public.armoury_components where id like 'qa-dec08-archive-%';
insert into private.armoury_applied_operations(operation_id,component_id,response)
values('add80000-0000-4000-8000-000000000003','qa-dec08-archive-at','{"component":{"qty":3}}');
create temp table qa_archive_inventory as select * from public.armoury_components where id like 'qa-dec08-archive-%';
create temp table qa_archive_history as select * from private.armoury_change_log where component_id like 'qa-dec08-archive-%';
create temp table qa_archive_receipts as select * from private.armoury_applied_operations where component_id like 'qa-dec08-archive-%';
set local role authenticated;
set local request.jwt.claims = '{"sub":"add80000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}';
select public.armoury_register_device('add80000-0000-4000-8000-000000000002','Archive test','test')->>'role' as qa_role;
select set_config('qa.archive_list', public.armoury_list_archive('add80000-0000-4000-8000-000000000002')::text,true) is not null as qa_list_called;
reset role;
do $qa$
declare results jsonb := current_setting('qa.archive_list')::jsonb -> 'items';
begin
  if not results @> '[{"id":"qa-dec08-archive-new","qty":4}]'
    or results @> '[{"id":"qa-dec08-archive-at"}]'
    or results @> '[{"id":"qa-dec08-archive-old"}]' then raise exception 'Wrong seven-day boundary'; end if;
  if exists(select * from qa_archive_inventory except select * from public.armoury_components where id like 'qa-dec08-archive-%')
    or exists(select * from qa_archive_history except select * from private.armoury_change_log where component_id like 'qa-dec08-archive-%')
    or exists(select * from qa_archive_receipts except select * from private.armoury_applied_operations where component_id like 'qa-dec08-archive-%')
    or exists(select 1 from private.armoury_media_gc where object_key='qa-dec08-archive-at/probe.png')
    or not exists(select 1 from storage.objects where bucket_id='component-images' and name='qa-dec08-archive-at/probe.png')
    then raise exception 'Archive listing changed inventory or media'; end if;
end $qa$;
select pass('Archive listing preserves inventory, history, receipts and media');
select private.armoury_cleanup_expired_archive();
do $qa$
begin
  if (select count(*) from public.armoury_components where id in ('qa-dec08-archive-at','qa-dec08-archive-old') and purged and data='{}') <> 2
    or (select count(*) from private.armoury_change_log where component_id in ('qa-dec08-archive-at','qa-dec08-archive-old') and purged and data is null) <> 2
    or not exists(select 1 from public.armoury_components where id='qa-dec08-archive-new' and not purged)
    or not exists(select 1 from private.armoury_media_gc where object_key='qa-dec08-archive-at/probe.png')
    or not exists(select 1 from storage.objects where bucket_id='component-images' and name='qa-dec08-archive-at/probe.png')
    then raise exception 'Maintenance path differs'; end if;
end $qa$;
select pass('Maintenance keeps tombstones and queues expired media');
select * from finish();
rollback;
