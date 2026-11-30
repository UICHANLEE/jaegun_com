begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions, pg_catalog;
select plan(6);

insert into auth.users(id,email,raw_app_meta_data)
values ('23110000-0000-4000-8000-000000000001','apple-isolated@apple-qa.invalid','{"provider":"apple"}'),
       ('23110000-0000-4000-8000-000000000002','google-isolated@apple-qa.invalid','{"provider":"google"}'),
       ('23110000-0000-4000-8000-000000000003','legacy-isolated@apple-qa.invalid','{"provider":"email"}'),
       ('23110000-0000-4000-8000-000000000004','legacy-unknown@apple-qa.invalid',null);
update auth.users set raw_user_meta_data = '{"provider":"apple"}'
where id = '23110000-0000-4000-8000-000000000004';

select lives_ok($$insert into auth.identities(provider_id,user_id,identity_data,provider)
  values ('apple-first','23110000-0000-4000-8000-000000000001','{"sub":"apple-first"}','apple')$$,
  'a new account can enroll its native Apple identity');
insert into auth.identities(provider_id,user_id,identity_data,provider)
values ('google-first','23110000-0000-4000-8000-000000000002','{"sub":"google-first"}','google');

select throws_ok($$insert into auth.identities(provider_id,user_id,identity_data,provider)
  values ('apple-autolink','23110000-0000-4000-8000-000000000002','{"sub":"apple-autolink"}','apple')$$,
  '23514','apple_identity_must_use_separate_account','Apple cannot change an existing Google account');
select throws_ok($$insert into auth.identities(provider_id,user_id,identity_data,provider)
  values ('google-autolink','23110000-0000-4000-8000-000000000001','{"sub":"google-autolink"}','google')$$,
  '23514','apple_identity_must_use_separate_account','Google cannot change an existing Apple account');
select throws_ok($$insert into auth.identities(provider_id,user_id,identity_data,provider)
  values ('apple-legacy','23110000-0000-4000-8000-000000000003','{"sub":"apple-legacy"}','apple')$$,
  '23514','apple_identity_must_use_separate_account','Apple cannot auto-link into a legacy email account without an identity row');
select throws_ok($$insert into auth.identities(provider_id,user_id,identity_data,provider)
  values ('apple-unknown','23110000-0000-4000-8000-000000000004','{"sub":"apple-unknown"}','apple')$$,
  '23514','apple_identity_must_use_separate_account','user-supplied metadata is not an Auth-owned Apple origin');
select lives_ok($$insert into auth.identities(provider_id,user_id,identity_data,provider)
  values ('email-existing','23110000-0000-4000-8000-000000000002','{"sub":"email-existing"}','email')$$,
  'the existing Google and email combination is unchanged');

select * from finish();
rollback;
