-- Superseded by PPT-acknowledged game whispers. Not a deployable migration.
begin;

-- Deliberately dormant. Activation requires a separately reviewed published
-- disclosure, exact document hash, and one explicitly designated operator.
create table private.incident_investigation_config (
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 operator_id uuid references public.platform_admins(user_id) on delete restrict,
 document_key text not null default 'community_guidelines' check(document_key='community_guidelines'),
 document_version text check(document_version='incident-review-2026-10-19-v1'),
 content_sha256 text check(content_sha256 ~ '^[0-9a-f]{64}$'),
 enabled_after timestamptz,
 foreign key(document_key,document_version) references public.consent_documents(document_key,version),
 check(not enabled or (operator_id is not null and document_version is not null and content_sha256 is not null and enabled_after is not null))
);
insert into private.incident_investigation_config(singleton) values(true);
alter table private.incident_investigation_config enable row level security;
revoke all on private.incident_investigation_config from public,anon,authenticated;

create function private.incident_disclosure_accepted(p_user_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select coalesce(private.has_current_required_consents(p_user_id) and exists(
  select 1 from private.incident_investigation_config c
  join public.consent_documents d on d.document_key=c.document_key and d.version=c.document_version
  where c.singleton and c.enabled and d.content_sha256=c.content_sha256
   and d.required and d.retired_at is null and d.published_at<=statement_timestamp() and d.effective_at<=statement_timestamp()
   and coalesce((select u.accepted and u.withdrawn_at is null from public.user_consents u
    where u.user_id=p_user_id and u.document_key=d.document_key and u.document_version=d.version
    order by u.recorded_at desc,u.id desc limit 1),false)
 ),false)
$$;
revoke all on function private.incident_disclosure_accepted(uuid) from public,anon,authenticated;

create function public.admin_incident_investigation_status() returns jsonb
language plpgsql security definer set search_path=pg_catalog as $$
declare c private.incident_investigation_config%rowtype;
begin
 perform private.require_operations_admin();
 select * into strict c from private.incident_investigation_config where singleton;
 return jsonb_build_object('enabled',c.enabled and c.operator_id=auth.uid() and private.incident_disclosure_accepted(auth.uid()),
  'max_hours',24,'max_messages',200,'notice','사전 안내·동의 및 지정 관리자 설정 후에만 활성화됩니다.');
end $$;

-- No caller-supplied room, author, organization or arbitrary content selector.
-- A real open report is the sole source of scope and target identity.
create function public.admin_investigate_incident(p_report_id uuid,p_reason text,p_from timestamptz,p_to timestamptz)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
declare
 c private.incident_investigation_config%rowtype;
 r public.content_reports%rowtype;
 room uuid; org uuid; target_author uuid; anchor_time timestamptz; cutoff timestamptz;
 result_rows jsonb:='[]'::jsonb; snapshot jsonb; author jsonb; receipt uuid:=gen_random_uuid();
begin
 perform private.require_operations_admin();
 perform private.require_aal2('incident_scoped_investigation');
 select * into strict c from private.incident_investigation_config where singleton for share;
 if not c.enabled or c.operator_id is distinct from auth.uid() or not private.incident_disclosure_accepted(auth.uid()) then
  raise exception 'incident_investigation_not_enabled' using errcode='42501';
 end if;
 if p_reason is null or length(btrim(p_reason)) not between 10 and 2000 then
  raise exception 'investigation_reason_required' using errcode='22023';
 end if;
 if p_from is null or p_to is null or not isfinite(p_from) or not isfinite(p_to)
  or p_from>=p_to or p_to-p_from>interval '24 hours' or p_to>statement_timestamp() then
  raise exception 'investigation_window_invalid' using errcode='22023';
 end if;
 select * into r from public.content_reports where id=p_report_id for share;
 if not found or r.status not in ('open','reviewing','escalated') or r.reporter_id=auth.uid() or r.reported_user_id=auth.uid() then
  raise exception 'incident_unavailable_or_conflicted' using errcode='42501';
 end if;
 if not private.incident_disclosure_accepted(r.reporter_id) or not private.incident_disclosure_accepted(r.reported_user_id) then
  raise exception 'incident_disclosure_required' using errcode='42501';
 end if;
 select greatest(c.enabled_after,d.effective_at) into cutoff from public.consent_documents d
  where d.document_key=c.document_key and d.version=c.document_version;
 if r.created_at<cutoff or p_from<cutoff then
  raise exception 'incident_before_disclosure' using errcode='42501';
 end if;
 perform private.consume_rate_limit(auth.uid(),'operations:incident_investigate',12,3600);

 if r.target_type='message' then
  select m.conversation_id,v.organization_id,m.sender_id,m.created_at into room,org,target_author,anchor_time
   from public.messages m join public.conversations v on v.id=m.conversation_id where m.id=r.target_id;
 elsif r.target_type='channel_message' then
  select m.channel_id,v.organization_id,m.sender_id,m.created_at into room,org,target_author,anchor_time
   from public.channel_messages m join public.community_channels v on v.id=m.channel_id where m.id=r.target_id;
 elsif r.target_type='post' then
  select p.organization_id,p.author_id,p.created_at into org,target_author,anchor_time from public.posts p where p.id=r.target_id;
 else
  raise exception 'incident_target_not_supported' using errcode='22023';
 end if;
 if org is distinct from r.organization_id or target_author is distinct from r.reported_user_id or anchor_time is null
  or anchor_time<p_from or anchor_time>=p_to or p_from<anchor_time-interval '12 hours' or p_to>anchor_time+interval '12 hours' then
  raise exception 'incident_scope_or_window_mismatch' using errcode='42501';
 end if;
 -- Minimum author projection; no email, contacts, department inference or faith records.
 select jsonb_build_object('id',p.id,'display_name',p.display_name,'church',o.display_name) into author
  from public.profiles p join public.organizations o on o.id=r.organization_id where p.id=r.reported_user_id;
 snapshot:=jsonb_build_object('body',left(coalesce(r.evidence_snapshot->>'body_excerpt',r.evidence_snapshot->>'body',''),4000),
  'title',left(r.evidence_snapshot->>'title',300),'source','submitted_report_snapshot');

 if r.target_type='message' then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at,x.id),'[]'::jsonb) into result_rows from (
   select m.id,m.sender_id,m.created_at,(m.deleted_at is not null) as deleted,
    case when m.deleted_at is null then m.body else null end as body
   from public.messages m where m.conversation_id=room and m.created_at>=p_from and m.created_at<p_to
    and private.incident_disclosure_accepted(m.sender_id)
   order by m.created_at,m.id limit 201
  ) x;
 elsif r.target_type='channel_message' then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at,x.id),'[]'::jsonb) into result_rows from (
   select m.id,m.sender_id,m.created_at,(m.deleted_at is not null) as deleted,
    case when m.deleted_at is null then m.body else null end as body
   from public.channel_messages m where m.channel_id=room and m.created_at>=p_from and m.created_at<p_to
    and private.incident_disclosure_accepted(m.sender_id)
   order by m.created_at,m.id limit 201
  ) x;
 end if;
 if jsonb_array_length(result_rows)>200 then
  raise exception 'incident_too_many_messages_shorten_window' using errcode='54000';
 end if;
 -- No attachments, membership insertion, notifications, deleted-body archive,
 -- blanket conversation listing or new retention mechanism is introduced.
 perform private.write_audit(auth.uid(),'operations.incident_investigated','content_report',r.id,org,target_author,
  jsonb_build_object('receipt',receipt,'reason',btrim(p_reason),'from',p_from,'to',p_to,'message_count',jsonb_array_length(result_rows),
   'session_id',auth.jwt()->>'session_id','policy_version',c.document_version,'policy_hash',c.content_sha256));
 return jsonb_build_object('receipt',receipt,'report_id',r.id,'target_type',r.target_type,'from',p_from,'to',p_to,
  'author',author,'submitted_evidence',snapshot,'messages',result_rows,'deleted_body_recovery',false,
  'excluded_without_current_disclosure',true,'collected_at',statement_timestamp(),
  'view_ttl_seconds',greatest(0,least(60,floor(extract(epoch from (private.sensitive_action_auth_expiry()-statement_timestamp()))))));
end $$;

create index channel_messages_incident_window_idx on public.channel_messages(channel_id,created_at,id);
revoke all on function public.admin_incident_investigation_status(),public.admin_investigate_incident(uuid,text,timestamptz,timestamptz) from public,anon;
grant execute on function public.admin_incident_investigation_status(),public.admin_investigate_incident(uuid,text,timestamptz,timestamptz) to authenticated;
commit;
