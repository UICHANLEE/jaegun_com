begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_catalog;
select plan(1);
insert into auth.users(id,email,raw_user_meta_data) values
 ('0f300000-0000-4000-8000-000000000001','upload-preflight@example.invalid','{"display_name":"Upload fixture"}');
insert into public.user_consents(user_id,document_key,document_version,accepted,source)
select '0f300000-0000-4000-8000-000000000001',document_key,version,true,'admin_migration'
from public.consent_documents where required and retired_at is null and published_at<=statement_timestamp() and effective_at<=statement_timestamp();
update public.organizations set status='active' where slug='jaegun-bupyeong';
select set_config('test.upload_org',(select id::text from public.organizations where slug='jaegun-bupyeong'),true);
insert into public.organization_memberships(user_id,organization_id,role,status)
values('0f300000-0000-4000-8000-000000000001',current_setting('test.upload_org')::uuid,'member','active');
select set_config('request.jwt.claim.sub','0f300000-0000-4000-8000-000000000001',true);
select set_config('test.upload_path',current_setting('test.upload_org')||'/posts/0f300001-0000-4000-8000-000000000001/0f300002-0000-4000-8000-000000000001.png',true);
create function pg_temp.upload_assert(value boolean, description text) returns void language plpgsql as $$
begin
 if value is distinct from true then raise exception 'upload_regression_failed: %',description; end if;
 perform set_config('test.upload_checks',(coalesce(nullif(current_setting('test.upload_checks',true),''),'0')::integer+1)::text,true);
end $$;
set local role authenticated;
select public.save_community_post_draft('0f300001-0000-4000-8000-000000000001',auth.uid(),current_setting('test.upload_org')::uuid,
 (select id from public.boards where organization_id=current_setting('test.upload_org')::uuid and slug='fellowship'),'첨부 회귀 테스트','합성 자료',false);
select pg_temp.upload_assert(private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"image/png","contentLength":11000}'),'Storage preflight contentLength accepted');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),null),'missing metadata denied');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"image/png","contentLength":-1}'),'negative size denied');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"image/png","contentLength":"bad"}'),'invalid size denied');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"image/png","contentLength":"9999999999999999999999999"}'),'overflow denied');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"image/png","size":-1,"contentLength":11000}'),'actual size takes precedence');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"image/png","contentLength":15728641}'),'oversized image denied');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"application/pdf","contentLength":11000}'),'document denied');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),'0f300000-0000-4000-8000-000000000002','{"mimetype":"image/png","contentLength":11000}'),'actor mismatch denied');
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',replace(current_setting('test.upload_path'),current_setting('test.upload_org'),'0f300003-0000-4000-8000-000000000001'),auth.uid(),'{"mimetype":"image/png","contentLength":11000}'),'other church denied');
savepoint storage_probe;
insert into storage.objects(bucket_id,name,owner_id,metadata) values('community-media',current_setting('test.upload_path'),auth.uid()::text,'{"mimetype":"image/png","contentLength":11000}');
select pg_temp.upload_assert((select count(*) from storage.objects where bucket_id='community-media' and name=current_setting('test.upload_path'))=1,'RLS preflight accepted');
rollback to storage_probe;
insert into storage.objects(bucket_id,name,owner_id,metadata) values('community-media',current_setting('test.upload_path'),auth.uid()::text,'{"mimetype":"image/png","size":11000}');
select pg_temp.upload_assert((select count(*) from storage.objects where bucket_id='community-media' and name=current_setting('test.upload_path'))=1,'RLS final metadata accepted');
insert into public.post_media(id,post_id,uploader_id,storage_path,kind,mime_type,byte_size,alt_text,sort_order)
values('0f300002-0000-4000-8000-000000000001','0f300001-0000-4000-8000-000000000001',auth.uid(),current_setting('test.upload_path'),'image','image/png',11000,'합성 사진',0);
select pg_temp.upload_assert((public.publish_owned_post('0f300001-0000-4000-8000-000000000001',auth.uid(),array[current_setting('test.upload_path')])->>'status')='published','post with attachment publishes');
reset role;
select pg_temp.upload_assert((select materialized_at is not null from private.direct_media_upload_reservations where bucket_id='community-media' and storage_path=current_setting('test.upload_path')),'reservation materializes');
set local role authenticated;
select pg_temp.upload_assert(not private.authorize_direct_media_upload('community-media',current_setting('test.upload_path'),auth.uid(),'{"mimetype":"image/png","size":11000}'),'materialized path reuse denied');
reset role;
delete from public.user_consents where user_id='0f300000-0000-4000-8000-000000000001';
set local role authenticated;
select pg_temp.upload_assert((select count(*) from storage.objects where bucket_id='community-media' and name=current_setting('test.upload_path'))=0,'stale consent denies object reads');
reset role;
select current_setting('test.upload_checks')::integer as passed_checks;
select pass('direct media admission, attachment and consent assertions completed');
select * from finish();
rollback;
