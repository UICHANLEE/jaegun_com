begin;
CREATE OR REPLACE FUNCTION private.authorize_direct_media_upload(p_bucket_id text, p_name text, p_actor_id uuid, p_metadata jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_transaction_started_at timestamptz := pg_catalog.transaction_timestamp();
  v_byte_size bigint;
  v_existing_size bigint := 0;
  v_daily_bytes bigint := 0;
  v_retained_user_bytes bigint := 0;
  v_retained_org_bytes bigint := 0;
  v_organization_id uuid;
  v_reservation private.direct_media_upload_reservations%rowtype;
begin
  -- Storage pre-upload probes supply declared contentLength, while the final
  -- object supplies size. Normalize only the bounded numeric size field; all
  -- existing actor, path, MIME, cleanup, reservation and quota checks remain.
  if jsonb_typeof(p_metadata) = 'object'
    and p_metadata ->> 'size' is null
    and p_metadata ->> 'contentLength' ~ '^[0-9]{1,18}$' then
    p_metadata := jsonb_set(p_metadata, '{size}', to_jsonb((p_metadata ->> 'contentLength')::bigint));
  end if;
  if p_actor_id is null or auth.uid() is distinct from p_actor_id then
    return false;
  end if;
  if not private.lock_active_media_uploader(p_actor_id)
    or not private.direct_media_path_shape_allowed(p_bucket_id, p_name, p_actor_id)
    or not private.direct_media_path_attachable(p_bucket_id, p_name)
    or not private.media_object_path_metadata_allowed(p_bucket_id, p_name, p_metadata)
    or (
      p_bucket_id = 'community-media'
      and pg_catalog.split_part(p_name, '/', 2) in ('organization', 'applications')
      and pg_catalog.lower(coalesce(p_metadata ->> 'mimetype', '')) not like 'image/%'
    )
    or not (case p_bucket_id
      when 'community-media' then private.can_write_community_media(p_name, p_actor_id)
      when 'avatars' then private.can_write_avatar_object(p_name, p_actor_id)
      else false
    end)
    or exists (
      select 1
      from public.media_upload_intents as intent
      where intent.approved_bucket_id = p_bucket_id
        and intent.approved_path = p_name
    ) then
    return false;
  end if;

  v_byte_size := (p_metadata ->> 'size')::bigint;
  v_organization_id := case
    when p_bucket_id = 'community-media'
      then private.try_uuid(pg_catalog.split_part(p_name, '/', 1))
    else null
  end;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('media-object:' || p_bucket_id || ':' || p_name, 0)
  );

  delete from private.direct_media_upload_reservations as stale
  where stale.uploader_id = p_actor_id
    and stale.materialized_at is null
    and stale.created_at < v_now - interval '1 hour'
    and not exists (
      select 1
      from storage.objects as object
      where object.bucket_id = stale.bucket_id
        and object.name = stale.storage_path
    )
    and not exists (
      select 1
      from private.media_cleanup_items as cleanup
      where cleanup.bucket_id = stale.bucket_id
        and cleanup.storage_path = stale.storage_path
    )
    and not exists (
      select 1
      from private.account_deletion_cleanup_items as cleanup
      where cleanup.bucket_id = stale.bucket_id
        and cleanup.storage_path = stale.storage_path
    );

  select reservation.* into v_reservation
  from private.direct_media_upload_reservations as reservation
  where reservation.bucket_id = p_bucket_id
    and reservation.storage_path = p_name
  for update;
  if found
    and v_reservation.uploader_id = p_actor_id
    and v_reservation.byte_size = v_byte_size
    and v_reservation.materialized_at is null
    and (
      v_reservation.last_seen_at >= v_transaction_started_at
      or v_reservation.created_at >= v_now - interval '1 hour'
    ) then
    update private.direct_media_upload_reservations
    set last_seen_at = v_transaction_started_at
    where bucket_id = p_bucket_id
      and storage_path = p_name;
    return true;
  end if;
  -- UUID object paths are single-use. A committed reservation may never be
  -- recycled after delete: old signed URLs and a response-lost cleanup retry
  -- must not resolve to newly uploaded bytes. The only exception above is a
  -- repeated policy evaluation inside the transaction that created it.
  if found then
    return false;
  end if;

  select coalesce(case
    when object.metadata ->> 'size' ~ '^[0-9]{1,18}$'
      then (object.metadata ->> 'size')::bigint
    else 0
  end, 0)::bigint
  into v_existing_size
  from storage.objects as object
  where object.bucket_id = p_bucket_id
    and object.name = p_name
    and (
      (
        object.owner_id = p_actor_id::text
        and (object.owner is null or object.owner = p_actor_id)
      )
      or (object.owner_id is null and object.owner = p_actor_id)
    )
  for share;
  v_existing_size := coalesce(v_existing_size, 0);

  if (
    coalesce((
      select count(*)
      from private.direct_media_upload_reservations as reservation
      where reservation.uploader_id = p_actor_id
        and reservation.created_at >= v_now - interval '24 hours'
    ), 0)
    + coalesce((
      select count(*)
      from public.media_upload_intents as intent
      where intent.uploader_id = p_actor_id
        and intent.created_at >= v_now - interval '24 hours'
    ), 0)
  ) >= 120 then
    raise exception 'daily_media_upload_count_exceeded' using errcode = '54000';
  end if;

  perform private.consume_rate_limit(p_actor_id, 'uploads', 12, 600, 1);

  select
    coalesce((
      select sum(reservation.byte_size)::bigint
      from private.direct_media_upload_reservations as reservation
      where reservation.uploader_id = p_actor_id
        and reservation.created_at >= v_now - interval '24 hours'
        and not (
          reservation.bucket_id = p_bucket_id
          and reservation.storage_path = p_name
        )
    ), 0)
    + coalesce((
      select sum(intent.expected_byte_size)::bigint
      from public.media_upload_intents as intent
      where intent.uploader_id = p_actor_id
        and intent.created_at >= v_now - interval '24 hours'
    ), 0)
  into v_daily_bytes;
  if v_daily_bytes + v_byte_size > 1073741824 then
    raise exception 'daily_media_quota_exceeded' using errcode = '54000';
  end if;

  v_retained_user_bytes := private.retained_media_bytes_for_user(p_actor_id);

  if v_retained_user_bytes + greatest(v_byte_size - v_existing_size, 0::bigint)
      > 5368709120 then
    raise exception 'user_media_quota_exceeded' using errcode = '54000';
  end if;

  if v_organization_id is not null then
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(
        'media-org-quota:' || v_organization_id::text,
        0
      )
    );
    v_retained_org_bytes := private.retained_media_bytes_for_organization(
      v_organization_id
    );

    if v_retained_org_bytes + greatest(v_byte_size - v_existing_size, 0::bigint)
        > 107374182400 then
      raise exception 'organization_media_quota_exceeded' using errcode = '54000';
    end if;
  end if;

  insert into private.direct_media_upload_reservations (
    bucket_id, storage_path, uploader_id, byte_size, created_at, last_seen_at
  )
  values (
    p_bucket_id, p_name, p_actor_id, v_byte_size, v_now, v_transaction_started_at
  )
  on conflict (bucket_id, storage_path) do update
  set byte_size = excluded.byte_size,
      created_at = excluded.created_at,
      last_seen_at = excluded.last_seen_at
  where private.direct_media_upload_reservations.uploader_id = excluded.uploader_id;

  return found;
end;
$function$;

commit;
