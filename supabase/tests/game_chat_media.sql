begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_catalog;
select no_plan();
select ok(not has_table_privilege('authenticated','private.whisper_attachments','SELECT'),'no raw attachment grants');
select ok(not has_table_privilege('authenticated','private.whisper_media_reviews','SELECT'),'no raw operator lease grants');
create function pg_temp.whisper_tap(line text) returns text language plpgsql as $$
begin
 if line like 'not ok%' then perform set_config('test.whisper_failures',coalesce(current_setting('test.whisper_failures',true),'')||E'\n'||line,true); end if;
 return line;
end $$;
select pg_temp.whisper_tap(ok(not has_table_privilege('authenticated','private.whisper_messages','SELECT'),'no raw message access'));
select pg_temp.whisper_tap(ok(not has_table_privilege('authenticated','private.whisper_deleted_evidence','SELECT'),'archive has no client grants'));
select pg_temp.whisper_tap(ok(not has_function_privilege('anon','public.game_whisper(text,uuid,uuid,uuid,jsonb)','EXECUTE'),'anonymous cannot invoke whisper'));
select pg_temp.whisper_tap(ok(not has_function_privilege('authenticated','private.purge_expired_whisper_evidence()','EXECUTE'),'clients cannot run cleanup'));
select pg_temp.whisper_tap(is((select count(*) from cron.job where jobname='jaegun-whisper-evidence-expiry'),1::bigint,'one cleanup schedule'));
select set_config('whisper.legacy_count',(select count(*)::text from public.messages),true);
insert into auth.users(id,email,raw_user_meta_data)
select ('0f200000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,'whisper-'||n||'@example.invalid',jsonb_build_object('display_name','Whisper fixture '||n) from generate_series(1,5) n;
insert into public.user_consents(user_id,document_key,document_version,accepted,source)
select p.id,d.document_key,d.version,true,'admin_migration' from public.profiles p cross join public.consent_documents d
where p.id::text like '0f200000-%' and d.required and d.retired_at is null and d.published_at<=statement_timestamp() and d.effective_at<=statement_timestamp();
insert into public.platform_admins(user_id,note) values('0f200000-0000-4000-8000-000000000001','rollback whisper creator'),('0f200000-0000-4000-8000-000000000005','rollback unrelated administrator');
update public.organizations set status='active' where slug='jaegun-bupyeong';
select set_config('whisper.org',(select id::text from public.organizations where slug='jaegun-bupyeong'),true);
insert into public.organization_memberships(user_id,organization_id,role,status)
select id,current_setting('whisper.org')::uuid,'member','active' from public.profiles where id::text like '0f200000-%';
insert into auth.identities(provider_id,user_id,identity_data,provider)
select id::text,id,jsonb_build_object('sub',id::text),'google' from auth.users where id::text like '0f200000-%';
select set_config('whisper.now',floor(extract(epoch from statement_timestamp()))::bigint::text,true);
insert into auth.sessions(id,user_id,created_at,updated_at,aal)
select id,id,to_timestamp(current_setting('whisper.now')::bigint),to_timestamp(current_setting('whisper.now')::bigint),'aal1' from auth.users where id::text like '0f200000-%';
insert into auth.mfa_amr_claims(id,session_id,created_at,updated_at,authentication_method)
select gen_random_uuid(),id,to_timestamp(current_setting('whisper.now')::bigint),to_timestamp(current_setting('whisper.now')::bigint),'oauth' from auth.users where id::text like '0f200000-%';
create function pg_temp.whisper_actor(actor uuid,oauth boolean default true) returns void language plpgsql as $$
declare stamp bigint:=current_setting('whisper.now')::bigint;
begin
 perform set_config('request.jwt.claim.sub',actor::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',actor,'session_id',actor,'role','authenticated','is_anonymous',false,'aud','authenticated','iat',stamp,'exp',stamp+3600,'aal','aal1','amr',jsonb_build_array(jsonb_build_object('method',case when oauth then 'oauth' else 'password' end,'timestamp',stamp)))::text,true);
end $$;
create function pg_temp.whisper_call(action text,room uuid default null,payload jsonb default '{}'::jsonb) returns jsonb language sql as $$
 select public.game_whisper(action,auth.uid(),'0f200001-0000-4000-8000-000000000001',room,payload)
$$;
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('create',null,'{}')$$,'42501','operations_admin_required','member cannot create operator-controlled session'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000001',false);
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('create',null,'{}')$$,'42501',null,'management mutation requires fresh Google proof'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000001');
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('create',null,'{}')$$,'22023','whisper_ppt_setup_required','PPT operator attestation cannot be omitted'));
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('create',null,jsonb_build_object('title','Game fixture','ppt_version','PPT fixture v1','organization_id',current_setting('whisper.org'),'ppt_explained',true))$$,'create a new explicit game'));
select pg_temp.whisper_tap(throws_ok($$select public.game_whisper('list','0f200000-0000-4000-8000-000000000002')$$,'42501','whisper_access_denied','expected actor cannot be switched'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000002');
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('join',null,'{"accepted":false}')$$,'42501','whisper_ppt_confirmation_required','no automatic participant acknowledgement'));
reset role;
select set_config('whisper.notice',(select notice from private.whisper_games where id='0f200001-0000-4000-8000-000000000001'),true);
set local role authenticated;
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('join',null,jsonb_build_object('accepted',true,'ppt_version','PPT fixture v1','notice',current_setting('whisper.notice')))$$,'participant self-acknowledges exact PPT and notice'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000003');
select pg_temp.whisper_call('join',null,jsonb_build_object('accepted',true,'ppt_version','PPT fixture v1','notice',current_setting('whisper.notice')));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000004');
select pg_temp.whisper_call('join',null,jsonb_build_object('accepted',true,'ppt_version','PPT fixture v1','notice',current_setting('whisper.notice')));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000001');
select pg_temp.whisper_tap(is(pg_temp.whisper_call('match')->>'pairs_created','1','three accepted players create exactly one pair'));
select pg_temp.whisper_tap(is(pg_temp.whisper_call('match')->>'pairs_created','0','duplicate matching does not rematch existing players'));
select pg_temp.whisper_tap(is(pg_temp.whisper_call('match')->>'waiting','1','odd participant remains waiting'));
reset role;
select set_config('whisper.room',(select id::text from private.whisper_rooms where game_id='0f200001-0000-4000-8000-000000000001'),true);
select set_config('whisper.speaker',(select min(user_id::text) from private.whisper_players where room_id=current_setting('whisper.room')::uuid),true);
select set_config('whisper.other',(select max(user_id::text) from private.whisper_players where room_id=current_setting('whisper.room')::uuid),true);
select set_config('whisper.outsider',(select user_id::text from private.whisper_players where game_id='0f200001-0000-4000-8000-000000000001' and room_id is null),true);
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
set local role authenticated;
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,'{"id":"0f200002-0000-4000-8000-000000000001","body":"Game-only secret"}')$$,'participant sends one scoped message'));
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,'{"id":"0f200002-0000-4000-8000-000000000001","body":"Game-only secret"}')$$,'retry is idempotent'));
select pg_temp.whisper_tap(is(jsonb_array_length(pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)->'messages'),1,'retry did not duplicate message'));
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,'{"id":"0f200002-0000-4000-8000-000000000001","body":"Different content"}')$$,'23505','whisper_operation_conflict','reusing nonce for different content rejected'));
select pg_temp.whisper_actor(current_setting('whisper.outsider')::uuid);
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)$$,'42501','whisper_access_denied','unmatched participant cannot read another pair'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000005');
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('operator_read',current_setting('whisper.room')::uuid,'{"reason":"Review game progress evidence"}')$$,'42501','whisper_operator_required','other administrator cannot read this game'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000001');
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('operator_read',current_setting('whisper.room')::uuid,'{"reason":"short"}')$$,'22023','investigation_reason_required','operator read requires reason'));
select pg_temp.whisper_tap(is(pg_temp.whisper_call('operator_read',current_setting('whisper.room')::uuid,'{"reason":"Review game progress evidence"}')#>>'{messages,0,body}','Game-only secret','designated operator reads newly acknowledged game conversation'));
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);

-- Image-only messages, object ownership and room visibility.
select set_config('whisper.media_path',current_setting('whisper.org')||'/whispers/'||current_setting('whisper.room')||'/0f200004-0000-4000-8000-000000000001.png',true);
select set_config('whisper.media_payload',jsonb_build_object('id','0f200002-0000-4000-8000-000000000002','body','',
 'attachments',jsonb_build_array(jsonb_build_object('id','0f200004-0000-4000-8000-000000000001','path',current_setting('whisper.media_path'),'kind','image','mimeType','image/png','byteSize',1024,'fileName','사진.png')))::text,true);
select pg_temp.whisper_tap(lives_ok($$insert into storage.objects(bucket_id,name,owner_id,metadata) values('community-media',current_setting('whisper.media_path'),auth.uid()::text,'{"mimetype":"image/png","size":1024}')$$,'participant uploads exact room image'));
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),1::bigint,'uploader can read genuinely unattached bytes'));
select pg_temp.whisper_actor(current_setting('whisper.other')::uuid);
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),0::bigint,'other participant cannot read unattached bytes'));
select pg_temp.whisper_actor(current_setting('whisper.outsider')::uuid);
select pg_temp.whisper_tap(throws_ok($$insert into storage.objects(bucket_id,name,owner_id,metadata) values('community-media',replace(current_setting('whisper.media_path'),'000000000001.png','000000000002.png'),auth.uid()::text,'{"mimetype":"image/png","size":1024}')$$,'42501',null,'unmatched participant cannot upload into another room'));
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,current_setting('whisper.media_payload')::jsonb)$$,'image-only message atomically attaches existing object'));
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,current_setting('whisper.media_payload')::jsonb)$$,'same attachment request is idempotent'));
reset role;
insert into private.media_cleanup_items(uploader_id,bucket_id,storage_path,reason)
values(current_setting('whisper.speaker')::uuid,'community-media',current_setting('whisper.media_path'),'user_abandoned');
set local role service_role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select pg_temp.whisper_tap(is((select count(*) from public.service_claim_media_cleanup_items(25) where storage_path=current_setting('whisper.media_path')),0::bigint,'cleanup worker never claims a referenced chat attachment'));
reset role;
delete from private.media_cleanup_items where storage_path=current_setting('whisper.media_path');
set local role authenticated;
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
select pg_temp.whisper_tap(is(pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)#>>'{messages,1,attachments,0,fileName}','사진.png','attachment metadata returned to participant'));
select set_config('whisper.video_path',current_setting('whisper.org')||'/whispers/'||current_setting('whisper.room')||'/0f200004-0000-4000-8000-000000000002.mp4',true);
select set_config('whisper.video_payload',jsonb_build_object('id','0f200002-0000-4000-8000-000000000003','body','영상',
 'attachments',jsonb_build_array(jsonb_build_object('id','0f200004-0000-4000-8000-000000000002','path',current_setting('whisper.video_path'),'kind','video','mimeType','video/mp4','byteSize',1024,'fileName','영상.mp4')))::text,true);
select pg_temp.whisper_tap(lives_ok($$insert into storage.objects(bucket_id,name,owner_id,metadata) values('community-media',current_setting('whisper.video_path'),auth.uid()::text,'{"mimetype":"video/mp4","size":1024}')$$,'participant uploads room video'));
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,current_setting('whisper.video_payload')::jsonb)$$,'text with video attaches atomically'));
select pg_temp.whisper_tap(is(pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)#>>'{messages,2,attachments,0,kind}','video','video type survives projection'));
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,jsonb_set(current_setting('whisper.video_payload')::jsonb,'{attachments}',(select jsonb_agg(current_setting('whisper.video_payload')::jsonb#>'{attachments,0}') from generate_series(1,5))))$$,'22023','whisper_invalid_message','more than four attachments rejected'));
select pg_temp.whisper_call('delete',current_setting('whisper.room')::uuid,'{"id":"0f200002-0000-4000-8000-000000000003"}');
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,jsonb_set(current_setting('whisper.media_payload')::jsonb,'{attachments}','[]'))$$,'22023','whisper_invalid_message','empty text without attachment remains rejected'));
select pg_temp.whisper_actor(current_setting('whisper.other')::uuid);
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),1::bigint,'other participant reads attached image'));
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,jsonb_set(current_setting('whisper.media_payload')::jsonb,'{id}','"0f200002-0000-4000-8000-000000000007"'))$$,'42501',null,'participant cannot attach another uploader object'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000005');
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),0::bigint,'unrelated admin cannot read bytes'));
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
select pg_temp.whisper_call('delete',current_setting('whisper.room')::uuid,'{"id":"0f200002-0000-4000-8000-000000000002"}');
select pg_temp.whisper_tap(is(jsonb_array_length(pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)#>'{messages,1,attachments}'),0,'deleted image is removed from participant projection'));
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),0::bigint,'uploader cannot sign deleted image'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000001');
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),1::bigint,'explicit recent operator review lease permits retained image'));
reset role;
update private.whisper_media_reviews set expires_at=statement_timestamp()-interval '1 second';
set local role authenticated;
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),0::bigint,'expired operator review lease denies signing'));
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
select pg_temp.whisper_call('delete',current_setting('whisper.room')::uuid,'{"id":"0f200002-0000-4000-8000-000000000001"}');
select pg_temp.whisper_tap(is(pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)#>>'{messages,0,body}',null,'participant cannot recover deleted body'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000001');
select pg_temp.whisper_tap(is(pg_temp.whisper_call('operator_read',current_setting('whisper.room')::uuid,'{"reason":"Review retained game evidence"}')#>>'{messages,0,body}','Game-only secret','operator sees unexpired deletion evidence'));
reset role;
select pg_temp.whisper_tap(is((select count(*) from public.audit_logs where action='whisper.room_read' and entity_id=current_setting('whisper.room')::uuid),2::bigint,'each successful operator read is audited'));
update private.whisper_messages set deleted_at=statement_timestamp()-interval '31 days' where deleted_at is not null;
update private.whisper_deleted_evidence set deleted_at=statement_timestamp()-interval '31 days',purge_after=statement_timestamp()-interval '1 day';
set local role authenticated;
select pg_temp.whisper_tap(is(pg_temp.whisper_call('operator_read',current_setting('whisper.room')::uuid,'{"reason":"Review expired game evidence"}')#>>'{messages,0,body}',null,'expired body hidden even before cleanup runs'));
reset role;
select pg_temp.whisper_tap(is(private.purge_expired_whisper_evidence(),3,'scheduled primitive physically removes expired archive'));
select pg_temp.whisper_tap(is((select count(*) from private.whisper_attachments),0::bigint,'expired attachment reference removed'));
select pg_temp.whisper_tap(is((select count(*) from private.media_cleanup_items where storage_path=current_setting('whisper.media_path')),1::bigint,'expired image enqueued for private byte cleanup'));
set local role authenticated;
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),0::bigint,'uploader cannot read detached expired image awaiting cleanup'));
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.video_path')),0::bigint,'uploader cannot read detached expired video awaiting cleanup'));
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,jsonb_set(current_setting('whisper.media_payload')::jsonb,'{id}','"0f200002-0000-4000-8000-000000000010"'))$$,'55000','direct_media_cleanup_pending','queued detached object cannot be reattached'));
reset role;
update private.media_cleanup_items set status='failed' where storage_path=current_setting('whisper.media_path');
set local role authenticated;
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),0::bigint,'failed cleanup does not restore uploader read'));
reset role;
update private.media_cleanup_items set status='deleted' where storage_path=current_setting('whisper.media_path');
set local role authenticated;
select pg_temp.whisper_tap(is((select count(*) from storage.objects where name=current_setting('whisper.media_path')),0::bigint,'completed queue tombstone does not restore uploader read'));
reset role;
select pg_temp.whisper_tap(is((select count(*) from private.whisper_deleted_evidence),0::bigint,'expired primary evidence removed'));
select pg_temp.whisper_tap(is((select count(*)::text from public.messages),current_setting('whisper.legacy_count'),'legacy personal messages untouched'));
insert into public.user_blocks(blocker_id,blocked_user_id) values(current_setting('whisper.speaker')::uuid,current_setting('whisper.other')::uuid);
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
set local role authenticated;
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)$$,'42501','whisper_access_denied','existing user block also blocks whisper access'));
reset role;
delete from public.user_blocks where blocker_id=current_setting('whisper.speaker')::uuid and blocked_user_id=current_setting('whisper.other')::uuid;
update public.organization_memberships set status='suspended',ended_at=clock_timestamp() where user_id=current_setting('whisper.outsider')::uuid;
update public.organization_memberships set status='active',ended_at=null where user_id=current_setting('whisper.outsider')::uuid;
select pg_temp.whisper_tap(ok(not private.whisper_player_allowed('0f200001-0000-4000-8000-000000000001',current_setting('whisper.outsider')::uuid),'membership revocation survives later membership reactivation'));
select pg_temp.whisper_actor(current_setting('whisper.speaker')::uuid);
set local role authenticated;
select pg_temp.whisper_call('leave');
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('read',current_setting('whisper.room')::uuid)$$,'42501','whisper_access_denied','leaving revokes subsequent reads'));
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('join',null,jsonb_build_object('accepted',true,'ppt_version','PPT fixture v1','notice',current_setting('whisper.notice')))$$,'42501','whisper_participation_ended','left participant cannot silently rejoin'));
select pg_temp.whisper_actor('0f200000-0000-4000-8000-000000000001');
select pg_temp.whisper_tap(lives_ok($$select pg_temp.whisper_call('close')$$,'operator closes game explicitly'));
select pg_temp.whisper_actor(current_setting('whisper.other')::uuid);
select pg_temp.whisper_tap(throws_ok($$select pg_temp.whisper_call('send',current_setting('whisper.room')::uuid,'{"id":"0f200002-0000-4000-8000-000000000009","body":"Late message"}')$$,'22023','whisper_invalid_message','closed game rejects new messages'));
reset role;
do $tap_gate$
declare lines text[];
begin
 select array_agg(line) into lines from finish() line;
 if coalesce(cardinality(lines),0)<>1 or lines[1] !~ '^1\.\.[1-9][0-9]*$' then raise exception 'whisper_pgtap_failed' using detail=coalesce(current_setting('test.whisper_failures',true),'')||array_to_string(lines,E'\n'); end if;
 perform set_config('test.whisper_plan',lines[1],true);
end $tap_gate$;
select current_setting('test.whisper_plan') as passed_plan;
rollback;
