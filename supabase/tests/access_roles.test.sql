-- Run only against an isolated local Supabase database. All fixtures roll back.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(65);

insert into auth.users(id,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data)
values
  ('10000000-0000-4000-8000-000000000001','aritraghosh.ag2005@gmail.com',null,'{}','{}'),
  ('10000000-0000-4000-8000-000000000002','roles-admin@example.test',now(),'{}','{"role":"admin"}'),
  ('10000000-0000-4000-8000-000000000003','roles-viewer@example.test',now(),'{}','{}'),
  ('10000000-0000-4000-8000-000000000004','roles-denied@example.test',now(),'{}','{}'),
  ('10000000-0000-4000-8000-000000000005','roles-unconfirmed@example.test',null,'{}','{}');
select is((select role from public.armoury_users where user_id='10000000-0000-4000-8000-000000000001'), 'viewer', 'unconfirmed owner does not bootstrap');
select is((select role from public.armoury_users where user_id='10000000-0000-4000-8000-000000000002'), 'viewer', 'user metadata cannot assign admin');
update auth.users set email_confirmed_at=now() where id='10000000-0000-4000-8000-000000000001';
select is((select role from public.armoury_users where user_id='10000000-0000-4000-8000-000000000001'), 'super_admin', 'owner bootstraps after confirmed email');
set local role anon;
select ok(not has_function_privilege('public.armoury_admin_list_users(uuid)', 'EXECUTE'), 'anonymous cannot execute admin RPC');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select is(public.armoury_register_device('20000000-0000-4000-8000-000000000001', 'CI device', 'test')->>'role', 'super_admin', 'owner receives super admin role');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}';
select is(public.armoury_register_device('20000000-0000-4000-8000-000000000001','CI device','test')->>'role','super_admin','password-only can discover own role before opening authenticator prompt');
select throws_ok($test$select public.armoury_apply_operation('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000040','synthetic-mfa','create','{}',null)$test$, '42501', 'admin_mfa_required', 'password-only cannot write inventory');
select throws_ok($test$select public.armoury_admin_list_users('20000000-0000-4000-8000-000000000001')$test$, '42501', 'admin_mfa_required', 'password only cannot list sign-ups');
select throws_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000001',true)$test$, '42501', 'admin_mfa_required', 'password only cannot upload photos');
select throws_ok($test$select public.armoury_admin_set_user('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','active','viewer')$test$, '42501', 'admin_mfa_required', 'password only cannot approve a sign-up');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated"}';
select throws_ok($test$select public.armoury_admin_audit('20000000-0000-4000-8000-000000000001',10)$test$, '42501', 'admin_mfa_required', 'missing assurance cannot read access audit');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select lives_ok($test$select public.armoury_update_site_content('20000000-0000-4000-8000-000000000001', '{"title":"QA"}')$test$, 'verified owner can maintain website copy');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2","amr":[{"method":"otp"},{"method":"totp"}]}';
select throws_ok($test$select public.armoury_admin_list_users('20000000-0000-4000-8000-000000000001')$test$, '42501', 'admin_mfa_required', 'email code plus authenticator does not replace the admin password');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}';
select throws_ok($test$select public.armoury_changes_since('20000000-0000-4000-8000-000000000001',0,10)$test$, '42501', 'admin_mfa_required', 'assurance without method evidence cannot read inventory');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select lives_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000001', true)$test$, 'super admin can write media');
select throws_ok($test$select public.armoury_admin_set_user('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'disabled', 'viewer')$test$, '42501', 'super_admin_is_fixed', 'denies super_admin_is_fixed');
select throws_ok($test$select public.armoury_admin_set_user('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000005', 'active', 'viewer')$test$, '42501', 'email_confirmation_required', 'denies email_confirmation_required');
select throws_ok($test$select public.armoury_admin_set_user('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'active', 'admin')$test$, '22023', 'approve_before_promotion', 'denies approve_before_promotion');
select is(public.armoury_admin_set_user('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'active', 'viewer')->>'role', 'viewer', 'super admin can approve sign-up');
select is(public.armoury_admin_set_user('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'active', 'admin')->>'role', 'admin', 'super admin can promote an approved viewer');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select is(public.armoury_register_device('20000000-0000-4000-8000-000000000002', 'CI device', 'test')->>'role', 'admin', 'promoted admin is not reset on registration');
select lives_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000002', true)$test$, 'admin can write media');
select throws_ok($test$select public.armoury_admin_set_user('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000003', 'active', 'admin')$test$, '42501', 'super_admin_required', 'denies super_admin_required');
select throws_ok($test$select public.armoury_admin_set_user('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', 'disabled', 'viewer')$test$, '42501', 'super_admin_required', 'denies super_admin_required');
select lives_ok($test$select public.armoury_admin_list_users('20000000-0000-4000-8000-000000000002')$test$, 'admin can list sign-ups');
select lives_ok($test$select public.armoury_admin_audit('20000000-0000-4000-8000-000000000002', 10)$test$, 'admin can read access audit');
select is(public.armoury_admin_set_user('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000003', 'active', 'viewer')->>'status', 'active', 'admin can approve sign-up');
select is(public.armoury_admin_set_user('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000004', 'disabled', 'viewer')->>'status', 'disabled', 'admin can reject sign-up');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","role":"authenticated"}';
select is(public.armoury_register_device('20000000-0000-4000-8000-000000000003', 'CI device', 'test')->>'role', 'viewer', 'approved user receives viewer role');
select lives_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000003', false)$test$, 'viewer can read media');
select throws_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000003', true)$test$, '42501', 'read_only', 'denies read_only');
select throws_ok($test$select public.armoury_apply_operation('20000000-0000-4000-8000-000000000003','30000000-0000-4000-8000-000000000003','test','create','{}','{}')$test$, '42501', 'read_only', 'denies read_only');
select throws_ok($test$select public.armoury_admin_set_user('20000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000004', 'active', 'viewer')$test$, '42501', 'admin_required', 'denies admin_required');
select throws_ok($test$select public.armoury_changes_since('20000000-0000-4000-8000-000000000002',0,10)$test$, '42501', 'device_not_registered', 'denies device_not_registered');
select throws_ok($test$select public.armoury_register_device('20000000-0000-4000-8000-000000000002','other','test')$test$, '42501', 'device_not_registered', 'denies device_not_registered');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000004","role":"authenticated"}';
select lives_ok($test$select public.armoury_register_device('20000000-0000-4000-8000-000000000004', 'CI device', 'test')$test$, 'rejected user can see their own access status');
select throws_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000004', false)$test$, '42501', 'account_disabled', 'denies account_disabled');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select is(public.armoury_admin_set_user('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'active', 'viewer')->>'role', 'viewer', 'super admin can demote admin');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select throws_ok($test$select public.armoury_apply_operation('20000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000041','synthetic-demotion','create','{}',null)$test$, '42501', 'read_only', 'stale AAL2 cannot write inventory after demotion');
select throws_ok($test$select public.armoury_admin_list_users('20000000-0000-4000-8000-000000000002')$test$, '42501', 'admin_required', 'stale AAL2 cannot list users after demotion');
select throws_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000002', true)$test$, '42501', 'read_only', 'denies read_only');
reset role;
select is((select action from public.armoury_access_audit_log where target_id='10000000-0000-4000-8000-000000000004' order by access_audit_id desc limit 1), 'reject', 'rejection is audited');
select is((select action from public.armoury_access_audit_log where target_id='10000000-0000-4000-8000-000000000002' order by access_audit_id desc limit 1), 'demote', 'demotion is audited');
update public.armoury_devices set revoked=true where device_id='20000000-0000-4000-8000-000000000003';
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","role":"authenticated"}';
select throws_ok($test$select public.armoury_register_device('20000000-0000-4000-8000-000000000003', 'CI device', 'test')$test$, '42501', 'device_not_registered', 'denies device_not_registered');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select is(public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000011', 'ci-roles-component', 'create', '{"name":"Test motor","qty":1,"tags":[]}', null)->'component'->>'qty','1','owner can create inventory');
reset role;
select set_config('armoury.test_created_revision',
  (select revision::text from public.armoury_components where id = 'ci-roles-component'), true);
set local role authenticated;
select is(public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000011', 'ci-roles-component', 'create', '{"name":"Test motor","qty":1,"tags":[]}', null)->>'revision', current_setting('armoury.test_created_revision'), 'retry returns original revision');
select throws_ok($test$select public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000011', 'different-component', 'create', null, null)$test$,'22023','operation_id_component_mismatch','retry keys cannot be reused for a different item');
select is(public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000012', 'ci-roles-component', 'patch', null, '{"qty":3}')->'component'->>'qty','3','owner can patch quantity');
select is(public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000013', 'ci-roles-component', 'patch', null, '{"location":"Rack A"}')->'component'->>'qty','3','different field patch preserves quantity');
select throws_ok($test$select public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000017', 'ci-roles-component', 'patch', null, '{"tags":"not a list"}')$test$,'22023','invalid_component_shape','invalid quantity or tags shape cannot poison the client decoder');
select is(public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000014', 'ci-roles-component', 'delete', null, null)->>'deleted','true','owner can archive inventory');
select throws_ok($test$select public.armoury_apply_operation('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000016', 'ci-roles-component', 'patch', null, '{"qty":9}')$test$,'P0002','component_not_active','stale patch cannot revive deleted inventory');
select is(public.armoury_restore_archived('20000000-0000-4000-8000-000000000001','ci-roles-component','30000000-0000-4000-8000-000000000015')->>'deleted','false','owner can restore archived inventory');
select lives_ok($test$select public.armoury_audit('20000000-0000-4000-8000-000000000001',10)$test$,'inventory audit returns actor email');
reset role;

reset role;
insert into storage.objects(bucket_id, name) values ('component-images', 'ci-roles-component/test.png');
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2","amr":[{"method":"password"},{"method":"totp"}]}';
select is(public.armoury_apply_operation(
  '20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000018','ci-roles-component','patch',null,
  '{"image":"storage://component-images/ci-roles-component/test.png"}'
) -> 'component' ->> 'image', 'storage://component-images/ci-roles-component/test.png', 'only committed Storage paths can be attached');
select throws_ok($test$select public.armoury_apply_operation(
  '20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000019','ci-roles-component','patch',null,
  '{"image":"storage://component-images/ci-roles-component/missing.png"}'
)$test$,'22023','invalid_media_reference','an absent Storage object cannot be attached');
select lives_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000001',false,'ci-roles-component/test.png')$test$,'can read a live attached photo');
select is(public.armoury_apply_operation(
  '20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000020','ci-roles-component','delete',null,null
)->>'deleted','true','archive a component with an image');
select throws_ok($test$select public.armoury_authorize_media('20000000-0000-4000-8000-000000000001',false,'ci-roles-component/test.png')$test$,'42501','media_access_denied','archived photo is not a readable live image');
select is(public.armoury_purge_archived('20000000-0000-4000-8000-000000000001','ci-roles-component')->>'deleted','true','purge queues media cleanup');
select ok(not has_function_privilege('public.armoury_media_gc_claim()', 'EXECUTE'), 'app clients cannot claim Storage cleanup jobs');
reset role;
select is((select count(*)::text from storage.objects where name='ci-roles-component/test.png'),'1','database purge preserves object metadata for the Storage API');
set local role service_role;
select is((public.armoury_media_gc_claim())[1], 'ci-roles-component/test.png', 'worker leases the queued object');
select is(cardinality(public.armoury_media_gc_claim())::text, '0', 'another worker cannot claim during the retry lease');
select lives_ok($test$select public.armoury_media_gc_finish(array['ci-roles-component/test.png'])$test$, 'worker can acknowledge completed removal');
reset role;

select * from finish();
rollback;
