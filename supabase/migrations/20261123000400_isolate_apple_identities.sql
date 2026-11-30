-- GoTrue's verified-email auto-linking would merge Apple into an existing
-- Google account and disable its provider-specific management proof. Reject
-- automatic linking rather than let Apple sign in as an existing account.
create function private.require_separate_apple_identity()
returns trigger language plpgsql security definer set search_path = pg_catalog as $$
declare
  v_account_provider text;
begin
  -- Serialize concurrent first identities for the same Auth user, including
  -- other-provider inserts that race the first Apple identity.
  select raw_app_meta_data ->> 'provider' into v_account_provider
  from auth.users where id = new.user_id for update;

  -- GoTrue also auto-links by matching auth.users.email when a legacy account
  -- has no identity rows. A new GoTrue user already has its Auth-owned provider
  -- in app metadata before GoTrue inserts the first identity.
  if (new.provider = 'apple') <> (coalesce(v_account_provider, '') = 'apple')
    or exists (
      select 1 from auth.identities as other
      where other.user_id = new.user_id
        and (other.provider = 'apple') <> (new.provider = 'apple')
    ) then
    raise exception 'apple_identity_must_use_separate_account' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function private.require_separate_apple_identity() from public, anon, authenticated;

create trigger require_separate_apple_identity
before insert on auth.identities
for each row execute function private.require_separate_apple_identity();
