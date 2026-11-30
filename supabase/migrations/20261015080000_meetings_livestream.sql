-- Private transport authorization is separate from public YouTube viewing.
create table public.app_meetings (
 id uuid primary key, organization_id uuid not null references public.organizations(id),
 channel_id uuid references public.community_channels(id) on delete cascade, creator_id uuid not null references public.profiles(id) on delete cascade,
 governance_scope_id uuid references public.governance_scopes(id) on delete cascade,
 title text not null check(char_length(btrim(title)) between 1 and 200),
 room text not null unique default ('jg-'||replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','')),
 expires_at timestamptz not null, ended_at timestamptz, revision integer not null default 1,
 created_at timestamptz not null default now()
);
create table public.meeting_admissions (
 meeting_id uuid not null references public.app_meetings(id) on delete cascade,
 user_id uuid not null references public.profiles(id) on delete cascade, status text not null check(status in ('waiting','admitted','revoked')),
 updated_at timestamptz not null default now(), primary key(meeting_id,user_id)
);
create table public.church_livestreams (
 organization_id uuid primary key references public.organizations(id), video_id text not null check(video_id ~ '^[A-Za-z0-9_-]{11}$'),
 title text not null check(char_length(title) between 1 and 200), bulletin text not null default '' check(char_length(bulletin)<=20000),
 state text not null check(state in ('live','paused','stopped')), revision integer not null default 1,
 updated_by uuid references public.profiles(id) on delete set null, updated_at timestamptz not null default now(),
 expires_at timestamptz not null default (now()+interval '8 hours')
);
create table public.live_amen_messages (
 id uuid primary key, organization_id uuid not null references public.organizations(id), sender_id uuid not null references public.profiles(id) on delete cascade,
 body text not null check(char_length(btrim(body)) between 1 and 500), hidden_at timestamptz,
 created_at timestamptz not null default now()
);
create index live_amen_org_time on public.live_amen_messages(organization_id,created_at desc);
alter table public.app_meetings enable row level security;
alter table public.meeting_admissions enable row level security;
alter table public.church_livestreams enable row level security;
alter table public.live_amen_messages enable row level security;
revoke all on public.app_meetings,public.meeting_admissions,public.church_livestreams,public.live_amen_messages from public,anon,authenticated;

create function private.meeting_scope_allowed(p_org uuid,p_channel uuid,p_actor uuid,p_scope uuid default null) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select private.has_current_required_consents(p_actor) and case when p_channel is null then
 private.can_scoped_records(coalesce(p_scope,(select s.id from public.governance_scopes s where s.organization_id=p_org and s.scope_type='church')),p_actor,'minutes',false)
 else p_scope is null and exists(select 1 from public.community_channels c
 where c.id=p_channel and c.organization_id=p_org and not c.archived and private.channel_is_participant(c.id,p_actor)) end;
$$;
create function private.meeting_manager(p_meeting uuid,p_actor uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select exists(select 1 from public.app_meetings m where m.id=p_meeting
 and private.meeting_scope_allowed(m.organization_id,m.channel_id,p_actor,m.governance_scope_id)
 and (m.creator_id=p_actor or (m.channel_id is null and private.can_scoped_records(m.governance_scope_id,p_actor,'minutes',true))
 or exists(select 1 from public.channel_members cm where cm.channel_id=m.channel_id and cm.user_id=p_actor and cm.status='active' and cm.role='manager')));
$$;
create function public.meeting_snapshot(p_organization_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=private.require_current_consent_actor(); result jsonb;
begin
 if not private.is_active_member(p_organization_id,actor) then raise exception 'meeting_access_denied' using errcode='42501'; end if;
 select jsonb_build_object('actorId',actor,'meetings',coalesce(jsonb_agg(jsonb_build_object(
 'id',m.id,'organizationId',m.organization_id,'channelId',m.channel_id,'scopeId',m.governance_scope_id,'title',m.title,'expiresAt',m.expires_at,'endedAt',m.ended_at,
 'revision',m.revision,'canManage',private.meeting_manager(m.id,actor),
 'admission',(select a.status from public.meeting_admissions a where a.meeting_id=m.id and a.user_id=actor),
 'waiting',case when private.meeting_manager(m.id,actor) then (select coalesce(jsonb_agg(jsonb_build_object('userId',a.user_id,'name',p.display_name,'status',a.status)),'[]')
 from public.meeting_admissions a join public.profiles p on p.id=a.user_id where a.meeting_id=m.id
 and private.meeting_scope_allowed(m.organization_id,m.channel_id,a.user_id,m.governance_scope_id)) else '[]'::jsonb end) order by m.created_at desc),'[]'::jsonb)) into result
 from (select * from public.app_meetings m where (m.organization_id=p_organization_id or m.governance_scope_id is not null) and m.expires_at>now()
 and m.ended_at is null and private.meeting_scope_allowed(m.organization_id,m.channel_id,actor,m.governance_scope_id) order by m.created_at desc limit 100) m;
 return result || jsonb_build_object('channels',(select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'name',c.name)),'[]')
 from public.community_channels c where c.organization_id=p_organization_id and not c.archived and private.channel_is_participant(c.id,actor)),
 'scopes',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.display_name)),'[]') from public.governance_scopes s where private.can_scoped_records(s.id,actor,'minutes',false)));
