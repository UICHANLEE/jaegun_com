begin;
-- Separate storage and authority, existing chat presentation. Never reinterpret
-- public.conversations/messages or archive any pre-existing personal messages.
create table private.whisper_games (
 id uuid primary key, organization_id uuid not null references public.organizations(id) on delete cascade,
 owner_id uuid not null references public.profiles(id) on delete cascade,
 title text not null check(length(title) between 2 and 80),
 ppt_version text not null check(length(ppt_version) between 2 and 120),
 notice text not null default '진행자는 밀담과 증거 제출 내역을 확인할 수 있습니다. 삭제 메시지는 삭제 후 최대 30일 보관 후 자동 정리됩니다.',
 status text not null default 'active' check(status in ('active','closed')),
 created_at timestamptz not null default clock_timestamp()
);
create table private.whisper_rooms (
 id uuid primary key, game_id uuid not null references private.whisper_games(id) on delete cascade,
 created_at timestamptz not null default clock_timestamp(), unique(id,game_id)
);
create table private.whisper_players (
 game_id uuid not null references private.whisper_games(id) on delete cascade,
 user_id uuid not null references public.profiles(id) on delete cascade,
 ppt_version text not null, notice text not null,
 accepted_at timestamptz not null default clock_timestamp(), left_at timestamptz,
 room_id uuid, primary key(game_id,user_id),
 foreign key(room_id,game_id) references private.whisper_rooms(id,game_id) on delete cascade
);
create table private.whisper_messages (
 id uuid primary key, room_id uuid not null references private.whisper_rooms(id) on delete cascade,
 sender_id uuid not null references public.profiles(id) on delete cascade,
 seq bigint generated always as identity unique,
 body text check(length(body) between 1 and 4000), deleted_at timestamptz,
 created_at timestamptz not null default clock_timestamp(),
 check((body is not null and deleted_at is null) or (body is null and deleted_at is not null))
);
create table private.whisper_deleted_evidence (
 message_id uuid primary key references private.whisper_messages(id) on delete cascade,
 body text not null check(length(body) between 1 and 4000),
 deleted_at timestamptz not null, purge_after timestamptz not null,
 check(purge_after=deleted_at+interval '30 days')
);
create table private.whisper_clues (
 id uuid primary key, game_id uuid not null references private.whisper_games(id) on delete cascade,
 user_id uuid not null references public.profiles(id) on delete cascade,
 body text not null check(length(body) between 1 and 2000), created_at timestamptz not null default clock_timestamp()
);
create index whisper_games_org on private.whisper_games(organization_id,created_at desc);
create index whisper_games_owner on private.whisper_games(owner_id);
create index whisper_players_actor on private.whisper_players(user_id,game_id);
create index whisper_players_room on private.whisper_players(room_id);
create index whisper_rooms_game on private.whisper_rooms(game_id,created_at);
create index whisper_messages_room_seq on private.whisper_messages(room_id,seq desc);
create index whisper_messages_sender on private.whisper_messages(sender_id);
create index whisper_deleted_expiry on private.whisper_deleted_evidence(purge_after);
create index whisper_clues_game_actor on private.whisper_clues(game_id,user_id,created_at);
create index whisper_clues_actor on private.whisper_clues(user_id);
alter table private.whisper_games enable row level security;
alter table private.whisper_rooms enable row level security;
alter table private.whisper_players enable row level security;
alter table private.whisper_messages enable row level security;
alter table private.whisper_deleted_evidence enable row level security;
alter table private.whisper_clues enable row level security;
revoke all on private.whisper_games,private.whisper_rooms,private.whisper_players,private.whisper_messages,private.whisper_deleted_evidence,private.whisper_clues from public,anon,authenticated;
revoke all on sequence private.whisper_messages_seq_seq from public,anon,authenticated;

create function private.whisper_player_allowed(p_game uuid,p_actor uuid) returns boolean
language sql stable security definer set search_path=pg_catalog as $$
 select coalesce(private.has_current_required_consents(p_actor) and exists(
  select 1 from private.whisper_players p join private.whisper_games g on g.id=p.game_id
  where p.game_id=p_game and p.user_id=p_actor and p.left_at is null
   and p.ppt_version=g.ppt_version and p.notice=g.notice and private.is_active_member(g.organization_id,p_actor)
 ),false)
$$;
revoke all on function private.whisper_player_allowed(uuid,uuid) from public,anon,authenticated;

