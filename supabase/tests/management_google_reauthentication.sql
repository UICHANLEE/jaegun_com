-- Synthetic Auth identities, sessions and AMR records disappear at rollback.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_catalog;
select no_plan();
create temporary table google_proof_fixture as select gen_random_uuid() actor,gen_random_uuid() session,
 floor(extract(epoch from statement_timestamp()))::bigint issued;
insert into auth.users(id,email,raw_user_meta_data)
select actor,actor::text||'@reauth-regression.invalid','{"display_name":"Google proof regression"}' from google_proof_fixture;
insert into auth.identities(provider_id,user_id,identity_data,provider)
select actor::text,actor,jsonb_build_object('sub',actor::text),'google' from google_proof_fixture;
insert into auth.sessions(id,user_id,created_at,updated_at,aal)
select session,actor,to_timestamp(issued),to_timestamp(issued),'aal1' from google_proof_fixture;
insert into auth.mfa_amr_claims(id,session_id,created_at,updated_at,authentication_method)
select gen_random_uuid(),session,to_timestamp(issued),to_timestamp(issued),'oauth' from google_proof_fixture;
alter table google_proof_fixture add column claims jsonb;
update google_proof_fixture set claims=jsonb_build_object('sub',actor,'session_id',session,'role','authenticated',
 'is_anonymous',false,'aud','authenticated','iat',issued,'exp',issued+3600,'aal','aal1',
 'amr',jsonb_build_array(jsonb_build_object('method','oauth','timestamp',issued)));
create function pg_temp.google_expiry(claims jsonb) returns timestamptz language plpgsql as $$ begin
 perform set_config('request.jwt.claim.sub','',true);
 perform set_config('request.jwt.claims',claims::text,true);
 return private.sensitive_action_auth_expiry();
end; $$;
create function pg_temp.google_require(claims jsonb) returns void language plpgsql as $$ begin
 perform pg_temp.google_expiry(claims);
 perform private.require_aal2('regression_sensitive_operation');
end; $$;
select is(pg_temp.google_expiry(claims),to_timestamp(issued+300),'fresh Auth-owned Google proof expires at exactly OAuth timestamp plus five minutes') from google_proof_fixture;
select lives_ok(format('select pg_temp.google_require(%L::jsonb)',claims::text),'fresh Google proof permits sensitive operation') from google_proof_fixture;
create temporary table google_invalid_cases(label text,claims jsonb);
insert into google_invalid_cases
select c.label,c.claims from google_proof_fixture f cross join lateral (values
 ('expired Google proof',jsonb_set(f.claims,'{amr}',jsonb_build_array(jsonb_build_object('method','oauth','timestamp',issued-301)))),
 ('future OAuth timestamp',jsonb_set(f.claims,'{amr}',jsonb_build_array(jsonb_build_object('method','oauth','timestamp',issued+1)))),
 ('password authentication',jsonb_set(f.claims,'{amr}',jsonb_build_array(jsonb_build_object('method','password','timestamp',issued)))),
 ('AMR without method',jsonb_set(f.claims,'{amr}',jsonb_build_array(jsonb_build_object('timestamp',issued)))),
 ('missing AMR',f.claims-'amr'),
 ('AAL2 without Google',jsonb_set(jsonb_set(f.claims,'{aal}','"aal2"'),'{amr}','[]')),
 ('malformed session UUID',jsonb_set(f.claims,'{session_id}','"invalid-session"')),
 ('different actor',jsonb_set(f.claims,'{sub}',to_jsonb(gen_random_uuid()))),
 ('anonymous role',jsonb_set(f.claims,'{role}','"anon"')),
 ('missing role',f.claims-'role'),('missing audience',f.claims-'aud'),
 ('anonymous Auth identity',jsonb_set(f.claims,'{is_anonymous}','true')),
 ('expired JWT',jsonb_set(f.claims,'{exp}',to_jsonb(issued-1))),
 ('future JWT',jsonb_set(f.claims,'{iat}',to_jsonb(issued+1))),
 ('OAuth timestamp not owned by Auth AMR',jsonb_set(f.claims,'{amr}',jsonb_build_array(jsonb_build_object('method','oauth','timestamp',issued-1)))),
 ('editable metadata and token refresh',jsonb_set(f.claims,'{amr}',jsonb_build_array(jsonb_build_object('method','token_refresh','timestamp',issued)))||'{"user_metadata":{"reauthenticated":true,"provider":"google"}}'::jsonb)
 ) c(label,claims);
select is(pg_temp.google_expiry(claims),null::timestamptz,label||' has no proof expiry') from google_invalid_cases order by label;
select throws_ok(format('select pg_temp.google_require(%L::jsonb)',claims::text),'42501',
 'recent_google_authentication_required:regression_sensitive_operation',label||' cannot authorize mutation') from google_invalid_cases order by label;
select is(pg_temp.google_expiry(jsonb_set(claims,'{exp}',to_jsonb(issued+90))),to_timestamp(issued+90),'shorter signed JWT expiry caps Google proof lifetime') from google_proof_fixture;
update auth.sessions set not_after=to_timestamp(f.issued+120) from google_proof_fixture f where id=f.session;
select is(pg_temp.google_expiry(claims),to_timestamp(issued+120),'shorter Auth-owned session lifetime caps Google proof') from google_proof_fixture;
update auth.sessions set not_after=to_timestamp(f.issued-1) from google_proof_fixture f where id=f.session;
select is(pg_temp.google_expiry(claims),null::timestamptz,'expired live Auth session invalidates fresh Google claim') from google_proof_fixture;
update auth.sessions set not_after=null,aal='aal2' from google_proof_fixture f where id=f.session;
select is(pg_temp.google_expiry(jsonb_set(claims,'{aal}','"aal2"')),to_timestamp(issued+300),'enrolled MFA cannot extend Google proof lifetime') from google_proof_fixture;
select is(pg_temp.google_expiry(jsonb_set(jsonb_set(claims,'{aal}','"aal2"'),'{amr}','[]')),null::timestamptz,'actual AAL2 Auth session without Google remains denied') from google_proof_fixture;
select pg_temp.google_expiry(claims) from google_proof_fixture;
select throws_ok('select public.get_sensitive_action_auth_status()','42501','current_required_consents_required','proof status still requires current legal consent');
select ok(not has_function_privilege('anon','public.get_sensitive_action_auth_status()','execute'),'anonymous status execution denied');
select ok(not has_function_privilege('authenticated','private.sensitive_action_auth_expiry()','execute'),'private Auth proof primitive is not exposed');
update auth.identities set provider='github' where user_id=(select actor from google_proof_fixture) and provider='google';
select is(pg_temp.google_expiry(claims),null::timestamptz,'non-Google identity cannot authorize OAuth AMR') from google_proof_fixture;
update auth.identities set provider='google' where user_id=(select actor from google_proof_fixture) and provider='github';
insert into auth.identities(provider_id,user_id,identity_data,provider)
select actor::text,actor,jsonb_build_object('sub',actor::text),'github' from google_proof_fixture;
select is(pg_temp.google_expiry(claims),null::timestamptz,'ambiguous OAuth providers cannot masquerade as Google') from google_proof_fixture;
select * from finish();
rollback;
