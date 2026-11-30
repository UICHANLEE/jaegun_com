begin;
-- Existing community-media bucket, ownership ledger and upload quotas remain.
alter table private.whisper_messages add column attachment_manifest jsonb not null default '[]';
alter table private.whisper_messages drop constraint whisper_messages_body_check;
alter table private.whisper_messages add constraint whisper_body_length check(body is null or length(body) between 0 and 4000);
alter table private.whisper_messages add constraint whisper_content_required check(deleted_at is not null or length(body)>0 or jsonb_array_length(attachment_manifest)>0);
alter table private.whisper_deleted_evidence drop constraint whisper_deleted_evidence_body_check;
alter table private.whisper_deleted_evidence add constraint whisper_archive_body_length check(length(body) between 0 and 4000);
create table private.whisper_attachments (
 id uuid primary key, message_id uuid not null references private.whisper_messages(id) on delete cascade,
 uploader_id uuid not null references public.profiles(id) on delete cascade,
 storage_path text not null unique, kind public.media_kind not null,
 mime_type text not null, byte_size bigint not null check(byte_size>0),
 file_name text not null check(length(file_name) between 1 and 180)
);
create index whisper_attachments_message on private.whisper_attachments(message_id);
create index whisper_attachments_uploader on private.whisper_attachments(uploader_id);
create table private.whisper_media_reviews (
 room_id uuid not null references private.whisper_rooms(id) on delete cascade,
 actor_id uuid not null references public.profiles(id) on delete cascade,
 session_id uuid not null, expires_at timestamptz not null,
 primary key(room_id,actor_id,session_id)
);
create index whisper_media_reviews_actor on private.whisper_media_reviews(actor_id);
alter table private.whisper_attachments enable row level security;
alter table private.whisper_media_reviews enable row level security;
revoke all on private.whisper_attachments,private.whisper_media_reviews from public,anon,authenticated;