create function public.game_whisper(p_action text,p_expected_actor_id uuid,p_game_id uuid default null,p_room_id uuid default null,p_payload jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog as $$
#variable_conflict use_column
declare actor uuid; g private.whisper_games%rowtype; r private.whisper_rooms%rowtype;
 m private.whisper_messages%rowtype; result jsonb; pair uuid[]; room uuid; body_value text; nonce uuid;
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
  before_seq:=coalesce((p_payload->>'before_seq')::bigint,9223372036854775807);
  select coalesce(jsonb_agg(x order by x.seq),'[]'::jsonb) into rows from (
   select m.id,m.seq,m.sender_id,m.created_at,(m.deleted_at is not null) as deleted,
    case when m.deleted_at is null then m.body when p_action='operator_read' and a.purge_after>statement_timestamp() then a.body else null end as body
   from private.whisper_messages m left join private.whisper_deleted_evidence a on a.message_id=m.id
   where m.room_id=r.id and m.seq<before_seq and private.whisper_player_allowed(g.id,m.sender_id)
   order by m.seq desc limit 100
  ) x;
  return jsonb_build_object('room_id',r.id,'game_id',g.id,'status',g.status,'messages',rows,'actor_id',actor,
   'view_ttl_seconds',case when p_action='operator_read' then greatest(0,least(60,floor(extract(epoch from (private.sensitive_action_auth_expiry()-statement_timestamp()))))) else 0 end,
   'players',(select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'name',v.display_name)),'[]') from private.whisper_players p join public.profiles v on v.id=p.user_id where p.room_id=r.id and private.whisper_player_allowed(g.id,p.user_id)),
   'clues',case when p_action='operator_read' then (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'user_id',c.user_id,'body',c.body)),'[]') from private.whisper_clues c where c.game_id=g.id and c.user_id in (select user_id from private.whisper_players where room_id=r.id) and private.whisper_player_allowed(g.id,c.user_id)) else '[]'::jsonb end);
 elsif p_action='send' then
  nonce:=(p_payload->>'id')::uuid; body_value:=btrim(p_payload->>'body');
  if g.status<>'active' or nonce is null or length(coalesce(body_value,'')) not between 1 and 4000 or not private.ugc_text_is_allowed(body_value) then raise exception 'whisper_invalid_message' using errcode='22023'; end if;
  select * into m from private.whisper_messages where id=nonce;
  if found then
   if m.room_id=r.id and m.sender_id=actor and (m.body=body_value or m.deleted_at is not null) then return jsonb_build_object('id',m.id); end if;
   raise exception 'whisper_operation_conflict' using errcode='23505';
  end if;
  perform private.consume_rate_limit(actor,'whisper:send',60,60);
  insert into private.whisper_messages(id,room_id,sender_id,body) values(nonce,r.id,actor,body_value);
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
end $$;
revoke all on function public.game_whisper(text,uuid,uuid,uuid,jsonb) from public,anon;
grant execute on function public.game_whisper(text,uuid,uuid,uuid,jsonb) to authenticated;

create function private.revoke_whisper_membership() returns trigger
language plpgsql security definer set search_path=pg_catalog as $$
begin
 if tg_op='DELETE' then
  update private.whisper_players p set left_at=coalesce(left_at,clock_timestamp()) from private.whisper_games g
   where p.game_id=g.id and p.user_id=old.user_id and g.organization_id=old.organization_id;
 elsif old.status='active' and (new.status<>'active' or new.organization_id is distinct from old.organization_id or new.user_id is distinct from old.user_id) then
  update private.whisper_players p set left_at=coalesce(left_at,clock_timestamp()) from private.whisper_games g
   where p.game_id=g.id and p.user_id=old.user_id and g.organization_id=old.organization_id;
 end if;
 return null;
end $$;
revoke all on function private.revoke_whisper_membership() from public,anon,authenticated;
create trigger revoke_game_whisper_participation after update or delete on public.organization_memberships for each row execute function private.revoke_whisper_membership();

create function private.purge_expired_whisper_evidence() returns integer
language plpgsql security definer set search_path=pg_catalog as $$
declare removed integer;
begin
 delete from private.whisper_deleted_evidence where message_id in (
  select message_id from private.whisper_deleted_evidence where purge_after<=clock_timestamp() order by purge_after limit 1000 for update skip locked
 );
 get diagnostics removed=row_count;
 return removed;
end $$;
revoke all on function private.purge_expired_whisper_evidence() from public,anon,authenticated;
-- Read-time expiry is exact; this bounded job removes expired primary-storage
-- rows every minute. Provider backup retention is not represented as zero.
select cron.schedule('jaegun-whisper-evidence-expiry','* * * * *','select private.purge_expired_whisper_evidence()');
commit;
