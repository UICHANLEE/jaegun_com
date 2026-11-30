begin;
-- User-approved cleanup only. Scanning/transcoding remain dormant.
do $$ begin
 if not exists(select 1 from vault.secrets where name='jaegun_media_cleanup_worker') then
  perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),'jaegun_media_cleanup_worker','Server-only media cleanup scheduler credential');
 end if;
end $$;
create function public.service_authorize_media_cleanup(p_digest text) returns boolean
language plpgsql security definer set search_path=pg_catalog as $$
begin
 perform private.require_service_role('authorize_media_cleanup');
 if p_digest is null or p_digest !~ '^[0-9a-f]{64}$' then return false; end if;
 return (select count(*)=1 and bool_and(encode(extensions.digest(decrypted_secret,'sha256'),'hex')=p_digest)
  from vault.decrypted_secrets where name='jaegun_media_cleanup_worker');
end $$;
revoke all on function public.service_authorize_media_cleanup(text) from public,anon,authenticated;
grant execute on function public.service_authorize_media_cleanup(text) to service_role;
create table private.media_cleanup_dispatches (
 request_id bigint primary key, dispatched_at timestamptz not null default clock_timestamp()
);
create index media_cleanup_dispatches_time on private.media_cleanup_dispatches(dispatched_at);
alter table private.media_cleanup_dispatches enable row level security;
revoke all on private.media_cleanup_dispatches from public,anon,authenticated,service_role;
create function private.dispatch_media_cleanup() returns bigint
language plpgsql security definer set search_path=pg_catalog as $$
declare worker text; gateway text; request bigint;
begin
 perform pg_advisory_xact_lock(hashtextextended('jaegun-media-cleanup-dispatch',0));
 if exists(select 1 from private.media_cleanup_dispatches where dispatched_at>clock_timestamp()-interval '4 minutes') then return null; end if;
 if (select count(*) from vault.secrets where name='jaegun_media_cleanup_worker')<>1
  or (select count(*) from vault.secrets where name='jaegun_media_cleanup_anon_jwt')<>1 then
  raise exception 'media_cleanup_configuration_missing'; end if;
 select decrypted_secret into worker from vault.decrypted_secrets where name='jaegun_media_cleanup_worker';
 select decrypted_secret into gateway from vault.decrypted_secrets where name='jaegun_media_cleanup_anon_jwt';
 if worker is null or worker !~ '^[0-9a-f]{64}$' or gateway is null or gateway !~ '^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$' then
  raise exception 'media_cleanup_configuration_invalid'; end if;
 select net.http_post(
  url:='https://opwzujhfsxqaivtbjewg.supabase.co/functions/v1/cleanup-media',
  headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||gateway,'X-Jaegun-Worker-Secret',worker),
  body:='{"limit":25}'::jsonb,timeout_milliseconds:=30000
 ) into request;
 insert into private.media_cleanup_dispatches(request_id) values(request);
 delete from private.media_cleanup_dispatches where request_id in (
  select request_id from private.media_cleanup_dispatches where dispatched_at<clock_timestamp()-interval '30 days' order by dispatched_at limit 1000
 );
 return request;
end $$;
revoke all on function private.dispatch_media_cleanup() from public,anon,authenticated,service_role;
-- Fixed purpose and URL. No generic HTTP proxy or client-callable scheduler.
select cron.schedule('jaegun-media-cleanup','*/5 * * * *','select private.dispatch_media_cleanup()');
commit;
