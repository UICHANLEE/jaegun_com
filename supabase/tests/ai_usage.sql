begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_catalog;
select no_plan();
select ok((select relrowsecurity from pg_class where oid='private.ai_usage_requests'::regclass),'AI accounting RLS enabled');
select ok(not has_table_privilege('authenticated','private.ai_usage_requests','select,insert,update,delete'),'no direct accounting access');
select ok(not has_function_privilege('anon','public.get_ai_actor()','execute'),'anonymous actor RPC denied');
select ok(not has_function_privilege('authenticated','public.service_reserve_ai(uuid,uuid,uuid,text,text,text,bigint,bigint,jsonb,text)','execute'),'client cannot reserve arbitrary budgets');
select ok(not has_function_privilege('authenticated','public.service_transition_ai(uuid,uuid,uuid,text,bigint,bigint)','execute'),'client cannot refund itself');
select ok(not exists(select 1 from information_schema.columns where table_schema='private' and table_name='ai_usage_requests' and column_name in('prompt','answer','body','private_context')),'no prompt or answer persistence');
insert into auth.users(id,email,raw_user_meta_data) values
('a1170000-0000-4000-8000-000000000001','ai-a@example.com','{"display_name":"AI test"}'),
('a1170000-0000-4000-8000-000000000002','ai-b@example.com','{"display_name":"AI other"}');
insert into auth.sessions(id,user_id,created_at) values
('a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000001',statement_timestamp()),
('a1170000-0000-4000-8000-000000000091','a1170000-0000-4000-8000-000000000002',statement_timestamp());
insert into public.user_consents(user_id,document_key,document_version,accepted,source)
select u,d.document_key,d.version,true,'admin_migration' from unnest(array['a1170000-0000-4000-8000-000000000001'::uuid,'a1170000-0000-4000-8000-000000000002'::uuid]) u cross join public.consent_documents d
where d.required and d.retired_at is null and d.published_at<=statement_timestamp() and d.effective_at<=statement_timestamp();
update public.organizations set status='active' where slug='jaegun-bupyeong';
insert into public.organization_memberships(user_id,organization_id,role,status)
select u,id,'member','active' from public.organizations cross join unnest(array['a1170000-0000-4000-8000-000000000001'::uuid,'a1170000-0000-4000-8000-000000000002'::uuid]) u where slug='jaegun-bupyeong';
create function pg_temp.reserve_ai(p_id integer,p_limits jsonb default '{}'::jsonb,p_hash text default repeat('a',64)) returns jsonb language sql as $$
 select public.service_reserve_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090',('a1170000-0000-4000-8000-'||lpad(p_id::text,12,'0'))::uuid,p_hash,'notice-v1','test-model',100,10,
 '{"rpm":100,"userRpm":60,"tpm":100000,"dailyRequests":1000,"dailyBudgetMicrousd":100000,"concurrency":100}'::jsonb||p_limits,'selfhost');
