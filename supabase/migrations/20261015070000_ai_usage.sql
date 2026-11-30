-- AI stores accounting metadata only, never prompts, model answers or private records.
create table private.ai_usage_requests (
 user_id uuid not null references public.profiles(id) on delete cascade,
 request_id uuid not null,
 session_id uuid not null,
 payload_hash text not null check(payload_hash ~ '^[0-9a-f]{64}$'),
 notice_version text not null,
 provider text not null check(provider in('gemini','selfhost')), model text not null,
 service_day date not null default (statement_timestamp() at time zone 'Asia/Seoul')::date,
 created_at timestamptz not null default statement_timestamp(),
 lease_until timestamptz not null default statement_timestamp()+interval '120 seconds',
 status text not null check(status in('reserved','dispatched','completed','released','uncertain')),
 reserved_tokens bigint not null check(reserved_tokens>0),
 reserved_cost_microusd bigint not null check(reserved_cost_microusd>0),
 charged_tokens bigint not null default 0 check(charged_tokens>=0),
 charged_cost_microusd bigint not null default 0 check(charged_cost_microusd>=0),
 primary key(user_id,request_id)
);
create index ai_usage_day_idx on private.ai_usage_requests(service_day,created_at);
alter table private.ai_usage_requests enable row level security;
revoke all on private.ai_usage_requests from public,anon,authenticated;

create function private.check_ai_actor(p_user uuid,p_session uuid) returns void
language plpgsql stable security definer set search_path=pg_catalog as $$
begin
 if p_user is null or p_session is null
 or not exists(select 1 from auth.users where id=p_user and not coalesce(is_anonymous,false))
 or not exists(select 1 from auth.sessions where id=p_session and user_id=p_user and (not_after is null or not_after>statement_timestamp()))
 or not exists(select 1 from public.profiles where id=p_user and deactivated_at is null)
 or not private.has_current_required_consents(p_user)
 or not exists(select 1 from public.organization_memberships m join public.organizations o on o.id=m.organization_id
   where m.user_id=p_user and m.status='active' and o.status='active') then
 raise exception 'ai_actor_or_current_consent_required' using errcode='42501'; end if;
end; $$;
revoke all on function private.check_ai_actor(uuid,uuid) from public,anon,authenticated;

create function public.get_ai_actor() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog as $$
declare v_actor uuid:=private.require_current_consent_actor(); v_claims jsonb:=auth.jwt(); v_session uuid;
begin
 if v_claims->>'role' is distinct from 'authenticated' or v_claims->'is_anonymous' is distinct from 'false'::jsonb
 or not coalesce(v_claims->'aud'='"authenticated"'::jsonb or v_claims->'aud' @> '["authenticated"]'::jsonb,false)
 or coalesce(v_claims->>'session_id','') !~ '^[0-9a-fA-F-]{36}$'
 or coalesce(v_claims->>'exp','') !~ '^[0-9]{1,12}$' or coalesce(v_claims->>'iat','') !~ '^[0-9]{1,12}$'
 then raise exception 'ai_authentication_required' using errcode='42501'; end if;
 v_session:=(v_claims->>'session_id')::uuid;
 if to_timestamp((v_claims->>'exp')::bigint)<=statement_timestamp() or to_timestamp((v_claims->>'iat')::bigint)>statement_timestamp()
 then raise exception 'ai_authentication_required' using errcode='42501'; end if;
 perform private.check_ai_actor(v_actor,v_session);
 return jsonb_build_object('userId',v_actor,'sessionId',v_session);
end; $$;
revoke all on function public.get_ai_actor() from public,anon;
grant execute on function public.get_ai_actor() to authenticated;

-- Only the authenticated Edge service can supply policy; clients have no quota-mutation grant.
create function public.service_reserve_ai(p_user uuid,p_session uuid,p_request uuid,p_hash text,p_notice text,p_model text,
 p_tokens bigint,p_cost bigint,p_limits jsonb,p_provider text default 'gemini') returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare v_row private.ai_usage_requests%rowtype; v_now timestamptz:=statement_timestamp();
 v_day date:=(statement_timestamp() at time zone 'Asia/Seoul')::date;
 v_rpm integer; v_user_rpm integer; v_tpm bigint; v_daily bigint; v_budget bigint; v_concurrency integer;
