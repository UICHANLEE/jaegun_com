# PPT-confirmed game whispers — 2026-10-19

## Presentation correction

All web/native menu, heading, action, error and accessibility labels use `채팅`, not `밀담`. Internal routes/RPC names are unchanged. New-session notice defaults use the same neutral term through migration `20261019053106_chat_presentation_label`; existing explanations and acknowledgements are not rewritten. PPT acknowledgement, operator checks, auditing and retention are unchanged.

Verification: 41 targeted web tests passed; the final five conversation tests passed again after a test type correction. Web production build and signed iPhone Debug build passed. Updated app installed on the connected iPhone; launch was denied because the device was locked. No Git push or web production deployment was performed for this correction.

## Scope

The user clarified the intended chat oversight as game 밀담, with PPT explanation before participation and no recurring conversation banner or per-read notification. The implementation uses the chat destination and familiar conversation layout, but separate game records. It does not reinterpret, archive or grant operator access to pre-existing ordinary DMs.

Implemented on web and pure SwiftUI:

- Operator creates a game with exact church and PPT title/version, explicitly attesting to the planned explanation. No attestation is preselected.
- Each participant personally confirms the exact PPT version and fixed operator-access/30-day-deletion notice once, before joining. No confirmation is inferred from login.
- The designated game operator randomly pairs eligible, confirmed members. A game is capped at 200 participants. Existing pairs are not silently rematched; odd and mutually blocked participants remain waiting.
- Text conversation, own-message deletion, text evidence submission and older-message loading. No new media or attachment preservation path is introduced.
- Operator sees pair/evidence counts and explicitly selects a room to read, with fresh server-bound Google proof and a recorded reason. The operator cannot query ordinary DM tables or another operator's game.
- Current consent, live Auth session, expected actor, exact church membership, participant acknowledgement, blocks, leaving and membership revocation are server boundaries. Membership reactivation does not restore revoked participation.
- Known server rejections permit correcting a draft; uncertain transport results retain the operation UUID for idempotent retry. Account/route transitions discard protected UI state. Operator result display is bounded to 60 seconds and clears on backgrounding.

## Deleted-message lifecycle

Only messages newly authored inside an acknowledged game can enter the private deletion-evidence table. The participant immediately sees a tombstone. The designated operator can read the retained body only before its 30-day deadline, with the normal operator checks. At expiry the read path returns no retained body even if cleanup is delayed.

A single active pg_cron job runs every minute, deleting at most 1,000 expired rows per invocation. This is a primary-database cleanup, not a claim that managed provider backups instantly erase historical pages. No retention or scanner job for existing ordinary messages was enabled.

## Verification

- Strict pgTAP rollback preflight: **36 tests passed**. Synthetic actors exercised acknowledgement, matching, repeat calls, wrong actor/operator/room, deleted-body masking, audited operator reads, expiry, cleanup, blocks, membership revocation/reactivation, leaving and closing. No real participant consent or role was changed.
- Final full web suite: **69 files / 521 tests passed**, 68.21s (`/private/tmp/jaegun-whisper-web-final-all.log`). Five new UI tests cover explicit acknowledgement, demo refusal, duplicate join, connection failure and no banner/deleted-body masking in conversations.
- Web production build, typecheck, secret scan, migration lint, 28-file protected-runtime check and 5 shared-theme checks passed.
- Signed device build succeeded (`/private/tmp/jaegun-whisper-native-verified.log`). Update installed on connected iPhone 16, preserving its existing app data (`/private/tmp/jaegun-whisper-install.json`). Launch verification was blocked by device lock (`/private/tmp/jaegun-whisper-launch.json`). No multi-user physical-device gameplay was claimed.
- In-app browser reached the local lobby and correctly rejected demo-backed play. This is a routing/gate check, not an authenticated live-game visual test. The user's existing post draft was not navigated away from.

During expansion, one fixture omitted the membership end timestamp and a later assertion checked leaving after closing the game. The fixtures/order were corrected; no authorization was weakened or test timeout increased. A CLI fallback was used after the connector returned an expired request state.

## Deployment state

Only `20261019045252_game_whisper_sessions.sql` was applied to production project `opwzujhfsxqaivtbjewg` and recorded in migration history. No bulk pending migration application occurred.

Post-apply metadata confirmed: game RPC exists, all six private tables have RLS, anon has no RPC execute, authenticated/anon have no direct table grants, and exactly one expiry job is active. There were **0 actual games and 0 participant acknowledgements** at verification. No real game, PPT attestation or participant acceptance was generated by the agent.

The previous incident-only drafts were moved to `docs/deferred/` and are not active imports, native calls or deployable migrations. They remain recoverable source material. The corresponding superseded table does not exist in production.

No GitHub push or production web deployment in this turn. The phone update is a development build, not App Store approval; the independent pre-existing meeting/live RPC release blockers are unchanged.

## Security advisor notes

New private RPC-only tables add six intentional [RLS-without-policy informational notices](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy); direct grants remain absent. The guarded game RPC adds one expected [authenticated SECURITY DEFINER advisory](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable).

Pre-existing unrelated warnings remain: one [anon-executable SECURITY DEFINER](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable) and [disabled leaked-password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection). No unrelated authentication settings or functions were changed.
