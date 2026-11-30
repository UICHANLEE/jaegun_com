begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions,pg_catalog;
select plan(1);
create function pg_temp.cleanup_assert(value boolean, label text) returns void language plpgsql as $$
begin
 if value is distinct from true then raise exception 'cleanup_check_failed: %',label; end if;
 perform set_config('test.cleanup_checks',(coalesce(nullif(current_setting('test.cleanup_checks',true),''),'0')::integer+1)::text,true);
end $$;
select pg_temp.cleanup_assert(not has_function_privilege('anon','public.service_authorize_media_cleanup(text)','execute'),'anon cannot verify worker credentials');
select pg_temp.cleanup_assert(not has_function_privilege('authenticated','public.service_authorize_media_cleanup(text)','execute'),'members cannot verify worker credentials');
select pg_temp.cleanup_assert(has_function_privilege('service_role','public.service_authorize_media_cleanup(text)','execute'),'service-only verifier');
select pg_temp.cleanup_assert(not has_function_privilege('authenticated','private.dispatch_media_cleanup()','execute'),'members cannot dispatch');
select pg_temp.cleanup_assert(not has_function_privilege('service_role','private.dispatch_media_cleanup()','execute'),'edge cannot become a generic dispatcher');
select pg_temp.cleanup_assert(not has_table_privilege('authenticated','private.media_cleanup_dispatches','select'),'dispatch history remains private');
select pg_temp.cleanup_assert(not has_table_privilege('authenticated','vault.decrypted_secrets','select'),'Vault is not a client API');
select pg_temp.cleanup_assert((select count(*) from cron.job where jobname='jaegun-media-cleanup' and schedule='*/5 * * * *' and active)=1,'one active five-minute schedule');
do $$ begin
 perform set_config('test.cleanup_digest',(select encode(extensions.digest(decrypted_secret,'sha256'),'hex') from vault.decrypted_secrets where name='jaegun_media_cleanup_worker'),true);
end $$;
set local role service_role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select pg_temp.cleanup_assert(public.service_authorize_media_cleanup(current_setting('test.cleanup_digest')),'server-held credential digest verifies');
select pg_temp.cleanup_assert(not public.service_authorize_media_cleanup(repeat('0',64)),'incorrect digest rejected');
select pg_temp.cleanup_assert(not public.service_authorize_media_cleanup(null),'missing digest rejected');
select pg_temp.cleanup_assert(not public.service_authorize_media_cleanup('invalid'),'malformed digest rejected');
reset role;
select current_setting('test.cleanup_checks')::integer as passed_checks;
select pass('media cleanup dispatch and credential assertions completed');
select * from finish();
rollback;