end; $$;
create function public.meeting_command(p_action text,p_meeting_id uuid,p_payload jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=private.require_current_consent_actor(); m public.app_meetings%rowtype; org uuid; ch uuid; scope_value uuid; target uuid; title_value text;
begin
 if (p_payload->>'expectedActorId')::uuid is distinct from actor then raise exception 'actor_changed' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('meeting:'||p_meeting_id::text,0));
 if p_action='create' then
 org:=(p_payload->>'organizationId')::uuid; ch:=(p_payload->>'channelId')::uuid; title_value:=btrim(p_payload->>'title'); scope_value:=(p_payload->>'scopeId')::uuid;
 if ch is null and scope_value is null then select id into scope_value from public.governance_scopes where organization_id=org and scope_type='church'; end if;
 if not private.is_active_member(org,actor) or not private.meeting_scope_allowed(org,ch,actor,scope_value) then raise exception 'meeting_access_denied' using errcode='42501'; end if;
 select * into m from public.app_meetings where id=p_meeting_id;
 if found then
 if m.creator_id=actor and m.organization_id=org and m.channel_id is not distinct from ch and m.governance_scope_id is not distinct from scope_value and m.title=title_value then return jsonb_build_object('id',m.id); end if;
 raise exception 'meeting_conflict' using errcode='23505'; end if;
 if not private.ugc_text_is_allowed(title_value) then raise exception 'unsafe_content_rejected' using errcode='22023'; end if;
 perform private.consume_rate_limit(actor,'meeting:create',10,3600);
 insert into public.app_meetings(id,organization_id,channel_id,governance_scope_id,creator_id,title,expires_at)
 values(p_meeting_id,org,ch,scope_value,actor,title_value,now()+interval '4 hours') returning * into m;
 insert into public.meeting_admissions values(m.id,actor,'admitted',now());
 else
 select * into m from public.app_meetings where id=p_meeting_id for update;
 if not found or not private.meeting_scope_allowed(m.organization_id,m.channel_id,actor,m.governance_scope_id) then raise exception 'meeting_access_denied' using errcode='42501'; end if;
 if p_action='end' and m.ended_at is not null and private.meeting_manager(m.id,actor) then return jsonb_build_object('id',m.id); end if;
 if m.ended_at is not null or m.expires_at<=now() then raise exception 'meeting_expired' using errcode='42501'; end if;
 if p_action='request' then
 insert into public.meeting_admissions values(m.id,actor,'waiting',now()) on conflict do nothing;
 elsif p_action in ('admit','revoke','end') then
 if not private.meeting_manager(m.id,actor) then raise exception 'meeting_manager_required' using errcode='42501'; end if;
 if m.revision is distinct from (p_payload->>'revision')::integer then raise exception 'meeting_revision_conflict' using errcode='40001'; end if;
 if p_action='end' then
 update public.app_meetings set ended_at=now(),revision=revision+1 where id=m.id;
 update public.meeting_admissions set status='revoked',updated_at=now() where meeting_id=m.id;
 else
 target:=(p_payload->>'userId')::uuid;
 if target=actor or not private.meeting_scope_allowed(m.organization_id,m.channel_id,target,m.governance_scope_id) then raise exception 'meeting_access_denied' using errcode='42501'; end if;
 update public.meeting_admissions set status=case when p_action='admit' then 'admitted' else 'revoked' end,updated_at=now() where meeting_id=m.id and user_id=target;
 if not found then raise exception 'admission_request_required' using errcode='22023'; end if;
 update public.app_meetings set revision=revision+1 where id=m.id;
 end if;
 else raise exception 'invalid_meeting_action' using errcode='22023'; end if;
 end if;
 perform private.write_audit(actor,'meeting.'||p_action,'meeting',m.id,m.organization_id,target,'{}');
 return jsonb_build_object('id',m.id);
