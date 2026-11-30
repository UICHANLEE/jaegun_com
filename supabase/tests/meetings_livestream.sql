begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_catalog;
select no_plan();
select ok(not has_table_privilege('authenticated','public.app_meetings','SELECT,INSERT,UPDATE,DELETE'),'meeting raw access revoked');
select ok(not has_table_privilege('authenticated','public.meeting_admissions','SELECT,INSERT,UPDATE,DELETE'),'admission raw access revoked');
select ok(not has_table_privilege('authenticated','public.church_livestreams','SELECT,INSERT,UPDATE,DELETE'),'broadcast raw access revoked');
select ok(not has_table_privilege('authenticated','public.live_amen_messages','SELECT,INSERT,UPDATE,DELETE'),'Amen raw access revoked');
select ok(not has_function_privilege('authenticated','public.service_meeting_host_check(text,uuid)','EXECUTE'),'host introspection service-only');
select ok(not has_function_privilege('anon','public.meeting_entry(uuid,uuid)','EXECUTE'),'anonymous entry denied');
select ok(not has_function_privilege('anon','public.church_live_status(uuid)','EXECUTE'),'anonymous home status denied');
select ok((select bool_and(relrowsecurity) from pg_class where oid in('public.app_meetings'::regclass,'public.meeting_admissions'::regclass,'public.church_livestreams'::regclass,'public.live_amen_messages'::regclass)),'all new tables use RLS');
select is(private.youtube_video_id('https://youtu.be/Abcdef12_-3?si=abc'),'Abcdef12_-3','short URL canonical ID');
select is(private.youtube_video_id('https://www.youtube.com/watch?v=Abcdef12_-3&feature=share'),'Abcdef12_-3','watch URL canonical ID');
select is(private.youtube_video_id('https://youtube.com/live/Abcdef12_-3'),'Abcdef12_-3','live URL canonical ID');
select throws_ok($$select private.youtube_video_id('https://youtube.com.evil.invalid/watch?v=Abcdef12_-3')$$,'22023','invalid_youtube_url','suffix host rejected');
select throws_ok($$select private.youtube_video_id('https://youtube.com@evil.invalid/watch?v=Abcdef12_-3')$$,'22023','invalid_youtube_url','userinfo host rejected');
select throws_ok($$select private.youtube_video_id('http://youtube.com/watch?v=Abcdef12_-3')$$,'22023','invalid_youtube_url','HTTPS required');
select throws_ok($$select private.youtube_video_id('https://www.youtube.com/watch?v=Abcdef12_-3oops')$$,'22023','invalid_youtube_url','ID length enforced');
insert into auth.users(id,email,raw_user_meta_data) values
('ee150000-0000-4000-8000-000000000001','meeting-a@example.invalid','{"display_name":"Meeting A"}'),
('ee150000-0000-4000-8000-000000000002','meeting-b@example.invalid','{"display_name":"Meeting B"}'),
('ee150000-0000-4000-8000-000000000003','meeting-c@example.invalid','{"display_name":"Meeting C"}');
insert into public.user_consents(user_id,document_key,document_version,accepted,source)
select p.id,d.document_key,d.version,true,'admin_migration' from public.profiles p cross join public.consent_documents d
where p.id in('ee150000-0000-4000-8000-000000000001','ee150000-0000-4000-8000-000000000002','ee150000-0000-4000-8000-000000000003')
and d.required and d.retired_at is null and d.published_at<=statement_timestamp() and d.effective_at<=statement_timestamp();
update public.organizations set status='active' where slug='jaegun-bupyeong';
create temporary table meeting_fixture as select id org from public.organizations where slug='jaegun-bupyeong';
insert into public.organization_memberships(user_id,organization_id,role,status)
select uid,org,'member','active' from meeting_fixture cross join unnest(array['ee150000-0000-4000-8000-000000000001'::uuid,'ee150000-0000-4000-8000-000000000002'::uuid,'ee150000-0000-4000-8000-000000000003'::uuid]) uid;
insert into public.community_channels(id,organization_id,owner_id,name,visibility)
select 'ee150000-0000-4000-8000-000000000010',org,'ee150000-0000-4000-8000-000000000001','Meeting fixture','private' from meeting_fixture;
insert into public.channel_members(channel_id,user_id,status,role) values
('ee150000-0000-4000-8000-000000000010','ee150000-0000-4000-8000-000000000001','active','manager'),
('ee150000-0000-4000-8000-000000000010','ee150000-0000-4000-8000-000000000002','active','member');
select set_config('request.jwt.claim.sub','ee150000-0000-4000-8000-000000000001',true);
select lives_ok($$select public.meeting_command('create','ee150000-0000-4000-8000-000000000020',jsonb_build_object('expectedActorId','ee150000-0000-4000-8000-000000000001','organizationId',org,'channelId','ee150000-0000-4000-8000-000000000010','title','Private meeting')) from meeting_fixture$$,'exact channel participant creates meeting');
select lives_ok($$select public.meeting_command('create','ee150000-0000-4000-8000-000000000020',jsonb_build_object('expectedActorId','ee150000-0000-4000-8000-000000000001','organizationId',org,'channelId','ee150000-0000-4000-8000-000000000010','title','Private meeting')) from meeting_fixture$$,'create retry idempotent');
select ok((select room ~ '^jg-[a-f0-9]{64}$' from public.app_meetings where id='ee150000-0000-4000-8000-000000000020'),'room generated server-side from two independent UUIDv4 values');
select ok(not ((public.meeting_snapshot((select org from meeting_fixture))->'meetings'->0) ? 'room'),'snapshot never leaks room transport secret');
select lives_ok($$select public.meeting_entry('ee150000-0000-4000-8000-000000000020','ee150000-0000-4000-8000-000000000001')$$,'creator admitted');
select set_config('request.jwt.claim.sub','ee150000-0000-4000-8000-000000000003',true);
insert into public.platform_admins(user_id,note) values('ee150000-0000-4000-8000-000000000003','rollback meeting fixture');
select is(jsonb_array_length(public.meeting_snapshot((select org from meeting_fixture))->'meetings'),0,'same church nonparticipant cannot discover private meeting');
select throws_ok($$select public.meeting_command('request','ee150000-0000-4000-8000-000000000020','{"expectedActorId":"ee150000-0000-4000-8000-000000000003"}')$$,'42501','meeting_access_denied','nonparticipant cannot request access');
select set_config('request.jwt.claim.sub','ee150000-0000-4000-8000-000000000002',true);
select lives_ok($$select public.meeting_command('request','ee150000-0000-4000-8000-000000000020','{"expectedActorId":"ee150000-0000-4000-8000-000000000002"}')$$,'participant enters waiting room');
select throws_ok($$select public.meeting_entry('ee150000-0000-4000-8000-000000000020','ee150000-0000-4000-8000-000000000002')$$,'42501','meeting_entry_denied','waiting is not admission');
select throws_ok($$select public.meeting_command('end','ee150000-0000-4000-8000-000000000020','{"expectedActorId":"ee150000-0000-4000-8000-000000000002"}')$$,'42501','meeting_manager_required','ordinary participant cannot end meeting');
select set_config('request.jwt.claim.sub','ee150000-0000-4000-8000-000000000001',true);
select lives_ok($$select public.meeting_command('admit','ee150000-0000-4000-8000-000000000020','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","userId":"ee150000-0000-4000-8000-000000000002","revision":1}')$$,'manager admits request');
select ok((public.service_meeting_host_check((select room from public.app_meetings where id='ee150000-0000-4000-8000-000000000020'),'ee150000-0000-4000-8000-000000000002')->>'allowed')::boolean,'host grant checks admission');
update public.channel_members set role='manager' where channel_id='ee150000-0000-4000-8000-000000000010' and user_id='ee150000-0000-4000-8000-000000000002';
select ok((public.service_meeting_host_check((select room from public.app_meetings where id='ee150000-0000-4000-8000-000000000020'),'ee150000-0000-4000-8000-000000000002')->>'moderator')::boolean,'current channel manager receives live moderator authority');
update public.channel_members set role='member' where channel_id='ee150000-0000-4000-8000-000000000010' and user_id='ee150000-0000-4000-8000-000000000002';
select is(public.service_meeting_host_check((select room from public.app_meetings where id='ee150000-0000-4000-8000-000000000020'),'ee150000-0000-4000-8000-000000000002'),'{"allowed":true,"moderator":false}'::jsonb,'demoted channel manager may remain admitted but cannot moderate');
select set_config('request.jwt.claim.sub','ee150000-0000-4000-8000-000000000002',true);
select throws_ok($$select public.meeting_command('end','ee150000-0000-4000-8000-000000000020','{"expectedActorId":"ee150000-0000-4000-8000-000000000002","revision":2}')$$,'42501','meeting_manager_required','demoted but admitted channel member cannot perform moderator command');
select set_config('request.jwt.claim.sub','ee150000-0000-4000-8000-000000000001',true);
select throws_ok($$select public.meeting_command('revoke','ee150000-0000-4000-8000-000000000020','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","userId":"ee150000-0000-4000-8000-000000000002","revision":1}')$$,'40001','meeting_revision_conflict','stale manager mutation cannot overwrite admission');
delete from public.channel_members where channel_id='ee150000-0000-4000-8000-000000000010' and user_id='ee150000-0000-4000-8000-000000000002';
select ok(not (public.service_meeting_host_check((select room from public.app_meetings where id='ee150000-0000-4000-8000-000000000020'),'ee150000-0000-4000-8000-000000000002')->>'allowed')::boolean,'membership removal revokes existing host grant');
update public.app_meetings set expires_at=now()-interval '1 second' where id='ee150000-0000-4000-8000-000000000020';
select ok(not (public.service_meeting_host_check((select room from public.app_meetings where id='ee150000-0000-4000-8000-000000000020'),'ee150000-0000-4000-8000-000000000001')->>'allowed')::boolean,'meeting expiry revokes current host admission');
update public.app_meetings set expires_at=now()+interval '1 hour' where id='ee150000-0000-4000-8000-000000000020';
select lives_ok($$select public.meeting_command('end','ee150000-0000-4000-8000-000000000020','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","revision":2}')$$,'manager ends meeting');
select is(public.service_meeting_host_check((select room from public.app_meetings where id='ee150000-0000-4000-8000-000000000020'),'ee150000-0000-4000-8000-000000000001'),'{"allowed":false,"moderator":false}'::jsonb,'end revokes creator admission and moderation');
select ok(not private.can_broadcast_church((select org from meeting_fixture),'ee150000-0000-4000-8000-000000000001'),'channel management does not confer church broadcast rights');
select ok(not private.meeting_scope_allowed((select org from meeting_fixture),null,'ee150000-0000-4000-8000-000000000001',(select id from public.governance_scopes where scope_type='general_assembly')),'church channel manager does not inherit upper executive scope');
select throws_ok($$select public.church_live_command(org,'start','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","url":"https://youtu.be/Abcdef12_-3","title":"Live","rightsConfirmed":true,"revision":0}') from meeting_fixture$$,'42501','church_broadcaster_required','member cannot broadcast');
insert into public.church_livestreams(organization_id,video_id,title,state,updated_by)
select org,'Abcdef12_-3','Live fixture','live','ee150000-0000-4000-8000-000000000001' from meeting_fixture;
select lives_ok($$select public.church_live_command(org,'amen','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","id":"ee150000-0000-4000-8000-000000000030","body":"아멘"}') from meeting_fixture$$,'live scoped Amen sends');
select is(public.church_live_status((select org from meeting_fixture))->'stream'->>'title','Live fixture','lightweight home status returns active title');
select ok(not (public.church_live_status((select org from meeting_fixture)) ? 'messages'),'home status never reads or returns Amen messages');
select lives_ok($$select public.church_live_command(org,'amen','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","id":"ee150000-0000-4000-8000-000000000030","body":"아멘"}') from meeting_fixture$$,'Amen retry idempotent');
select is((select count(*)::integer from public.live_amen_messages),1,'no duplicate Amen');
update public.church_livestreams set state='paused' where organization_id=(select org from meeting_fixture);
select throws_ok($$select public.church_live_command(org,'amen','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","id":"ee150000-0000-4000-8000-000000000031","body":"아멘"}') from meeting_fixture$$,'22023','broadcast_not_live','paused broadcast stops chat');
select is(public.church_live_status((select org from meeting_fixture))->'stream','null'::jsonb,'paused broadcast absent from home status');
update public.organization_memberships set role='executive' where user_id='ee150000-0000-4000-8000-000000000001';
insert into public.governance_office_assignments(scope_id,user_id,service_year,office_code)
select id,'ee150000-0000-4000-8000-000000000001',private.current_service_year(),'president' from public.governance_scopes where organization_id=(select org from meeting_fixture) and scope_type='church';
select ok(private.can_broadcast_church((select org from meeting_fixture),'ee150000-0000-4000-8000-000000000001'),'exact current church president may broadcast');
insert into auth.identities(provider_id,user_id,identity_data,provider)
values('ee150000-0000-4000-8000-000000000001','ee150000-0000-4000-8000-000000000001','{"sub":"ee150000-0000-4000-8000-000000000001"}','google');
insert into auth.sessions(id,user_id,created_at,updated_at,aal)
values('ee150000-0000-4000-8000-000000000090','ee150000-0000-4000-8000-000000000001',statement_timestamp(),statement_timestamp(),'aal1');
select set_config('request.jwt.claims',jsonb_build_object('sub','ee150000-0000-4000-8000-000000000001','session_id','ee150000-0000-4000-8000-000000000090','role','authenticated','is_anonymous',false,'aud','authenticated','iat',floor(extract(epoch from statement_timestamp())),'exp',floor(extract(epoch from statement_timestamp()))+3600,'aal','aal1','amr','[]'::jsonb)::text,true);
select throws_ok($$select public.church_live_command(org,'resume','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","revision":1}') from meeting_fixture$$,'42501','recent_google_authentication_required:church_live_control','office alone cannot bypass recent Google proof');
insert into auth.mfa_amr_claims(id,session_id,created_at,updated_at,authentication_method)
values(gen_random_uuid(),'ee150000-0000-4000-8000-000000000090',statement_timestamp(),statement_timestamp(),'oauth');
select set_config('request.jwt.claims',jsonb_build_object('sub','ee150000-0000-4000-8000-000000000001','session_id','ee150000-0000-4000-8000-000000000090','role','authenticated','is_anonymous',false,'aud','authenticated','iat',floor(extract(epoch from statement_timestamp())),'exp',floor(extract(epoch from statement_timestamp()))+3600,'aal','aal1','amr',jsonb_build_array(jsonb_build_object('method','oauth','timestamp',floor(extract(epoch from statement_timestamp())))))::text,true);
select throws_ok($$select public.church_live_command(org,'start','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","url":"https://youtu.be/Abcdef12_-3","title":"Live","rightsConfirmed":false,"revision":1}') from meeting_fixture$$,'22023','video_rights_consent_required','broadcast needs explicit video rights confirmation');
select lives_ok($$select public.church_live_command(org,'start','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","url":"https://youtu.be/Abcdef12_-3","title":"Live","rightsConfirmed":true,"revision":1}') from meeting_fixture$$,'current office plus recent Google proof starts broadcast');
select throws_ok($$select public.church_live_command(org,'stop','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","revision":1}') from meeting_fixture$$,'40001','live_revision_conflict','stale broadcaster mutation rejected');
select lives_ok($$select public.church_live_command(org,'stop','{"expectedActorId":"ee150000-0000-4000-8000-000000000001","revision":2}') from meeting_fixture$$,'authorized panic stop');
delete from public.user_consents where user_id='ee150000-0000-4000-8000-000000000001';
select throws_ok($$select public.church_live_snapshot((select org from meeting_fixture))$$,'42501','current_required_consents_required','stale consent revokes live');
select throws_ok($$select public.church_live_status((select org from meeting_fixture))$$,'42501','current_required_consents_required','home status requires current consent');
select * from finish();
rollback;
