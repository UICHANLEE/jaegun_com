begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, pg_catalog;
select plan(14);

create temporary table apple_revoke_fixture as
select gen_random_uuid() as actor, gen_random_uuid() as other,
       gen_random_uuid() as deletion, null::uuid as capture;

insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data)
select actor, actor::text || '@apple-revoke.invalid', '{"display_name":"Apple revocation regression"}'::jsonb,
       '{"provider":"apple"}'::jsonb from apple_revoke_fixture
union all
select other, other::text || '@apple-revoke.invalid', '{"display_name":"Other revocation regression"}',
       '{"provider":"google"}' from apple_revoke_fixture;

insert into auth.identities (provider_id, user_id, identity_data, provider)
select actor::text, actor, jsonb_build_object('sub', actor::text), 'apple' from apple_revoke_fixture
union all
select other::text, other, jsonb_build_object('sub', other::text), 'google' from apple_revoke_fixture;

select ok(not has_table_privilege('authenticated', 'private.apple_authorizations', 'select'), 'app users cannot read stored tokens');
select ok(not has_function_privilege('authenticated', 'public.service_read_apple_authorization_for_deletion(uuid)', 'execute'), 'app users cannot invoke deletion token read');
select ok(not has_function_privilege('authenticated', 'public.service_finish_apple_authorization_capture(uuid,uuid,text,text)', 'execute'), 'app users cannot invoke token write');
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select ok(public.service_apple_authorization_ready(), 'deployed private token schema is discoverable by service');
select is(public.service_begin_apple_authorization_capture(other), null::uuid, 'non-Apple actor cannot begin capture') from apple_revoke_fixture;
update apple_revoke_fixture set capture = public.service_begin_apple_authorization_capture(actor);
select ok(capture is not null, 'Apple actor can acquire a capture lease') from apple_revoke_fixture;
select is(public.service_begin_apple_authorization_capture(actor), null::uuid, 'overlapping capture cannot acquire a lease') from apple_revoke_fixture;
select is(public.service_finish_apple_authorization_capture(actor, capture, other::text, repeat('a', 39)), false,
  'Apple token subject must match the actor’s Auth-owned Apple identity') from apple_revoke_fixture;

insert into public.account_deletion_requests
  (id, user_id, subject_fingerprint, status, requested_at, scheduled_for, processing_started_at, identity_claimed_at)
select deletion, actor, repeat('b', 64), 'awaiting_identity_deletion',
  now() - interval '15 days', now() - interval '1 day', now(), now()
from apple_revoke_fixture;

select is(public.service_begin_apple_authorization_capture(actor), null::uuid, 'cannot start capture after deletion becomes irreversible') from apple_revoke_fixture;
select throws_ok(format('select public.service_read_apple_authorization_for_deletion(%L::uuid)', actor::text),
  '55000', 'apple_authorization_capture_in_progress', 'deletion waits for an exchange already in flight') from apple_revoke_fixture;
select ok(public.service_finish_apple_authorization_capture(actor, capture, actor::text, repeat('a', 39)),
  'previously leased exchange can finish before revocation') from apple_revoke_fixture;
select is(public.service_finish_apple_authorization_capture(actor, capture, actor::text, repeat('c', 39)), false,
  'stale lease cannot overwrite the stored token after completion') from apple_revoke_fixture;
select is(public.service_read_apple_authorization_for_deletion(actor), repeat('a', 39),
  'the worker reads the same actor’s latest committed encrypted token') from apple_revoke_fixture;

delete from auth.users where id = (select actor from apple_revoke_fixture);
select ok(not exists (select 1 from private.apple_authorizations where user_id = (select actor from apple_revoke_fixture)),
  'hard deletion cascades to encrypted Apple token');

select * from finish();
rollback;
