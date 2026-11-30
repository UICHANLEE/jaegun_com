-- Publish the Apple-capable required contract as one transaction. Optional
-- faith consent, prior acceptance, and account/membership records are untouched.
begin;

lock table public.consent_documents in exclusive mode;
do $$
declare
  v_transition_at timestamptz := pg_catalog.statement_timestamp();
  v_affected integer;
begin
  if not private.has_exact_current_consent_contract() then
    raise exception 'unexpected_active_consent_contract';
  end if;

  update public.consent_documents set retired_at = v_transition_at
  where required and retired_at is null;
  get diagnostics v_affected = row_count;
  if v_affected <> 5 then
    raise exception 'consent_retirement_count_mismatch';
  end if;

  insert into public.consent_documents (
    document_key, version, locale, title, document_url, content_sha256,
    required, published_at, effective_at, retired_at
  ) values
    ('privacy_policy', '2026-11-23', 'ko-KR', '개인정보 수집·이용 동의', '/legal/privacy/2026-11-23', '52ef32fc887c4fc51a5deb143df0e44b28dc14e85ed3ce9d6cae4f4485b5bbb2', true, v_transition_at, v_transition_at, null),
    ('sensitive_information', '2026-11-23', 'ko-KR', '종교 관련 민감정보 처리 동의', '/legal/sensitive/2026-11-23', '160090cb072a66a547a9dc64f5b19a76d03ae4d9c6611b31c7c0c876d1569748', true, v_transition_at, v_transition_at, null),
    ('overseas_transfer', '2026-11-23', 'ko-KR', '개인정보 국외 이전 동의', '/legal/overseas/2026-11-23', 'b40a2772f48c8f17809a8fdbb69cc13c53325806b0107dc77466b595310a6a65', true, v_transition_at, v_transition_at, null),
    ('terms_of_service', '2026-11-23', 'ko-KR', '이용약관 및 만 14세 이상 확인', '/legal/terms/2026-11-23', '9f5c6d6427ef1afb1105ee09451157a5ca88547afeba617f384b6716a57a0395', true, v_transition_at, v_transition_at, null),
    ('community_guidelines', '2026-11-23', 'ko-KR', '공동체 운영정책', '/legal/community/2026-11-23', 'b8a738795226e6d76ebf4749dd41677fc7235714da5e248a1ae6999819911320', true, v_transition_at, v_transition_at, null);
end;
$$;

-- The same fail-closed contract guards nested email signup, explicit RPC
-- acceptance (including the 14+ terms), and protected community access.
create or replace function private.has_exact_current_consent_contract()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog
as $$
  select (select pg_catalog.count(*) from public.consent_documents where required and retired_at is null) = 5
    and (select pg_catalog.count(*) from public.consent_documents as document
      join (values
        ('privacy_policy', '개인정보 수집·이용 동의', '/legal/privacy/2026-11-23', '52ef32fc887c4fc51a5deb143df0e44b28dc14e85ed3ce9d6cae4f4485b5bbb2'),
        ('sensitive_information', '종교 관련 민감정보 처리 동의', '/legal/sensitive/2026-11-23', '160090cb072a66a547a9dc64f5b19a76d03ae4d9c6611b31c7c0c876d1569748'),
        ('overseas_transfer', '개인정보 국외 이전 동의', '/legal/overseas/2026-11-23', 'b40a2772f48c8f17809a8fdbb69cc13c53325806b0107dc77466b595310a6a65'),
        ('terms_of_service', '이용약관 및 만 14세 이상 확인', '/legal/terms/2026-11-23', '9f5c6d6427ef1afb1105ee09451157a5ca88547afeba617f384b6716a57a0395'),
        ('community_guidelines', '공동체 운영정책', '/legal/community/2026-11-23', 'b8a738795226e6d76ebf4749dd41677fc7235714da5e248a1ae6999819911320')
      ) as expected(document_key, title, document_url, content_sha256)
        on expected.document_key = document.document_key
        and expected.title = document.title
        and expected.document_url = document.document_url
        and expected.content_sha256 = document.content_sha256
      where document.required and document.retired_at is null
        and document.version = '2026-11-23' and document.locale = 'ko-KR'
        and document.published_at <= pg_catalog.statement_timestamp()
        and document.effective_at <= pg_catalog.statement_timestamp()) = 5;
$$;
revoke all on function private.has_exact_current_consent_contract() from public, anon, authenticated;

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v_name text;
  v_required_consents jsonb := new.raw_user_meta_data -> 'accepted_required_consents';
begin
  v_name := coalesce(
    nullif(pg_catalog.btrim(new.raw_user_meta_data ->> 'display_name'), ''),
    nullif(pg_catalog.btrim(new.raw_user_meta_data ->> 'full_name'), ''),
    nullif(pg_catalog.btrim(new.raw_user_meta_data ->> 'name'), ''),
    '사용자'
  );
  insert into public.profiles (id, display_name)
  values (new.id, pg_catalog.left(v_name, 80))
  on conflict (id) do nothing;

  -- Only Auth-owned email signup plus the exact nested true/version decisions
  -- records consent here. Apple and Google require explicit post-identity consent.
  if new.raw_app_meta_data ->> 'provider' = 'email'
    and new.raw_user_meta_data ->> 'consent_contract' = 'required-consents-v2'
    and pg_catalog.jsonb_typeof(v_required_consents) = 'object' then
    lock table public.consent_documents in share mode;
    if private.has_exact_current_consent_contract()
      and v_required_consents = (
        select pg_catalog.jsonb_object_agg(document_key,
          pg_catalog.jsonb_build_object('accepted', true, 'version', version))
        from public.consent_documents where required and retired_at is null
      ) then
      insert into public.user_consents (user_id, document_key, document_version, accepted, source)
      select new.id, document_key, version, true, 'signup_metadata'
      from public.consent_documents where required and retired_at is null
      order by document_key;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.handle_new_auth_user() from public, anon, authenticated;

