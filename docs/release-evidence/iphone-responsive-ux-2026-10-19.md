# iPhone adaptive layout stabilization — 2026-10-19

## Implemented

- Native: keep retained NavigationStacks inside the system five-tab TabView. Remove the extra custom tab strip/inset outside TabView; iOS now owns tab-bar geometry and home-indicator safe areas.
- Native: reserve bottom layout space for the latest-message control instead of overlaying messages. Conversation detail hides the main tab bar, leaving the composer in its own safe-area inset. Interactive keyboard dismissal is enabled for common lists/forms and chat.
- Native: common pages and home reserve trailing safe-area spacing. At accessibility text sizes the compact navigation brand uses the real raster mark and accessible name without crowding the toolbar with a large wordmark.
- Web: ResizeObserver measures the fixed navigation. Content padding tracks its actual height and cleans up on route changes; labels can wrap and focus scrolling reserves the navigation area. Existing keyboard and protected-session behavior is unchanged.
- Login/logout entry changes from the preceding request remain in the working tree and installed app. No unrelated work was discarded.

## Browser evidence

In-app browser, isolated local demo, not production-account data. Viewport override was reset after checks and the original home route restored.

| Viewport | Actual observation |
| --- | --- |
| 375 × 667 | Home's final church link bottom 544.77, navigation top 599; content padding 92px |
| 430 × 932 | Home navigation height 68px, measured content padding 92px |
| 320 × 568 | More's visible logout bottom 476.20, navigation top 500 |
| 844 × 390 | More's visible logout bottom 297.83, navigation top 322 |
| 768 × 1024 | More's visible logout bottom 888.33, navigation top 956 |

Screenshots captured and visually inspected:

![Home bottom, narrow viewport](/private/tmp/jaegun-responsive-ux/home-375-bottom.png)

![More bottom, minimum viewport](/private/tmp/jaegun-responsive-ux/more-320-bottom.png)

## Native verification

- Signed Debug device build succeeded (`/private/tmp/jaegun-responsive-device-final.log`).
- Update installation succeeded on connected iPhone 16, bundle `com.uichanlee.jaegun`; no uninstall/data deletion.
- CoreDevice confirmed app launch (`/private/tmp/jaegun-responsive-launch.json`).
- iPhone 17 Pro simulator executed `NativeSecurityTests.testCommunityNavigationMatchesWebDestinations`: 1 passed. This checks destination metadata, not screen scrolling or visual geometry (`/private/tmp/jaegun-responsive-native-tests.log`).
- Simulator UI capture through computer-use failed with AppleEvent timeout. All-device native scroll gestures, keyboard transitions, accessibility text and actual-screen screenshots remain unverified. Installation/compilation must not be described as completing those tests.

## Additional checks

- Web typecheck and production bundle build passed.
- Protected legacy runtime: 28 files intact. Shared light/dark palette: 5 tests passed.
- Added two ResizeObserver tests covering growing menu height, route removal/recreation and cleanup. Final full web suite passed: 68 files / 516 tests, 53.77s (`/private/tmp/jaegun-responsive-web-verified.log`).
- Earlier web runs had timeout failures under concurrent build load; nested root npm invocation also did not forward the worker flag. Final verification invokes the web package directly with an explicit worker count. No test timeout was increased.

## Release boundary

No GitHub push, production web deployment or DB change in this task. This is a development app update, not App Store release approval. The pre-existing missing live/meeting server RPC release blocker remains unchanged.