end; $$;
create function public.meeting_entry(p_meeting_id uuid,p_expected_actor_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=private.require_current_consent_actor(); m public.app_meetings%rowtype;
begin
 select * into m from public.app_meetings where id=p_meeting_id;
 if actor is distinct from p_expected_actor_id or not found or m.ended_at is not null or m.expires_at<=now()
 or not private.meeting_scope_allowed(m.organization_id,m.channel_id,actor,m.governance_scope_id)
 or not exists(select 1 from public.meeting_admissions where meeting_id=m.id and user_id=actor and status='admitted') then
 raise exception 'meeting_entry_denied' using errcode='42501'; end if;
 perform private.consume_rate_limit(actor,'meeting:entry',30,60);
 perform private.write_audit(actor,'meeting.enter','meeting',m.id,m.organization_id,null,'{}');
 return jsonb_build_object('actorId',actor,'room',m.room,'expiresAt',m.expires_at,'moderator',private.meeting_manager(m.id,actor));
end; $$;
-- Called ONLY by the host guard via Edge. Recompute both admission AND current
-- moderation authority: an old JWT must never preserve a demoted manager's role.
create function public.service_meeting_host_check(p_room text,p_actor uuid) returns jsonb
language sql stable security definer set search_path=pg_catalog as $$
 select coalesce((select jsonb_build_object('allowed',true,'moderator',private.meeting_manager(m.id,p_actor))
 from public.app_meetings m join public.meeting_admissions a on a.meeting_id=m.id
 where m.room=p_room and a.user_id=p_actor and a.status='admitted' and m.ended_at is null and m.expires_at>now()
 and private.meeting_scope_allowed(m.organization_id,m.channel_id,p_actor,m.governance_scope_id)),
 '{"allowed":false,"moderator":false}'::jsonb);
$$;

create function private.can_broadcast_church(p_org uuid,p_actor uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select private.has_current_executive_office(p_org,p_actor,array['president','general_secretary']);
$$;
-- Accept only exact YouTube origins and recognized URL shapes; never fetch user URLs.
create function private.youtube_video_id(p_url text) returns text
language plpgsql immutable set search_path=pg_catalog as $$
declare video text;
begin
 if p_url ~ '^https://youtu\.be/[A-Za-z0-9_-]{11}(\?[^#]*)?$' then video:=substring(p_url from '^https://youtu\.be/([A-Za-z0-9_-]{11})');
 elsif p_url ~ '^https://(www\.)?youtube\.com/(live|embed)/[A-Za-z0-9_-]{11}(\?[^#]*)?$' then video:=substring(p_url from '/(?:live|embed)/([A-Za-z0-9_-]{11})');
 elsif p_url ~ '^https://(www\.)?youtube\.com/watch\?' then
 video:=substring(p_url from '[?&]v=([A-Za-z0-9_-]{11})(?:&|$)');
 if p_url !~ '^https://(www\.)?youtube\.com/watch\?([A-Za-z0-9_.~-]+=[A-Za-z0-9_.~%+-]*&)*v=[A-Za-z0-9_-]{11}(&[A-Za-z0-9_.~-]+=[A-Za-z0-9_.~%+-]*)*$' then video:=null; end if;
 end if;
 if video is null then raise exception 'invalid_youtube_url' using errcode='22023'; end if;
 return video;
end; $$;
create function public.church_live_snapshot(p_organization_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=private.require_current_consent_actor();
begin
 if not private.is_active_member(p_organization_id,actor) then raise exception 'live_access_denied' using errcode='42501'; end if;
 return jsonb_build_object('actorId',actor,'canBroadcast',private.can_broadcast_church(p_organization_id,actor),
 'stream',(select to_jsonb(s) from public.church_livestreams s where s.organization_id=p_organization_id),
 'messages',(select coalesce(jsonb_agg(to_jsonb(msg) order by msg.created_at),'[]') from
 (select a.id,a.sender_id as "senderId",p.display_name as "senderName",a.body,a.created_at from public.live_amen_messages a
 join public.profiles p on p.id=a.sender_id join public.church_livestreams s on s.organization_id=a.organization_id
 where a.organization_id=p_organization_id and a.hidden_at is null and a.created_at>=s.updated_at-interval '8 hours'
 and private.is_active_member(p_organization_id,a.sender_id) and not private.users_are_blocked(actor,a.sender_id)
 order by a.created_at desc limit 100) msg));
end; $$;
create function public.church_live_command(p_organization_id uuid,p_action text,p_payload jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=private.require_current_consent_actor(); s public.church_livestreams%rowtype; vid text; msg uuid; old public.live_amen_messages%rowtype;
begin
 if (p_payload->>'expectedActorId')::uuid is distinct from actor or not private.is_active_member(p_organization_id,actor) then raise exception 'live_access_denied' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('live:'||p_organization_id::text,0));
 select * into s from public.church_livestreams where organization_id=p_organization_id;
 if p_action='amen' then
 msg:=(p_payload->>'id')::uuid;
 select * into old from public.live_amen_messages where id=msg;
 if found then
 if old.sender_id=actor and old.organization_id=p_organization_id and old.body=btrim(p_payload->>'body') then return jsonb_build_object('id',msg); end if;
 raise exception 'live_message_conflict' using errcode='23505'; end if;
 if s.state is distinct from 'live' or s.expires_at<=now() then raise exception 'broadcast_not_live' using errcode='22023'; end if;
 if not private.ugc_text_is_allowed(p_payload->>'body') then raise exception 'unsafe_content_rejected' using errcode='22023'; end if;
 perform private.consume_rate_limit(actor,'live:amen',15,60);
 insert into public.live_amen_messages values(msg,p_organization_id,actor,btrim(p_payload->>'body'),null,now());
 return jsonb_build_object('id',msg);
 end if;
 if not private.can_broadcast_church(p_organization_id,actor) then raise exception 'church_broadcaster_required' using errcode='42501'; end if;
 perform private.require_aal2('church_live_control');
 if p_action='hide' then
 update public.live_amen_messages set hidden_at=coalesce(hidden_at,now()) where id=(p_payload->>'id')::uuid and organization_id=p_organization_id;
 else
 if coalesce(s.revision,0)<>coalesce((p_payload->>'revision')::integer,-1) then raise exception 'live_revision_conflict' using errcode='40001'; end if;
 if p_action='start' then
 if p_payload->>'rightsConfirmed' is distinct from 'true' then raise exception 'video_rights_consent_required' using errcode='22023'; end if;
 vid:=private.youtube_video_id(p_payload->>'url');
 if not private.ugc_text_is_allowed(coalesce(p_payload->>'title','')||' '||coalesce(p_payload->>'bulletin','')) then raise exception 'unsafe_content_rejected' using errcode='22023'; end if;
 insert into public.church_livestreams(organization_id,video_id,title,bulletin,state,updated_by)
 values(p_organization_id,vid,btrim(p_payload->>'title'),coalesce(p_payload->>'bulletin',''),'live',actor)
 on conflict(organization_id) do update set video_id=excluded.video_id,title=excluded.title,bulletin=excluded.bulletin,state='live',revision=church_livestreams.revision+1,updated_by=actor,updated_at=now(),expires_at=now()+interval '8 hours';
 elsif p_action in ('pause','resume','stop') and s.organization_id is not null then
 update public.church_livestreams set state=case p_action when 'pause' then 'paused' when 'resume' then 'live' else 'stopped' end,
 revision=revision+1,updated_by=actor,updated_at=now() where organization_id=p_organization_id and (p_action<>'resume' or expires_at>now());
 else raise exception 'invalid_live_action' using errcode='22023'; end if;
 end if;
 perform private.write_audit(actor,'live.'||p_action,'organization',p_organization_id,p_organization_id,null,'{}');
 return jsonb_build_object('organizationId',p_organization_id);
end; $$;
revoke all on function private.meeting_scope_allowed(uuid,uuid,uuid,uuid),private.meeting_manager(uuid,uuid),private.can_broadcast_church(uuid,uuid),private.youtube_video_id(text) from public,anon,authenticated;
revoke all on function public.meeting_snapshot(uuid),public.meeting_command(text,uuid,jsonb),public.meeting_entry(uuid,uuid),public.church_live_snapshot(uuid),public.church_live_command(uuid,text,jsonb),public.service_meeting_host_check(text,uuid) from public,anon,authenticated;
grant execute on function public.meeting_snapshot(uuid),public.meeting_command(text,uuid,jsonb),public.meeting_entry(uuid,uuid),public.church_live_snapshot(uuid),public.church_live_command(uuid,text,jsonb) to authenticated;
grant execute on function public.service_meeting_host_check(text,uuid) to service_role;

-- HOME asks only for a currently-live label: no bulletin, chat, or transport data.
create function public.church_live_status(p_organization_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare actor uuid:=private.require_current_consent_actor();
begin
 if not private.is_active_member(p_organization_id,actor) then raise exception 'live_access_denied' using errcode='42501'; end if;
 return jsonb_build_object('actorId',actor,'stream',(select jsonb_build_object('title',s.title,'expiresAt',s.expires_at)
 from public.church_livestreams s where s.organization_id=p_organization_id and s.state='live' and s.expires_at>now()));
end; $$;
revoke all on function public.church_live_status(uuid) from public,anon,authenticated;
grant execute on function public.church_live_status(uuid) to authenticated;
