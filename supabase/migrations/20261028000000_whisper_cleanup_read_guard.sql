begin;

-- A detached expired attachment is enqueued in the same transaction. Do not
-- mistake any queued path (including completed/failed entries) for a new upload.
create or replace function private.whisper_media_can_read(p_path text,p_actor uuid) returns boolean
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
 return participant
  and not exists(select 1 from private.media_cleanup_items c where c.bucket_id='community-media' and c.storage_path=p_path)
  and exists(select 1 from storage.objects o where o.bucket_id='community-media' and o.name=p_path
   and ((o.owner_id=p_actor::text and (o.owner is null or o.owner=p_actor)) or (o.owner_id is null and o.owner=p_actor)));
end $$;

commit;