create or replace function private.has_current_required_consents(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog
as $$
  select p_user_id is not null
    and private.has_exact_current_consent_contract()
    -- An Apple ID token alone can create a session, but cannot open community
    -- access before the server holds a token to revoke at final deletion.
    and (
      not exists (
        select 1 from auth.identities
        where user_id = p_user_id and provider = 'apple'
      )
      or exists (
        select 1 from private.apple_authorizations
        where user_id = p_user_id and encrypted_refresh_token is not null
      )
    )
    -- Each independent decision, including the 14+ terms, must be current.
    and not exists (
      select 1 from public.consent_documents as document
      where document.required and document.retired_at is null
        and not coalesce((
          select consent.accepted and consent.withdrawn_at is null
          from public.user_consents as consent
          where consent.user_id = p_user_id
            and consent.document_key = document.document_key
            and consent.document_version = document.version
          order by consent.recorded_at desc, consent.id desc limit 1
        ), false)
    );
$$;
revoke all on function private.has_current_required_consents(uuid) from public, anon, authenticated;
grant execute on function private.has_current_required_consents(uuid) to authenticated, service_role;

create or replace function public.save_my_privacy_preferences_v2(
  p_required_consents jsonb,
  p_avatar_visible boolean,
  p_church_title_visible boolean,
  p_email_visible boolean,
  p_bio_visible boolean
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  v_actor_id uuid := auth.uid();
  v_expected jsonb;
  v_document record;
  v_directory_visibility text;
begin
  if v_actor_id is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  lock table public.consent_documents in share mode;

  select pg_catalog.jsonb_object_agg(document.document_key, document.version)
  into v_expected
  from public.consent_documents as document
  where document.required
    and document.retired_at is null
    and document.published_at <= pg_catalog.statement_timestamp()
    and document.effective_at <= pg_catalog.statement_timestamp();

  if pg_catalog.jsonb_typeof(p_required_consents) is distinct from 'object'
    or not private.has_exact_current_consent_contract()
    or p_required_consents is distinct from v_expected then
    raise exception 'current_required_consents_mismatch' using errcode = '23514';
  end if;

  for v_document in
    select document.document_key, document.version
    from public.consent_documents as document
    where document.required
      and document.retired_at is null
      and document.published_at <= pg_catalog.statement_timestamp()
      and document.effective_at <= pg_catalog.statement_timestamp()
    order by document.document_key
  loop
    if not coalesce(
      (
        select consent.accepted and consent.withdrawn_at is null
        from public.user_consents as consent
        where consent.user_id = v_actor_id
          and consent.document_key = v_document.document_key
          and consent.document_version = v_document.version
        order by consent.recorded_at desc, consent.id desc
        limit 1
      ),
      false
    ) then
      insert into public.user_consents (
        user_id,
        document_key,
        document_version,
        accepted,
        source
      )
      values (
        v_actor_id,
        v_document.document_key,
        v_document.version,
        true,
        'app'
      );
    end if;
  end loop;

  v_directory_visibility := case
    when coalesce(p_avatar_visible, false)
      or coalesce(p_email_visible, false)
      or coalesce(p_bio_visible, false) then 'church_profile'
    when coalesce(p_church_title_visible, false) then 'name_only'
    else 'private'
  end;

  insert into public.privacy_preferences (
    user_id,
    directory_visibility,
    analytics_opt_in,
    avatar_visible,
    church_title_visible,
    email_visible,
    bio_visible
  )
  values (
    v_actor_id,
    v_directory_visibility,
    false,
    coalesce(p_avatar_visible, false),
    coalesce(p_church_title_visible, false),
    coalesce(p_email_visible, false),
    coalesce(p_bio_visible, false)
  )
  on conflict (user_id)
  do update set
    directory_visibility = excluded.directory_visibility,
    avatar_visible = excluded.avatar_visible,
    church_title_visible = excluded.church_title_visible,
    email_visible = excluded.email_visible,
    bio_visible = excluded.bio_visible;

  insert into public.notification_preferences (user_id)
  values (v_actor_id)
  on conflict (user_id) do nothing;

  perform private.write_audit(
    v_actor_id,
    'privacy.preferences_updated',
    'profile',
    v_actor_id,
    null,
    v_actor_id,
    pg_catalog.jsonb_build_object(
      'required_document_keys', (
        select pg_catalog.jsonb_agg(key order by key)
        from pg_catalog.jsonb_object_keys(v_expected) as key
      ),
      'directory_visibility', v_directory_visibility
    )
  );

  return public.get_my_safety_privacy_state();
end;
$$;

revoke all on function public.save_my_privacy_preferences_v2(
  jsonb,
  boolean,
  boolean,
  boolean,
  boolean
) from public, anon, authenticated;
grant execute on function public.save_my_privacy_preferences_v2(
  jsonb,
  boolean,
  boolean,
  boolean,
  boolean
) to authenticated;

-- Refuse to commit any incomplete or internally mismatched activation.
do $$
begin
  if not private.has_exact_current_consent_contract() then
    raise exception 'unexpected_apple_consent_contract';
  end if;
end;
$$;

commit;