create function private.whisper_media_member(p_room uuid,p_actor uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select p_actor=auth.uid() and private.operations_session_is_live() and exists(
  select 1 from private.whisper_rooms r join private.whisper_players p on p.room_id=r.id
  where r.id=p_room and p.user_id=p_actor and private.whisper_player_allowed(r.game_id,p_actor)
   and not exists(select 1 from private.whisper_players other where other.room_id=r.id and other.user_id<>p_actor and private.users_are_blocked(p_actor,other.user_id))
 )
$$;
revoke all on function private.whisper_media_member(uuid,uuid) from public,anon,authenticated;

create function private.whisper_media_can_read(p_path text,p_actor uuid) returns boolean
language plpgsql stable security definer set search_path=pg_catalog as $$
declare room uuid:=private.try_uuid(split_part(p_path,'/',3)); participant boolean; reviewer boolean;
begin
 if p_actor is distinct from auth.uid() or not private.has_current_required_consents(p_actor)
  or not private.operations_session_is_live() or not exists(
   select 1 from private.whisper_rooms r join private.whisper_games g on g.id=r.game_id
   where r.id=room and g.organization_id=private.try_uuid(split_part(p_path,'/',1))
  ) then return false; end if;
 participant:=private.whisper_media_member(room,p_actor);
 reviewer:=exists(select 1 from private.whisper_media_reviews l
  join private.whisper_rooms r on r.id=l.room_id join private.whisper_games g on g.id=r.game_id
  where l.room_id=room and l.actor_id=p_actor and l.session_id=private.try_uuid(auth.jwt()->>'session_id')
   and l.expires_at>statement_timestamp() and private.sensitive_action_auth_expiry()>statement_timestamp()
   and g.owner_id=p_actor and private.is_platform_admin(p_actor));
 if exists(select 1 from private.whisper_attachments a where a.storage_path=p_path) then
  return exists(select 1 from private.whisper_attachments a join private.whisper_messages m on m.id=a.message_id
   join private.whisper_rooms r on r.id=m.room_id
   where a.storage_path=p_path and m.room_id=room and private.whisper_player_allowed(r.game_id,m.sender_id)
   and ((participant and m.deleted_at is null) or (reviewer and (m.deleted_at is null or m.deleted_at+interval '30 days'>statement_timestamp()))));
 end if;
 return participant and exists(select 1 from storage.objects o where o.bucket_id='community-media' and o.name=p_path
  and ((o.owner_id=p_actor::text and (o.owner is null or o.owner=p_actor)) or (o.owner_id is null and o.owner=p_actor)));
end $$;
revoke all on function private.whisper_media_can_read(text,uuid) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION private.direct_media_path_shape_allowed(p_bucket_id text, p_name text, p_actor_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare v_segments text[]; v_leaf text; v_leaf_stem text;
begin
  if p_actor_id is null or p_name is null or p_name='' or p_name like '/%' or p_name like '%/' or strpos(p_name,'\\')>0 then return false; end if;
  v_segments:=string_to_array(p_name,'/');
  if array_position(v_segments,'') is not null or array_position(v_segments,'.') is not null or array_position(v_segments,'..') is not null then return false; end if;
  if p_bucket_id='avatars' then
    if cardinality(v_segments)<>2 or private.try_uuid(v_segments[1]) is distinct from p_actor_id then return false; end if; v_leaf:=v_segments[2];
  elsif p_bucket_id='community-media' then
    if private.try_uuid(v_segments[1]) is null then return false; end if;
    if v_segments[2]='organization' then if cardinality(v_segments)<>3 then return false; end if; v_leaf:=v_segments[3];
    elsif v_segments[2] in ('posts','messages','applications','channels','whispers') then
      if cardinality(v_segments)<>4 or private.try_uuid(v_segments[3]) is null then return false; end if; v_leaf:=v_segments[4];
    else return false; end if;
  else return false; end if;
  if length(v_leaf)-length(replace(v_leaf,'.',''))<>1 then return false; end if;
  v_leaf_stem:=split_part(v_leaf,'.',1);
  return private.try_uuid(v_leaf_stem) is not null and split_part(v_leaf,'.',2)<>'';
end; $function$;
CREATE OR REPLACE FUNCTION private.can_write_community_media(p_name text, p_actor_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare v_org uuid:=private.try_uuid(split_part(p_name,'/',1)); v_category text:=split_part(p_name,'/',2); v_entity uuid:=private.try_uuid(split_part(p_name,'/',3));
begin
  if p_actor_id is null or v_org is null then return false; end if;
  if v_category='organization' then if split_part(p_name,'/',3)='' then return false; end if;
  elsif v_entity is null or split_part(p_name,'/',4)='' then return false; end if;
  if v_category='whispers' then return private.whisper_media_member(v_entity,p_actor_id) and exists(select 1 from private.whisper_rooms r join private.whisper_games g on g.id=r.game_id where r.id=v_entity and g.organization_id=v_org and g.status='active'); end if;
  case v_category
    when 'posts' then return exists(select 1 from public.posts p where p.id=v_entity and p.organization_id=v_org and private.can_manage_post(p.id,p_actor_id));
    when 'applications' then return exists(select 1 from public.membership_applications a where a.id=v_entity and a.organization_id=v_org and a.user_id=p_actor_id and a.status='pending'::public.application_status);
    when 'messages' then return exists(select 1 from public.conversations c where c.id=v_entity and c.organization_id=v_org and private.can_access_conversation(c.id,p_actor_id));
    when 'channels' then return exists(select 1 from public.community_channels c where c.id=v_entity and c.organization_id=v_org and not c.archived and private.channel_is_participant(c.id,p_actor_id));
    when 'organization' then return private.can_manage_members(v_org,p_actor_id);
    else return false;
  end case;
end; $function$;
CREATE OR REPLACE FUNCTION private.can_read_community_media(p_name text, p_actor_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare v_channel_id uuid:=private.try_uuid(split_part(p_name,'/',3));
begin
  if split_part(p_name,'/',2)='whispers' then return private.whisper_media_can_read(p_name,p_actor_id); end if;
  if split_part(p_name,'/',2)<>'channels' then return private.can_read_community_media_before_channel_visibility(p_name,p_actor_id); end if;
  if p_actor_id is distinct from auth.uid() or not private.channel_is_participant(v_channel_id,p_actor_id) then return false; end if;
  return exists(select 1 from public.community_channels c where c.id=v_channel_id and c.organization_id=private.try_uuid(split_part(p_name,'/',1))) and (
    exists(select 1 from public.channel_message_attachments a join public.channel_messages m on m.id=a.message_id where a.storage_path=p_name and m.channel_id=v_channel_id and private.can_read_channel_message(m.id,p_actor_id))
    or (not exists(select 1 from public.channel_message_attachments a where a.storage_path=p_name)
      and exists(select 1 from storage.objects o where o.bucket_id='community-media' and o.name=p_name and ((o.owner_id=p_actor_id::text and (o.owner is null or o.owner=p_actor_id)) or (o.owner_id is null and o.owner=p_actor_id))))
  );
end; $function$;
CREATE OR REPLACE FUNCTION private.media_path_is_referenced(p_bucket_id text, p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
  select case p_bucket_id
    when 'avatars' then exists(select 1 from public.profiles p where p.avatar_path=p_name)
    when 'community-media' then
      exists(select 1 from public.post_media m where m.storage_path=p_name)
      or exists(select 1 from public.messages m where m.media_path=p_name)
      or exists(select 1 from public.membership_applications a where a.evidence_path=p_name)
      or exists(select 1 from public.organizations o where o.hero_path=p_name)
      or exists(select 1 from public.channel_message_attachments a where a.storage_path=p_name)
      or exists(select 1 from private.whisper_attachments a where a.storage_path=p_name)
    else false end;
$function$;
CREATE OR REPLACE FUNCTION public.game_whisper(p_action text, p_expected_actor_id uuid, p_game_id uuid DEFAULT NULL::uuid, p_room_id uuid DEFAULT NULL::uuid, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
#variable_conflict use_column
declare actor uuid; g private.whisper_games%rowtype; r private.whisper_rooms%rowtype;
 m private.whisper_messages%rowtype; result jsonb; pair uuid[]; room uuid; body_value text; nonce uuid;
 attachments_value jsonb; attachment jsonb;
 is_operator boolean:=false; rows jsonb; stamp timestamptz; before_seq bigint; pairs integer:=0;
begin
 actor:=private.require_current_consent_actor();
 if actor is distinct from p_expected_actor_id or not coalesce(private.operations_session_is_live(),false)
  or jsonb_typeof(p_payload) is distinct from 'object' then raise exception 'whisper_access_denied' using errcode='42501'; end if;
 if p_action='create' then
  perform private.require_operations_admin(); perform private.require_aal2('whisper_create');
  if p_game_id is null or p_payload->'ppt_explained' is distinct from 'true'::jsonb
   or length(btrim(coalesce(p_payload->>'title',''))) not between 2 and 80
   or length(btrim(coalesce(p_payload->>'ppt_version',''))) not between 2 and 120
   or not exists(select 1 from public.organizations where id=(p_payload->>'organization_id')::uuid and status='active') then
   raise exception 'whisper_ppt_setup_required' using errcode='22023'; end if;
  perform private.consume_rate_limit(actor,'whisper:create',10,3600);
  insert into private.whisper_games(id,organization_id,owner_id,title,ppt_version)
   values(p_game_id,(p_payload->>'organization_id')::uuid,actor,btrim(p_payload->>'title'),btrim(p_payload->>'ppt_version')) on conflict(id) do nothing;
  select * into strict g from private.whisper_games where id=p_game_id;
  if g.owner_id<>actor or g.title<>btrim(p_payload->>'title') or g.ppt_version<>btrim(p_payload->>'ppt_version') or g.organization_id<>(p_payload->>'organization_id')::uuid then
   raise exception 'whisper_operation_conflict' using errcode='23505'; end if;
  perform private.write_audit(actor,'whisper.created','whisper_game',g.id,g.organization_id,null,'{}');
  return jsonb_build_object('id',g.id);
 end if;
 if p_action in ('list','operator_list') then
  if p_action='operator_list' then perform private.require_operations_admin(); end if;
  select coalesce(jsonb_agg(x order by x.created_at desc),'[]'::jsonb) into rows from (
   select g.id,g.title,g.ppt_version,g.notice,g.status,g.created_at,
    (select p.room_id from private.whisper_players p where p.game_id=g.id and p.user_id=actor and p.left_at is null) as room_id,
    private.whisper_player_allowed(g.id,actor) as joined
   from private.whisper_games g where
    (p_action='operator_list' and g.owner_id=actor) or
    (p_action='list' and private.is_active_member(g.organization_id,actor) and (g.status='active' or private.whisper_player_allowed(g.id,actor)))
   order by g.created_at desc limit 100
  ) x;
  return jsonb_build_object('games',rows);
 end if;
 if p_game_id is null then raise exception 'whisper_access_denied' using errcode='42501'; end if;
 if p_action in ('read','operator_rooms','operator_read') then
  select * into g from private.whisper_games where id=p_game_id for share;
 else
  select * into g from private.whisper_games where id=p_game_id for update;
 end if;
 if not found then raise exception 'whisper_access_denied' using errcode='42501'; end if;
 is_operator:=g.owner_id=actor and private.is_platform_admin(actor);
 if p_action='join' then
  if g.status<>'active' or not private.is_active_member(g.organization_id,actor)
   or p_payload->'accepted' is distinct from 'true'::jsonb or p_payload->>'ppt_version' is distinct from g.ppt_version
   or p_payload->>'notice' is distinct from g.notice then raise exception 'whisper_ppt_confirmation_required' using errcode='42501'; end if;
  if exists(select 1 from private.whisper_players where game_id=g.id and user_id=actor and left_at is not null) then
   raise exception 'whisper_participation_ended' using errcode='42501'; end if;
  if (select count(*) from private.whisper_players where game_id=g.id)>=200 and not exists(select 1 from private.whisper_players where game_id=g.id and user_id=actor) then
   raise exception 'whisper_game_full' using errcode='54000'; end if;
  insert into private.whisper_players(game_id,user_id,ppt_version,notice) values(g.id,actor,g.ppt_version,g.notice) on conflict(game_id,user_id) do nothing;
  perform private.write_audit(actor,'whisper.ppt_confirmed','whisper_game',g.id,g.organization_id,actor,jsonb_build_object('ppt_version',g.ppt_version));
  return jsonb_build_object('joined',true);
 end if;
 if p_action in ('match','close','operator_rooms','operator_read') then
  if not is_operator then raise exception 'whisper_operator_required' using errcode='42501'; end if;
  perform private.require_aal2('whisper_operator');
  if p_action='match' then
   if g.status<>'active' then raise exception 'whisper_game_closed' using errcode='42501'; end if;
   perform private.consume_rate_limit(actor,'whisper:match',12,3600);
   loop
    with eligible as materialized (select user_id from private.whisper_players p
     where p.game_id=g.id and p.room_id is null and private.whisper_player_allowed(g.id,p.user_id)
    ) select array[a.user_id,b.user_id] into pair from eligible a join eligible b on a.user_id<b.user_id
     where not private.users_are_blocked(a.user_id,b.user_id) order by gen_random_uuid() limit 1;
    exit when coalesce(cardinality(pair),0)<2;
    room:=gen_random_uuid(); insert into private.whisper_rooms(id,game_id) values(room,g.id);
    update private.whisper_players set room_id=room where game_id=g.id and user_id=any(pair);
    pairs:=pairs+1;
   end loop;
   perform private.write_audit(actor,'whisper.matched','whisper_game',g.id,g.organization_id,null,jsonb_build_object('pairs',pairs));
   return jsonb_build_object('pairs_created',pairs,'waiting',(select count(*) from private.whisper_players where game_id=g.id and room_id is null and left_at is null));
  elsif p_action='close' then
   update private.whisper_games set status='closed' where id=g.id;
   perform private.write_audit(actor,'whisper.closed','whisper_game',g.id,g.organization_id,null,'{}');
   return jsonb_build_object('closed',true);
  elsif p_action='operator_rooms' then
   return jsonb_build_object('rooms',(select coalesce(jsonb_agg(x),'[]') from (
    select r.id,(select count(*) from private.whisper_messages m where m.room_id=r.id) as message_count,
     (select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'name',v.display_name,
      'clue_count',(select count(*) from private.whisper_clues c where c.game_id=g.id and c.user_id=p.user_id))),'[]')
      from private.whisper_players p join public.profiles v on v.id=p.user_id where p.room_id=r.id and private.whisper_player_allowed(g.id,p.user_id)) as players
    from private.whisper_rooms r where r.game_id=g.id order by r.created_at,r.id limit 100
   ) x));
  end if;
  perform private.consume_rate_limit(actor,'whisper:join',30,3600);
 elsif not private.whisper_player_allowed(g.id,actor) then raise exception 'whisper_access_denied' using errcode='42501'; end if;
 if p_action='leave' then
  update private.whisper_players set left_at=clock_timestamp() where game_id=g.id and user_id=actor;
  return jsonb_build_object('left',true);
 elsif p_action='clue' then
  nonce:=(p_payload->>'id')::uuid; body_value:=btrim(p_payload->>'body');
  if g.status<>'active' or nonce is null or length(coalesce(body_value,'')) not between 1 and 2000 or not private.ugc_text_is_allowed(body_value) then raise exception 'whisper_invalid_message' using errcode='22023'; end if;
  perform private.consume_rate_limit(actor,'whisper:clue',60,3600);
  if not exists(select 1 from private.whisper_clues where id=nonce) and (select count(*) from private.whisper_clues where game_id=g.id and user_id=actor)>=100 then raise exception 'whisper_clue_limit' using errcode='54000'; end if;
  insert into private.whisper_clues(id,game_id,user_id,body) values(nonce,g.id,actor,body_value) on conflict(id) do nothing;
  if not exists(select 1 from private.whisper_clues where id=nonce and game_id=g.id and user_id=actor and body=body_value) then raise exception 'whisper_operation_conflict' using errcode='23505'; end if;
  return jsonb_build_object('id',nonce);
 end if;
 select * into r from private.whisper_rooms where id=p_room_id and game_id=g.id;
 if not found or (p_action<>'operator_read' and not exists(select 1 from private.whisper_players where game_id=g.id and user_id=actor and room_id=r.id and left_at is null)) then
  raise exception 'whisper_access_denied' using errcode='42501'; end if;
 if p_action<>'operator_read' and exists(select 1 from private.whisper_players p where p.room_id=r.id and p.user_id<>actor and private.users_are_blocked(actor,p.user_id)) then
  raise exception 'whisper_access_denied' using errcode='42501';
 end if;
 if p_action in ('read','operator_read') then
  if p_action='operator_read' then
   if length(btrim(coalesce(p_payload->>'reason',''))) not between 10 and 2000 then raise exception 'investigation_reason_required' using errcode='22023'; end if;
   perform private.consume_rate_limit(actor,'whisper:operator_read',120,3600);
   perform private.write_audit(actor,'whisper.room_read','whisper_room',r.id,g.organization_id,null,jsonb_build_object('game_id',g.id,'reason',btrim(p_payload->>'reason')));
  end if;
  if p_action='operator_read' then
   insert into private.whisper_media_reviews(room_id,actor_id,session_id,expires_at)
   values(r.id,actor,private.try_uuid(auth.jwt()->>'session_id'),least(statement_timestamp()+interval '60 seconds',private.sensitive_action_auth_expiry()))
   on conflict(room_id,actor_id,session_id) do update set expires_at=excluded.expires_at;
  end if;
  before_seq:=coalesce((p_payload->>'before_seq')::bigint,9223372036854775807);
  select coalesce(jsonb_agg(x order by x.seq),'[]'::jsonb) into rows from (
   select m.id,m.seq,m.sender_id,m.created_at,(m.deleted_at is not null) as deleted,
    case when m.deleted_at is null then m.body when p_action='operator_read' and a.purge_after>statement_timestamp() then a.body else null end as body,
    (select coalesce(jsonb_agg(jsonb_build_object('id',f.id,'path',f.storage_path,'kind',f.kind,'mimeType',f.mime_type,'byteSize',f.byte_size,'fileName',f.file_name) order by f.id),'[]'::jsonb)
     from private.whisper_attachments f where f.message_id=m.id and (m.deleted_at is null or (p_action='operator_read' and m.deleted_at+interval '30 days'>statement_timestamp()))) as attachments
   from private.whisper_messages m left join private.whisper_deleted_evidence a on a.message_id=m.id
   where m.room_id=r.id and m.seq<before_seq and private.whisper_player_allowed(g.id,m.sender_id)
   order by m.seq desc limit 100
  ) x;
  return jsonb_build_object('room_id',r.id,'game_id',g.id,'status',g.status,'organization_id',g.organization_id,'messages',rows,'actor_id',actor,
   'view_ttl_seconds',case when p_action='operator_read' then greatest(0,least(60,floor(extract(epoch from (private.sensitive_action_auth_expiry()-statement_timestamp()))))) else 0 end,
   'players',(select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'name',v.display_name)),'[]') from private.whisper_players p join public.profiles v on v.id=p.user_id where p.room_id=r.id and private.whisper_player_allowed(g.id,p.user_id)),
   'clues',case when p_action='operator_read' then (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'user_id',c.user_id,'body',c.body)),'[]') from private.whisper_clues c where c.game_id=g.id and c.user_id in (select user_id from private.whisper_players where room_id=r.id) and private.whisper_player_allowed(g.id,c.user_id)) else '[]'::jsonb end);
 elsif p_action='send' then
  nonce:=(p_payload->>'id')::uuid; body_value:=btrim(coalesce(p_payload->>'body',''));
  attachments_value:=coalesce(p_payload->'attachments','[]'::jsonb);
  if jsonb_typeof(attachments_value) is distinct from 'array' then raise exception 'whisper_invalid_attachment' using errcode='22023'; end if;
  if g.status<>'active' or nonce is null or length(body_value)>4000 or jsonb_array_length(attachments_value)>4
   or (body_value='' and jsonb_array_length(attachments_value)=0) or not private.ugc_text_is_allowed(body_value) then raise exception 'whisper_invalid_message' using errcode='22023'; end if;
  select * into m from private.whisper_messages where id=nonce;
  if found then
   if m.room_id=r.id and m.sender_id=actor and m.attachment_manifest=attachments_value and (m.body=body_value or m.deleted_at is not null) then return jsonb_build_object('id',m.id); end if;
   raise exception 'whisper_operation_conflict' using errcode='23505';
  end if;
  perform private.consume_rate_limit(actor,'whisper:send',60,60);
  insert into private.whisper_messages(id,room_id,sender_id,body,attachment_manifest) values(nonce,r.id,actor,body_value,attachments_value);
  for attachment in select value from jsonb_array_elements(attachments_value) loop
   if jsonb_typeof(attachment) is distinct from 'object' or private.try_uuid(attachment->>'id') is null
    or attachment->>'kind' not in ('image','video') or attachment->>'kind' is null
    or length(coalesce(attachment->>'fileName','')) not between 1 and 180
    or split_part(attachment->>'path','/',1) is distinct from g.organization_id::text
    or split_part(attachment->>'path','/',2) is distinct from 'whispers'
    or private.try_uuid(split_part(attachment->>'path','/',3)) is distinct from r.id
    or private.try_uuid(split_part(split_part(attachment->>'path','/',4),'.',1)) is distinct from private.try_uuid(attachment->>'id')
    then raise exception 'whisper_invalid_attachment' using errcode='22023'; end if;
   perform private.require_owned_media_object('community-media',attachment->>'path',actor,(attachment->>'kind')::public.media_kind,attachment->>'mimeType',(attachment->>'byteSize')::bigint);
   insert into private.whisper_attachments(id,message_id,uploader_id,storage_path,kind,mime_type,byte_size,file_name)
   values((attachment->>'id')::uuid,nonce,actor,attachment->>'path',(attachment->>'kind')::public.media_kind,attachment->>'mimeType',(attachment->>'byteSize')::bigint,attachment->>'fileName');
  end loop;
  return jsonb_build_object('id',nonce);
 elsif p_action='delete' then
  select * into m from private.whisper_messages where id=(p_payload->>'id')::uuid and room_id=r.id and sender_id=actor for update;
  if not found then raise exception 'whisper_access_denied' using errcode='42501'; end if;
  if m.deleted_at is null then
   stamp:=clock_timestamp();
   insert into private.whisper_deleted_evidence(message_id,body,deleted_at,purge_after) values(m.id,m.body,stamp,stamp+interval '30 days');
   update private.whisper_messages set body=null,deleted_at=stamp where id=m.id;
  end if;
  return jsonb_build_object('deleted',true);
 end if;
 raise exception 'whisper_unknown_action' using errcode='22023';
end $function$;
CREATE OR REPLACE FUNCTION private.purge_expired_whisper_evidence()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare removed integer;
begin
 delete from private.whisper_deleted_evidence where message_id in (
  select message_id from private.whisper_deleted_evidence where purge_after<=clock_timestamp() order by purge_after limit 1000 for update skip locked
 );
 get diagnostics removed=row_count;
 with expired as (
  delete from private.whisper_attachments where id in (
   select a.id from private.whisper_attachments a join private.whisper_messages m on m.id=a.message_id
   where m.deleted_at+interval '30 days'<=statement_timestamp() order by m.deleted_at,a.id limit 1000 for update of a skip locked
  ) returning uploader_id,storage_path
 ) insert into private.media_cleanup_items(uploader_id,bucket_id,storage_path,reason)
 select uploader_id,'community-media',storage_path,'user_abandoned' from expired on conflict(bucket_id,storage_path) do nothing;
 delete from private.whisper_media_reviews where expires_at<=statement_timestamp();
 return removed;
end $function$;
commit;
