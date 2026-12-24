begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(9);

select has_function(
  'public',
  'armoury_seed_initial_catalog',
  array['jsonb'],
  'the privileged central catalog seed RPC exists'
);

select set_config('request.jwt.claim.role', 'authenticated', true);
select throws_ok(
  $$select public.armoury_seed_initial_catalog('[]'::jsonb)$$,
  '42501',
  'service_role_required',
  'authenticated clients cannot seed the central catalog'
);

select set_config('request.jwt.claim.role', 'service_role', true);
select is(
  public.armoury_seed_initial_catalog(
    '[{"id":"central-seed-test-1","name":"Central starter item","qty":3,"tags":["starter"]}]'::jsonb
  ) ->> 'inserted',
  '1',
  'first seed inserts the starter row'
);
select is(
  public.armoury_seed_initial_catalog(
    '[{"id":"central-seed-test-1","name":"Changed name","qty":99}]'::jsonb
  ) ->> 'skipped',
  '1',
  'rerunning the seed skips an existing ID without overwriting it'
);
select is(
  (select data ->> 'name' from public.armoury_components
   where id = 'central-seed-test-1'),
  'Central starter item',
  'the active component retains its original shared value'
);
select is(
  (select count(*)::integer from private.armoury_change_log
   where component_id = 'central-seed-test-1' and not deleted),
  1,
  'the seeded component appears once in the durable change feed'
);

select throws_ok(
  $$select public.armoury_seed_initial_catalog('[{"id":"reversed","name":"Invalid","created":"2026-02-03T00:00:00Z","updated":"2026-01-01T00:00:00Z"}]')$$,
  '22023', 'invalid_seed_dates', 'reversed creation and update dates are rejected'
);
select is(public.armoury_seed_initial_catalog(
  '[{"id":"dated","name":"Source dates","created":"2026-02-03T00:00:00.123456+00:00","updated":"2026-02-04T00:00:00Z"}]'
)->>'inserted', '1', 'source timestamp row inserted');
select is((select data->>'created' from public.armoury_components where id='dated'),
  '2026-02-03T00:00:00.123456+00:00', 'source date and microsecond precision survive import');

select * from finish();
rollback;
