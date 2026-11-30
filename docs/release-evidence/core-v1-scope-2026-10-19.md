# Core v1.0 release candidate — 2026-10-19

Status: reduced-scope implementation and signed development-device update completed. **Not a production web deployment, TestFlight release, or App Store release.** Existing working-tree changes were preserved; no blanket commit/push, migration deployment or data deletion was performed.

## Shipping UI scope

Both clients expose 홈 / 모임 / 게시판 / 채팅 / 내 정보. Every account lands on the shared home. Authorized ministers and executives enter distinct management tools explicitly; role/scope checks and recent-Google requirements remain unchanged.

- Home: church identity, notices/recent posts, channel entry and worship/schedule entry. Removed faith/QT and live widgets, not merely their headings.
- Boards: existing posts/comments/media and protected anonymous-author handling preserved.
- Chat: ordinary DM and church public/invitation-only channels, existing media/reactions/report/block preserved. Game chat is deferred, not retroactively applied to DM.
- Events: registration/edit/cancel/recurrence and attendance responses retained; field surveys, allocations, QR and finance panels do not mount.
- Account: identity/church, appearance, consent/privacy, security, report/appeal, block and deletion retained. Optional private-faith withdrawal remains available even after the feature is hidden.
- Management: approvals and basic membership operations, safety/moderation and administrator incident/audit tools retained. Detailed governance, new hierarchical-office requests and financial assignment forms are deferred. Mandatory annual executive office validation for legacy base-role applications is preserved.

Deferred implementations and database grants/records are retained: minutes/finance, faith/QT, AI landing, live/video meetings, game chat, advanced governance and event logistics. The web handles old URLs **after auth/consent/onboarding**, before the deferred lazy view mounts. This is a product gate, not backend authorization. Direct API permission boundaries are not changed or advertised as disabled by this work.

Existing device home preferences are not silently rewritten: a faith-only saved layout gets a non-empty core fallback, isolated by account/church/mode. Core editors cannot re-add faith. Native screens guard child construction rather than concealing loaded child views.

## Additional correctness fixes

- A hidden signup-office discovery widget originally left the live onboarding button dependent on its options. Removed that dependency for core ordinary applications; empty optional requests retain their stable request UUID and server-side validation. Added live-mode component coverage so demo success cannot conceal this bug.
- Moved composer actor/draft binding to a layout effect: initialization/restore must finish before editable fields paint, preventing a just-entered title from racing a passive initial reset. The full regression test initially exposed a before-unload dirty-state failure; fixed the initialization ordering, reran the full suite and retained the regression test.
- Renamed the home channel creation link to 채널 만들기, distinguishing it from creating a calendar event.

## Verification evidence

- Web full regression run after composer fix: **70 files / 538 tests passed** (`/private/tmp/jaegun-core-v1-web-tests-verified.log`). This includes the new 12-case shipping-scope suite. Retained deferred-feature suites explicitly override the product flag to keep their regression checks alive; the shipping-scope suite does not override it.
- Separately added live onboarding regression plus unsaved-navigation checks: **2 files / 7 tests passed** (`/private/tmp/jaegun-core-v1-onboarding-verified.log`). Six are also in the full suite; the onboarding case is additional, not seven additional unique checks.
- TypeScript and web production build passed; deployed-bundle scan confirmed no demo personas/mock records (`/private/tmp/jaegun-core-v1-web-build-verified.log`). Later changes to test commands/documents do not constitute another web deployment.
- Design appearance/token tests: 5 passed; protected legacy runtime: 28 files passed; Edge security tests: 42 passed; secret scan and migration static lint passed. No backend schema change was required.
- Signed pure-SwiftUI Debug build: `** BUILD SUCCEEDED **` (`/private/tmp/jaegun-core-v1-native-build-final.log`). Updated app installed on connected iPhone 16 and process launch succeeded (`/private/tmp/jaegun-core-v1-install.json`, `/private/tmp/jaegun-core-v1-launch.json`). Compilation/install/launch are not XCTest or end-to-end evidence.
- Browser: live-config signed-out entry showed the distinct login page, Google button, recovery and signup links. Isolated explicitly labelled local demo at port 5183 was used to inspect home and account menus. Old minutes URL showed the deferred notice rather than loading records. Screenshot `/private/tmp/jaegun-core-v1-home.png`. Demo inspection is not production-account validation.
- `npm run test:core-v1`: **8 files / 34 tests passed**, providing a repeatable focused entry point for shipping routes, onboarding, chat drafts, post lookup, events and login/consent (`/private/tmp/jaegun-core-v1-gate.log`). These overlap the regression totals, not 34 additional unique tests.
- Native performance/entry helper tests: **6 passed**, including actual Swift worker/router harnesses and static integration checks. Strict RPC inventory guard unit tests: **3 passed**. Neither is an XCTest/device UX pass.

## Release blockers — not waived

1. Fresh production metadata inventory in `core-v1-rpcs-2026-10-19.json` covered 94 literal native RPC names. The strict release checker still reports **4 missing**: `church_live_command`, `church_live_snapshot`, `meeting_command`, `meeting_snapshot`. These belong to deferred views, but the existing release inventory intentionally still covers retained source. The checker was not weakened, and dormant migrations were not applied simply to turn it green. A separately verified shipping-source separation or approved compatible backend implementation is needed before this strict gate clears.
2. Actual account-to-account DM/channel image transmission, new signup/approval, event creation/RSVP and account/safety flows on the updated iPhone still require real-user validation. User participation is requested; no consent or participation acknowledgement was checked on a user's behalf.
3. Native XCTest/device layout/keyboard/large-text/slow-network runs, release signing/archive and store submission gates remain separate. Existing dependency/security/review requirements are not waived by narrowing menus.
4. Production frontend deployment and Git push were not performed in this turn. Production continues to use its previous deployed web bundle until explicitly released.
