-- Apple provider refresh tokens are never exposed to app clients or used as
-- Jaegun sessions. The Edge runtime encrypts each token before persistence.
create table private.apple_authorizations (
  user_id uuid primary key references auth.users(id) on delete cascade,
  encrypted_refresh_token text check (
    pg_catalog.char_length(encrypted_refresh_token) between 39 and 8192
    and encrypted_refresh_token ~ '^[A-Za-z0-9_-]+$'
  ),
  capture_id uuid,
  capture_until timestamptz,
  check ((capture_id is null) = (capture_until is null))
);
alter table private.apple_authorizations enable row level security;
revoke all on table private.apple_authorizations from public, anon, authenticated, service_role;

create function public.service_apple_authorization_ready()
returns boolean
language plpgsql
stable
security definer
set search_path = pg_catalog
as $$
begin
  perform private.require_service_role('apple_authorization_ready');
  return pg_catalog.to_regclass('private.apple_authorizations') is not null;
end;
$$;

-- Serialize capture leases and the deletion worker's token read on auth.users.
-- No outbound exchange starts after a deletion has become irrevocable, and
-- the worker cannot revoke while a previously started exchange is in flight.
create function public.service_begin_apple_authorization_capture(p_user_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v_capture_id uuid := pg_catalog.gen_random_uuid();
begin
  perform private.require_service_role('begin_apple_authorization_capture');
  perform 1 from auth.users where id = p_user_id for update;
  if not found or not exists (
    select 1 from auth.identities where user_id = p_user_id and provider = 'apple'
  ) or exists (
    select 1 from public.account_deletion_requests
    where user_id = p_user_id
      and status in ('processing', 'awaiting_identity_deletion', 'failed')
  ) then
    return null;
  end if;

  insert into private.apple_authorizations as stored (user_id, capture_id, capture_until)
  values (p_user_id, v_capture_id, pg_catalog.clock_timestamp() + interval '1 minute')
  on conflict (user_id) do update
  set capture_id = excluded.capture_id, capture_until = excluded.capture_until
  where stored.capture_until is null or stored.capture_until <= pg_catalog.clock_timestamp();
  if not found then return null; end if;
  return v_capture_id;
end;
$$;

create function public.service_finish_apple_authorization_capture(
  p_user_id uuid,
  p_capture_id uuid,
  p_apple_subject text,
  p_encrypted_refresh_token text
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  perform private.require_service_role('finish_apple_authorization_capture');
  perform 1 from auth.users where id = p_user_id for update;
  if not found then return false; end if;
  if p_encrypted_refresh_token is not null and not exists (
    select 1 from auth.identities
    where user_id = p_user_id and provider = 'apple' and provider_id = p_apple_subject
  ) then
    return false;
  end if;

  update private.apple_authorizations
  set encrypted_refresh_token = coalesce(p_encrypted_refresh_token, encrypted_refresh_token),
      capture_id = null,
      capture_until = null
  where user_id = p_user_id and capture_id = p_capture_id
    and capture_until > pg_catalog.clock_timestamp();
  return found;
end;
$$;

create function public.service_read_apple_authorization_for_deletion(p_user_id uuid)
returns text
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v_token text;
  v_capture_until timestamptz;
begin
  perform private.require_service_role('read_apple_authorization_for_deletion');
  perform 1 from auth.users where id = p_user_id for update;
  if not found then return null; end if;
  if not exists (
    select 1 from public.account_deletion_requests
    where user_id = p_user_id and status = 'awaiting_identity_deletion' and identity_claimed_at is not null
  ) then
    raise exception 'identity_deletion_not_claimed' using errcode = '55000';
  end if;

  select encrypted_refresh_token, capture_until into v_token, v_capture_until
  from private.apple_authorizations where user_id = p_user_id;
  if v_capture_until > pg_catalog.clock_timestamp() then
    raise exception 'apple_authorization_capture_in_progress' using errcode = '55000';
  end if;
  return v_token;
end;
$$;

revoke all on function public.service_apple_authorization_ready() from public, anon, authenticated;
revoke all on function public.service_begin_apple_authorization_capture(uuid) from public, anon, authenticated;
revoke all on function public.service_finish_apple_authorization_capture(uuid, uuid, text, text) from public, anon, authenticated;
revoke all on function public.service_read_apple_authorization_for_deletion(uuid) from public, anon, authenticated;
grant execute on function public.service_apple_authorization_ready() to service_role;
grant execute on function public.service_begin_apple_authorization_capture(uuid) to service_role;
grant execute on function public.service_finish_apple_authorization_capture(uuid, uuid, text, text) to service_role;
grant execute on function public.service_read_apple_authorization_for_deletion(uuid) to service_role;
