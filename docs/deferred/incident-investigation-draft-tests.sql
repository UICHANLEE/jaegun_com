-- Archived draft tests; not an active release suite.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_catalog;
select no_plan();
select ok(not has_function_privilege('anon','public.admin_investigate_incident(uuid,text,timestamptz,timestamptz)','EXECUTE'),'anonymous cannot investigate');
select ok(not has_table_privilege('authenticated','private.incident_investigation_config','UPDATE'),'clients cannot enable investigations or nominate themselves');
select ok(not has_function_privilege('authenticated','private.incident_disclosure_accepted(uuid)','EXECUTE'),'policy helper is not a client bypass');
select ok((select relrowsecurity from pg_class where oid='private.incident_investigation_config'::regclass),'configuration has RLS');
select throws_ok('select public.admin_incident_investigation_status()','42501','operations_admin_required','anonymous status request denied');
insert into auth.users(id,email,raw_user_meta_data)
select ('0f190000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,'incident-'||n||'@example.invalid',jsonb_build_object('display_name','Incident fixture '||n) from generate_series(1,5) n;
insert into public.user_consents(user_id,document_key,document_version,accepted,source)
select p.id,d.document_key,d.version,true,'admin_migration' from public.profiles p cross join public.consent_documents d
where p.id::text like '0f190000-%' and d.required and d.retired_at is null and d.published_at<=statement_timestamp() and d.effective_at<=statement_timestamp();
insert into public.platform_admins(user_id,note) values('0f190000-0000-4000-8000-000000000001','rollback incident fixture'),('0f190000-0000-4000-8000-000000000005','rollback other administrator');
select set_config('incident.org',(select id::text from public.organizations where slug='jaegun-bupyeong'),true);
insert into public.organization_memberships(user_id,organization_id,role,status)
select id,current_setting('incident.org')::uuid,'member','active' from public.profiles where id::text like '0f190000-%' and id not in ('0f190000-0000-4000-8000-000000000001','0f190000-0000-4000-8000-000000000005');
insert into auth.identities(provider_id,user_id,identity_data,provider)
select id::text,id,jsonb_build_object('sub',id::text),'google' from auth.users where id::text like '0f190000-%';
select set_config('incident.now',floor(extract(epoch from statement_timestamp()))::bigint::text,true);
insert into auth.sessions(id,user_id,created_at,updated_at,aal)
select id,id,to_timestamp(current_setting('incident.now')::bigint),to_timestamp(current_setting('incident.now')::bigint),'aal1' from auth.users where id::text like '0f190000-%';
insert into auth.mfa_amr_claims(id,session_id,created_at,updated_at,authentication_method)
select gen_random_uuid(),id,to_timestamp(current_setting('incident.now')::bigint),to_timestamp(current_setting('incident.now')::bigint),'oauth' from auth.users where id::text like '0f190000-%';
create function pg_temp.incident_actor(n integer,oauth boolean default true) returns void language plpgsql as $$
declare actor uuid:=('0f190000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid; stamp bigint:=current_setting('incident.now')::bigint;
begin
 perform set_config('request.jwt.claim.sub',actor::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',actor,'session_id',actor,'role','authenticated','is_anonymous',false,'aud','authenticated','iat',stamp,'exp',stamp+3600,'aal','aal1','amr',jsonb_build_array(jsonb_build_object('method',case when oauth then 'oauth' else 'password' end,'timestamp',stamp)))::text,true);
end $$;
create function pg_temp.investigate(report uuid default '0f190001-0000-4000-8000-000000000001') returns jsonb language sql as $$
 select public.admin_investigate_incident(report,'Specific documented incident safety review',statement_timestamp()-interval '45 minutes',statement_timestamp()-interval '15 minutes')
$$;
select pg_temp.incident_actor(1);
set local role authenticated;
select is(public.admin_incident_investigation_status()->>'enabled','false','dormant by default even for administrator');
select throws_ok('select pg_temp.investigate()','42501','incident_investigation_not_enabled','existing administrator cannot bypass disabled policy');
reset role;
-- Future disclosure fixture is NOT published or activated for real users.
-- Core five-document policy remains untouched throughout this transaction.
insert into public.consent_documents(document_key,version,locale,title,document_url,content_sha256,required,published_at,effective_at)
values('community_guidelines','incident-review-2026-10-19-v1','test','Rollback disclosure fixture','/test-only-incident-policy',repeat('a',64),false,statement_timestamp()-interval '1 hour',statement_timestamp()-interval '1 hour');
update private.incident_investigation_config set enabled=true,operator_id='0f190000-0000-4000-8000-000000000001',document_version='incident-review-2026-10-19-v1',content_sha256=repeat('a',64),enabled_after=statement_timestamp()-interval '1 hour';
select ok(not private.incident_disclosure_accepted('0f190000-0000-4000-8000-000000000001'),'unpublished/unaccepted new notice still fails closed');
set local role authenticated;
select throws_ok('select pg_temp.investigate()','42501','incident_investigation_not_enabled','operator assignment alone cannot activate content reads');
reset role;
-- Simulate future disclosure acceptance ONLY for this newly-created helper in
-- this rollback transaction. No existing production authorization function is
-- replaced. Real disclosure publication/consent rollout is not verified here.
create or replace function private.incident_disclosure_accepted(p_user_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select private.has_current_required_consents(p_user_id) and p_user_id is not null and p_user_id<>'0f190000-0000-4000-8000-000000000004'::uuid
$$;
insert into public.conversations(id,organization_id,participant_low,participant_high,created_by)
values('0f190002-0000-4000-8000-000000000001',current_setting('incident.org')::uuid,'0f190000-0000-4000-8000-000000000002','0f190000-0000-4000-8000-000000000003','0f190000-0000-4000-8000-000000000002'),
 ('0f190002-0000-4000-8000-000000000002',current_setting('incident.org')::uuid,'0f190000-0000-4000-8000-000000000002','0f190000-0000-4000-8000-000000000004','0f190000-0000-4000-8000-000000000002');
insert into public.messages(id,conversation_id,sender_id,body,created_at,deleted_at)
values('0f190003-0000-4000-8000-000000000001','0f190002-0000-4000-8000-000000000001','0f190000-0000-4000-8000-000000000003','Reported message',statement_timestamp()-interval '30 minutes',null),
 ('0f190003-0000-4000-8000-000000000002','0f190002-0000-4000-8000-000000000001','0f190000-0000-4000-8000-000000000002','Relevant reply',statement_timestamp()-interval '29 minutes',null),
 ('0f190003-0000-4000-8000-000000000003','0f190002-0000-4000-8000-000000000002','0f190000-0000-4000-8000-000000000004','Unrelated room secret',statement_timestamp()-interval '29 minutes',null),
 ('0f190003-0000-4000-8000-000000000004','0f190002-0000-4000-8000-000000000001','0f190000-0000-4000-8000-000000000003','Deleted body must not return',statement_timestamp()-interval '28 minutes',statement_timestamp()-interval '20 minutes');
insert into public.content_reports(id,reporter_id,organization_id,target_type,target_id,reported_user_id,reason_code,evidence_snapshot,created_at)
values('0f190001-0000-4000-8000-000000000001','0f190000-0000-4000-8000-000000000002',current_setting('incident.org')::uuid,'message','0f190003-0000-4000-8000-000000000001','0f190000-0000-4000-8000-000000000003','harassment','{"body_excerpt":"Submitted report evidence"}',statement_timestamp()-interval '29 minutes');
create temporary table incident_results(value jsonb);
grant all on incident_results to authenticated;
select pg_temp.incident_actor(4);
set local role authenticated;
select throws_ok('select pg_temp.investigate()','42501','operations_admin_required','ordinary member cannot investigate');
select pg_temp.incident_actor(5);
select throws_ok('select pg_temp.investigate()','42501','incident_investigation_not_enabled','a second platform administrator is not the designated operator');
select pg_temp.incident_actor(1,false);
select throws_ok('select pg_temp.investigate()','42501',null,'fresh server-bound Google proof is required');
select pg_temp.incident_actor(1);
select throws_ok($$select public.admin_investigate_incident(null,'short',now(),now())$$,'22023','investigation_reason_required','reason validation cannot be bypassed');
select throws_ok($$select public.admin_investigate_incident(null,'Specific safety investigation reason',now()-interval '2 days',now())$$,'22023','investigation_window_invalid','over-24-hour request denied');
select throws_ok($$select public.admin_investigate_incident(null,'Specific safety investigation reason','-infinity',now())$$,'22023','investigation_window_invalid','infinite timestamp denied');
select throws_ok($$select public.admin_investigate_incident(null,'Specific safety investigation reason',now(),now()+interval '1 hour')$$,'22023','investigation_window_invalid','future window denied');
select throws_ok('select pg_temp.investigate(gen_random_uuid())','42501','incident_unavailable_or_conflicted','unknown report cannot open an arbitrary room');
select lives_ok('insert into incident_results select pg_temp.investigate()','operator reads bounded reported conversation after simulated disclosure acceptance');
select is((select jsonb_array_length(value->'messages') from incident_results),3,'other conversation never included');
select is((select value#>>'{messages,2,body}' from incident_results),null,'deleted body never returned even if physically retained');
select is((select value#>>'{submitted_evidence,body}' from incident_results),'Submitted report evidence','submitted snapshot is distinguished from deleted-body recovery');
select ok((select not (value::text like '%Unrelated room secret%') and not (value::text like '%Deleted body must not return%') from incident_results),'unrelated and deleted contents excluded');
select ok((select value->'author' ?& array['id','display_name','church'] and not (value->'author' ? 'email') from incident_results),'minimum author projection');
select ok((select (value->>'view_ttl_seconds')::numeric between 0 and 60 from incident_results),'transient display lifetime bounded to 60 seconds');
reset role;
select is((select count(*) from public.audit_logs where action='operations.incident_investigated' and entity_id='0f190001-0000-4000-8000-000000000001'),1::bigint,'successful read records its exact case and reason');
select is((select count(*) from public.conversations where participant_low='0f190000-0000-4000-8000-000000000001' or participant_high='0f190000-0000-4000-8000-000000000001'),0::bigint,'investigation never joins administrator into a room');
update public.content_reports set status='reviewing',reporter_id='0f190000-0000-4000-8000-000000000001' where id='0f190001-0000-4000-8000-000000000001';
set local role authenticated;
select throws_ok('select pg_temp.investigate()','42501','incident_unavailable_or_conflicted','operator cannot investigate own reported incident');
reset role;
do $tap_gate$
declare lines text[];
begin
 select array_agg(line) into lines from finish() line;
 if coalesce(cardinality(lines),0)<>1 or lines[1] !~ '^1\.\.[1-9][0-9]*$' then
  raise exception 'incident_pgtap_failed' using detail=array_to_string(lines,E'\n');
 end if;
 perform set_config('test.incident_plan',lines[1],true);
end $tap_gate$;
select current_setting('test.incident_plan') as passed_plan;
rollback;
