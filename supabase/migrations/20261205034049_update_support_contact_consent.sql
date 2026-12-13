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
    ('privacy_policy', '2026-12-05', 'ko-KR', '개인정보 수집·이용 동의', '/legal/privacy/2026-12-05', '6bb980421e433d7260e60b667ee40b217a379b609a513f9f77d81bb5a3619683', true, v_transition_at, v_transition_at, null),
    ('sensitive_information', '2026-12-05', 'ko-KR', '종교 관련 민감정보 처리 동의', '/legal/sensitive/2026-12-05', 'bd0b2767a3054cde884d64a7d4da0c66d74dcb08405407984b79cb56b436c947', true, v_transition_at, v_transition_at, null),
    ('overseas_transfer', '2026-12-05', 'ko-KR', '개인정보 국외 이전 동의', '/legal/overseas/2026-12-05', '767aa291e06dd653450dcc8287efb5f3457165237572d84198ad4e0f4f8553e0', true, v_transition_at, v_transition_at, null),
    ('terms_of_service', '2026-12-05', 'ko-KR', '이용약관 및 만 14세 이상 확인', '/legal/terms/2026-12-05', 'e680e8da7680dfacee12c5de412d57fff6f98c1d72569fdb4403c72c3424d65a', true, v_transition_at, v_transition_at, null),
    ('community_guidelines', '2026-12-05', 'ko-KR', '공동체 운영정책', '/legal/community/2026-12-05', '7e2a219291c6a412cc80cd62ec539f0f77e67459dd7e45c5e9ec9b39aa6bc78b', true, v_transition_at, v_transition_at, null);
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
        ('privacy_policy', '개인정보 수집·이용 동의', '/legal/privacy/2026-12-05', '6bb980421e433d7260e60b667ee40b217a379b609a513f9f77d81bb5a3619683'),
        ('sensitive_information', '종교 관련 민감정보 처리 동의', '/legal/sensitive/2026-12-05', 'bd0b2767a3054cde884d64a7d4da0c66d74dcb08405407984b79cb56b436c947'),
        ('overseas_transfer', '개인정보 국외 이전 동의', '/legal/overseas/2026-12-05', '767aa291e06dd653450dcc8287efb5f3457165237572d84198ad4e0f4f8553e0'),
        ('terms_of_service', '이용약관 및 만 14세 이상 확인', '/legal/terms/2026-12-05', 'e680e8da7680dfacee12c5de412d57fff6f98c1d72569fdb4403c72c3424d65a'),
        ('community_guidelines', '공동체 운영정책', '/legal/community/2026-12-05', '7e2a219291c6a412cc80cd62ec539f0f77e67459dd7e45c5e9ec9b39aa6bc78b')
      ) as expected(document_key, title, document_url, content_sha256)
        on expected.document_key = document.document_key
        and expected.title = document.title
        and expected.document_url = document.document_url
        and expected.content_sha256 = document.content_sha256
      where document.required and document.retired_at is null
        and document.version = '2026-12-05' and document.locale = 'ko-KR'
        and document.published_at <= pg_catalog.statement_timestamp()
        and document.effective_at <= pg_catalog.statement_timestamp()) = 5;
$$;
revoke all on function private.has_exact_current_consent_contract() from public, anon, authenticated;

do $$ begin if not private.has_exact_current_consent_contract() then raise exception 'unexpected_contact_consent_contract'; end if; end $$;
commit;