begin
 perform private.check_ai_actor(p_user,p_session);
 v_rpm:=(p_limits->>'rpm')::integer; v_user_rpm:=(p_limits->>'userRpm')::integer; v_tpm:=(p_limits->>'tpm')::bigint;
 v_daily:=(p_limits->>'dailyRequests')::bigint; v_budget:=(p_limits->>'dailyBudgetMicrousd')::bigint;
 v_concurrency:=(p_limits->>'concurrency')::integer;
 if p_request is null or p_hash is null or p_hash !~ '^[0-9a-f]{64}$' or coalesce(length(p_notice),0) not between 1 and 160
 or coalesce(length(p_model),0) not between 1 and 100 or p_tokens is null or p_tokens not between 1 and 1000000
 or p_cost is null or p_cost<=0 or v_rpm is null or v_rpm not between 1 and 100000
 or v_user_rpm is null or v_user_rpm not between 1 and 60 or v_tpm is null or v_tpm<=0
 or v_daily is null or v_daily<=0 or v_budget is null or v_budget<=0 or v_concurrency is null or v_concurrency not between 1 and 1000
 then raise exception 'invalid_ai_policy' using errcode='23514'; end if;
 -- One project-wide critical section prevents user/global budget and concurrency races.
 perform pg_advisory_xact_lock(hashtextextended('ai-project-reservations',0));
 select * into v_row from private.ai_usage_requests where user_id=p_user and request_id=p_request;
 if found then
  if v_row.payload_hash<>p_hash or v_row.session_id<>p_session then raise exception 'ai_request_payload_mismatch' using errcode='23514'; end if;
  return jsonb_build_object('accepted',false,'code','request_already_used','status',v_row.status);
 end if;
 -- A never-dispatched expired lease can be safely refunded. Sent/unknown work is never refunded blindly.
 update private.ai_usage_requests set status='released' where status='reserved' and lease_until<=v_now;
 update private.ai_usage_requests set status='uncertain' where status='dispatched' and lease_until<=v_now;
 if (select count(*) from private.ai_usage_requests where user_id=p_user and service_day=v_day and status<>'released')>=10 then
 return jsonb_build_object('accepted',false,'code','user_daily_limit'); end if;
 if (select count(*) from private.ai_usage_requests where created_at>v_now-interval '1 minute')>=v_rpm
 or (select count(*) from private.ai_usage_requests where user_id=p_user and created_at>v_now-interval '1 minute')>=v_user_rpm then
 return jsonb_build_object('accepted',false,'code','minute_limit'); end if;
 if (select coalesce(sum(reserved_tokens),0) from private.ai_usage_requests where created_at>v_now-interval '1 minute')+p_tokens>v_tpm then
 return jsonb_build_object('accepted',false,'code','token_limit'); end if;
 if (select count(*) from private.ai_usage_requests where status in('reserved','dispatched') and lease_until>v_now)>=v_concurrency then
 return jsonb_build_object('accepted',false,'code','concurrency_limit'); end if;
 if (select count(*) from private.ai_usage_requests where service_day=v_day and status<>'released')>=v_daily
 or (select coalesce(sum(case when status='released' then 0 when status='completed' then charged_cost_microusd else reserved_cost_microusd end),0)
 from private.ai_usage_requests where service_day=v_day)+p_cost>v_budget then
 return jsonb_build_object('accepted',false,'code','project_daily_limit'); end if;
 insert into private.ai_usage_requests(user_id,request_id,session_id,payload_hash,notice_version,provider,model,status,reserved_tokens,reserved_cost_microusd)
 values(p_user,p_request,p_session,p_hash,p_notice,p_provider,p_model,'reserved',p_tokens,p_cost);
 perform private.write_audit(p_user,'ai.reserve','ai_request',p_request,null,p_user,jsonb_build_object('notice_version',p_notice,'model',p_model));
 return jsonb_build_object('accepted',true);
end; $$;

create function public.service_transition_ai(p_user uuid,p_session uuid,p_request uuid,p_state text,p_tokens bigint default 0,p_cost bigint default 0)
returns boolean language plpgsql security definer set search_path=pg_catalog as $$
declare v_row private.ai_usage_requests%rowtype;
begin
 perform pg_advisory_xact_lock(hashtextextended('ai-project-reservations',0));
 select * into v_row from private.ai_usage_requests where user_id=p_user and request_id=p_request and session_id=p_session for update;
 if not found then return false; end if;
 if p_state='dispatched' then
  perform private.check_ai_actor(p_user,p_session);
  if v_row.status<>'reserved' or v_row.lease_until<=statement_timestamp() then return false; end if;
 elsif p_state in('completed','uncertain','released') then
  if v_row.status not in('reserved','dispatched') then return v_row.status=p_state; end if;
  if p_state='completed' and v_row.status<>'dispatched' then return false; end if;
 else raise exception 'invalid_ai_transition' using errcode='23514'; end if;
 if p_tokens is null or p_cost is null or p_tokens<0 or p_cost<0 then raise exception 'invalid_ai_charge' using errcode='23514'; end if;
 update private.ai_usage_requests set status=p_state,
 charged_tokens=case when p_state='completed' then greatest(p_tokens,0) else charged_tokens end,
 charged_cost_microusd=case when p_state='completed' then greatest(p_cost,1) else charged_cost_microusd end
 where user_id=p_user and request_id=p_request;
 return true;
end; $$;
revoke all on function public.service_reserve_ai(uuid,uuid,uuid,text,text,text,bigint,bigint,jsonb,text) from public,anon,authenticated;
revoke all on function public.service_transition_ai(uuid,uuid,uuid,text,bigint,bigint) from public,anon,authenticated;
grant execute on function public.service_reserve_ai(uuid,uuid,uuid,text,text,text,bigint,bigint,jsonb,text) to service_role;
grant execute on function public.service_transition_ai(uuid,uuid,uuid,text,bigint,bigint) to service_role;