$$;
select set_config('request.jwt.claims',jsonb_build_object('sub','a1170000-0000-4000-8000-000000000001','role','authenticated','is_anonymous',false,'aud','authenticated','iat',floor(extract(epoch from statement_timestamp())),'exp',floor(extract(epoch from statement_timestamp()+interval '1 hour')),'session_id','a1170000-0000-4000-8000-000000000090')::text,true);
select is(public.get_ai_actor()->>'userId','a1170000-0000-4000-8000-000000000001','actor derives from verified session context');
select is((pg_temp.reserve_ai(10)->>'accepted')::boolean,true,'first reservation accepted');
select is((select service_day from private.ai_usage_requests where request_id='a1170000-0000-4000-8000-000000000010'),(statement_timestamp() at time zone 'Asia/Seoul')::date,'day derived from Seoul server time');
select is(pg_temp.reserve_ai(10)->>'code','request_already_used','same request never dispatches twice');
select throws_ok($$select pg_temp.reserve_ai(10,'{}',repeat('b',64))$$,'23514','ai_request_payload_mismatch','same request changed input denied');
select is(pg_temp.reserve_ai(11,'{"concurrency":1}')->>'code','concurrency_limit','global concurrency includes reservations');
select is(pg_temp.reserve_ai(11,'{"userRpm":1}')->>'code','minute_limit','per-user minute limit');
select is(pg_temp.reserve_ai(11,'{"rpm":1}')->>'code','minute_limit','project minute limit');
select is(pg_temp.reserve_ai(11,'{"tpm":199}')->>'code','token_limit','reserved token upper bounds enforced');
select is(pg_temp.reserve_ai(11,'{"dailyBudgetMicrousd":19}')->>'code','project_daily_limit','atomic project budget includes reserved cost');
select is(pg_temp.reserve_ai(11,'{"dailyRequests":1}')->>'code','project_daily_limit','project daily request ceiling');
select is(public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000091','a1170000-0000-4000-8000-000000000010','released'),false,'another session cannot release reservation');
select is(public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000010','dispatched'),true,'dispatch atomically claims reservation');
select is(public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000010','dispatched'),false,'double dispatch prevented');
select is(public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000010','completed',70,7),true,'actual measured cost settled');
select is(public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000010','released'),false,'completed generation cannot be refunded');
select is((select charged_cost_microusd from private.ai_usage_requests where request_id='a1170000-0000-4000-8000-000000000010'),7::bigint,'settlement no double charge');
select is((pg_temp.reserve_ai(11,'{"dailyBudgetMicrousd":17}')->>'accepted')::boolean,true,'settled difference returned to daily budget');
select public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000011','uncertain');
select is(pg_temp.reserve_ai(12,'{"dailyBudgetMicrousd":26}')->>'code','project_daily_limit','unknown outcome preserves conservative budget');
select pg_temp.reserve_ai(i) from generate_series(12,19) i;
select is(pg_temp.reserve_ai(20)->>'code','user_daily_limit','user capped at ten even when previous request uncertain');
update private.ai_usage_requests set service_day=(statement_timestamp() at time zone 'Asia/Seoul')::date-1,created_at=statement_timestamp()-interval '2 days';
select is((pg_temp.reserve_ai(21)->>'accepted')::boolean,true,'new Seoul day has independent user allowance');
select is(pg_temp.reserve_ai(22,'{"concurrency":1}')->>'code','concurrency_limit','Seoul day rollover never clears still-live project concurrency leases');
-- Expire every still-reserved lease, including prior-day fixture requests 12..19.
-- Moving created_at/service_day above intentionally did not expire their leases.
update private.ai_usage_requests set lease_until=statement_timestamp()-interval '1 second' where status='reserved';
select is((pg_temp.reserve_ai(22,'{"concurrency":1}')->>'accepted')::boolean,true,'expired never-dispatched lease safely released');
select is((select status from private.ai_usage_requests where request_id='a1170000-0000-4000-8000-000000000021'),'released','expired reservation refunded only before dispatch');
select is((select count(*) from private.ai_usage_requests where status='reserved' and lease_until>statement_timestamp()),1::bigint,'exactly the newly accepted request retains a live reservation');
select is((select status from private.ai_usage_requests where request_id='a1170000-0000-4000-8000-000000000011'),'uncertain','expired lease cleanup never refunds already-uncertain provider work');
delete from public.user_consents where user_id='a1170000-0000-4000-8000-000000000001';
select throws_ok($$select pg_temp.reserve_ai(23)$$,'42501','ai_actor_or_current_consent_required','stale consent blocks before idempotency/quota access');
select throws_ok($$select public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000022','dispatched')$$,'42501','ai_actor_or_current_consent_required','consent revocation before dispatch prevents provider send');
select lives_ok($$select public.service_transition_ai('a1170000-0000-4000-8000-000000000001','a1170000-0000-4000-8000-000000000090','a1170000-0000-4000-8000-000000000022','released')$$,'trusted worker may refund pre-dispatch despite revocation');
delete from auth.sessions where id='a1170000-0000-4000-8000-000000000090';
select throws_ok($$select public.get_ai_actor()$$,'42501',null,'revoked session denied');
select * from finish();
rollback;
