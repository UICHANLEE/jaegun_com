# SwiftUI iOS 출시 게이트

이 문서는 현재 저장소의 iPhone 앱 구성과 출시 전 확인할 조건을 안내한다. **출시 승인이나 현재 운영 상태의 증거가 아니다.** 과거 Capacitor 앱의 판정과 명령은 [역사 기록](ios-app-store-1.0.md)에 남겨 두었으며 이 앱에 적용하지 않는다.

개인 팀으로 심사를 시도할 때 쓰는 현재의 [App Review 입력 작업지와 출시 옵션](swiftui-app-review-1.0.md)에는 수동 출시, 합성 심사 계정과 제출 전 운영 확인 순서를 정리한다. 이 경로는 민감정보에 대한 Apple의 운영 법인 명의 판단을 면제하지 않는다.

## 현재 구성

- `apps/ios-native/`의 독립 SwiftUI 앱이다. 화면은 SwiftUI, 통신은 URLSession, 인증 저장은 Keychain, Google 인증은 시스템 `ASWebAuthenticationSession`을 사용한다. Capacitor 웹 번들이나 Vercel 페이지가 앱 셸이 아니다. ([네이티브 README](../../apps/ios-native/README.md))
- [project.yml](../../apps/ios-native/project.yml)의 최소 버전은 **iOS 18.0**, 대상은 iPhone (`TARGETED_DEVICE_FAMILY: 1`), 방향은 세로다. XcodeGen 프로젝트는 이 파일을 기준으로 생성한다. 카메라·마이크·사진 보관함 사용 설명이 선언되어 있다. 선언만으로 실제 사용 여부나 심사 적합성이 증명되지는 않는다.
- 2026-10-19 축소 v1 범위는 홈·모임·게시판·채팅·내 정보다. 공지, 게시물과 댓글/사진, 일반 DM·채널, 일정/참석, 계정과 역할별 기본 관리 및 안전 기능을 유지하고 회의록·회계, 신앙/QT, AI, 영상회의·라이브, 게임 채팅, 고급 거버넌스와 행사 현장 기능은 연기한다. 상세 범위와 과거 검증은 [축소 범위 기록](../release-evidence/core-v1-scope-2026-10-19.md)을 참조한다. UI 축소가 서버 권한 변경이나 출시 준비 완료를 뜻하지 않는다.

## 빌드 및 RPC 사전 점검

저장소 루트에서 실행한다. 공개 Supabase 설정은 로컬 `NativePublicConfig.xcconfig`에만 두며 관리자 비밀 키를 넣지 않는다. XcodeGen과 Xcode 및 프로젝트 의존성이 필요하다.

```sh
npm run build:ios
npm run check:release-rpcs -- --sql
# 승인된 운영 프로젝트에서 위 읽기 전용 SQL을 실행하고 결과 snapshot 객체를 JSON으로 저장
npm run check:release-rpcs -- --snapshot /absolute/path.json
npm run preflight:ios -- --rpc-snapshot=/absolute/path.json
npm run test:release-rpcs
```

`build:ios`는 Debug 시뮬레이터 빌드다. `preflight:ios`는 먼저 현재 Swift 소스의 리터럴 RPC 목록과 운영 메타데이터를 비교한 뒤 XcodeGen 및 **서명 없는** 일반 iOS Release 빌드를 수행한다. Snapshot은 서버 시각 기준 15분 이내, 올바른 프로젝트, 현재 호출 목록을 포함해야 한다. 누락·오래된 snapshot이나 누락 RPC는 차단한다. 함수 이름의 존재만 검사하므로 시그니처·권한·RLS·동적 호출·Edge Functions·실기기 동작은 별도 검증한다. ([검사 코드](../../scripts/releases/check-native-rpcs.mjs), [빌드 코드](../../scripts/build-ios-native.mjs))

2026-11-16 사전 점검에서는 당시 94개 리터럴 RPC 중 `church_live_command`, `church_live_snapshot`, `meeting_command`, `meeting_snapshot` 네 개가 누락되었다. 이는 **과거 관찰**이며 현재 운영 DB 상태가 아니다. 보류된 영상회의·라이브 소스는 보존하되 앱 타깃에서 제외했다. 출시 소스에 대한 최신 snapshot으로 다시 확인해야 하며, 검사를 통과시키려고 대기 중 마이그레이션을 일괄 적용하지 않는다.

같은 날 보류된 영상 소스와 Jitsi 의존성 분리 후 무서명 iOS Release 컴파일 및 RPC 검사기 테스트를 통과했다. 최신 운영 메타데이터에서 출시 소스의 리터럴 RPC 90개 중 누락은 0개였다. 존재 여부만 확인한 것으로 시그니처·grants·RLS·동적 호출·Edge Functions·실기기 동작, 서명된 Archive 또는 출시 승인을 증명하지 않는다.

2026-11-16 버전 1.0 빌드 2를 팀 `B9KPYFH6QC`의 Apple Distribution 인증서로 서명해 App Store Connect에 업로드했다. Xcode는 업로드 성공 및 Apple 처리 중 상태를 보고했다. TestFlight 가용성·실기기 시험·운영 법인 계정 적합성·App Review 승인은 별도 확인이 필요하다.

같은 날 홈·로그인 디자인을 반영한 1.0 빌드 3은 운영 RPC 90개 존재 확인 후 App Store Connect에 업로드했다. iPhone 17 시뮬레이터에서 로그인 화면을 확인했다. 회원 홈의 실제 로그인 화면과 실기기 TestFlight 검증은 별도로 필요하다.

1.0 빌드 4는 같은 날 사용자가 지정한 주보형 웹 화면을 기준으로 네이티브 홈·로그인을 다시 조정해 업로드했다. 운영 RPC 90개 존재와 시뮬레이터 로그인 화면을 확인했으며, 회원 홈과 실제 기기에서의 시각·기능 검증은 완료되지 않았다.

1.0 빌드 5는 주보형 홈과 로그인 화면의 긴 이름·큰 글씨 대응, 정보 계층 및 입력 상태를 다듬어 업로드했다. 운영 메타데이터에서 리터럴 RPC 90개의 존재를 확인했고 iPhone 17 시뮬레이터에서 밝은·어두운 로그인 화면을 확인했다. 회원 홈의 실제 로그인 화면과 실기기 TestFlight 검증은 확인하지 않았다.

1.0 빌드 6은 주보형 로그인과 홈의 녹색 배경·글자·버튼을 무채색과 파란색으로 바꾸고 교회 로고 원본은 유지해 업로드했다. 운영 RPC 90개의 존재와 iPhone 17 시뮬레이터 로그인 화면의 밝은·어두운 모드를 확인했다. 로그인 후 홈과 실기기 검증은 별도로 필요하다.

1.0 빌드 7은 커뮤니티 탭 상단의 잘려 보이는 중복 로고를 제거하고 홈 본문의 로고와 관리 진입을 유지해 업로드했다. 운영 RPC 90개 존재 확인과 시뮬레이터 빌드·실행을 완료했으며, 로그인 후 홈과 실제 기기 화면은 별도 확인이 필요하다.

## 출시 차단 및 별도 증거

아래 항목에 최신 근거가 없으면 출시 준비 완료로 판정하지 않는다. TestFlight와 App Review는 각각 필요한 절차와 증거를 확인한다.

[`iOS native tests`](../../.github/workflows/ios-native.yml)는 변경된 SwiftUI 소스를 시뮬레이터에서 빌드하고 XCTest를 실행한다. 이 자동 검사는 운영 연결이나 제출을 하지 않는다. 제출 후보와 동일한 TestFlight 빌드에 대해, 권한을 분리한 합성 계정으로 일반 회원 가입·승인 및 게시, 두 계정 간 DM/채널, 일정 참석, 신고/차단, 삭제 예약·취소를 실제 iPhone에서 확인하고 결과를 빌드 번호와 함께 남긴다. 실제 삭제 완료 및 운영 경보 수신은 승인된 별도 환경에서 확인한다.

1. **운영 계약:** 최신 운영 RPC inventory 통과, 실제 시그니처·grants·RLS·동적 RPC와 Edge Functions 배포 및 보안 확인. 동의, 역할·범위, 미디어, 신고·차단·이의제기, 계정 삭제 등 백엔드 경계를 실제 운영 환경에서 검증한다.
2. **사용자 흐름과 실기기:** 실제 계정의 Google 인증 복귀, 가입·승인, 게시/사진, DM·채널 미디어, 일정 생성/참석 및 계정·안전 흐름을 확인한다. 설치·재설치·복구·오프라인·느린 네트워크·키보드·안전 영역·큰 글씨·VoiceOver도 지원 기기에서 시험한다. 개발 빌드의 설치·실행은 XCTest나 종단간 시험을 대신하지 않는다.
3. **서명과 배포:** 최종 조직 계정·App ID·Team ID·인증서·프로비저닝 및 인증 복귀 도메인 설정을 확인하고 서명된 Archive, 검증, TestFlight와 실제 기기 결과를 확보한다. 무서명 Release 컴파일만으로 충족되지 않는다.
4. **개인정보와 운영:** 실제 앱과 공급자 처리에 맞는 Privacy Manifest, App Privacy와 동의·국외이전 고지, UGC 신고·차단 및 운영 인력/SLA, 삭제 처리·모니터링·실제 삭제 증거를 확인한다. 이전 Capacitor 문서의 권한·업로드·개인정보 선언을 복사하지 않는다.
5. **심사:** 현재 제출 SDK와 소셜 로그인 등 심사 요건을 확인하고 App Store Connect 메타데이터와 합성 데이터 심사 계정 및 재현 가능한 심사 경로를 준비한다. 최종 제출 빌드에서 직접 확인한다.

동시 출시 준비 점검에서는 운영 메타데이터 기준 리터럴 RPC 90개 중 누락 0개, 운영 AASA의 현재 App ID 및 소셜 콜백, 연결된 iPhone 16에서 설치된 `1.0(7)` 실행을 각각 확인했다. 설치본 실행은 App Store Connect에 업로드한 `1.0(8)`의 TestFlight 처리나 로그인·승인·게시·채팅 검증이 아니다. 운영 Auth는 Google이 활성화돼 있고 Apple은 비활성이다. 동등한 신규 가입 경로와 개인정보 공개를 검증하되, 민감한 관리 작업의 서버 검증 Google 인증 정책은 별개로 유지한다.

현재 소스로 무서명 기기용 iOS Release 컴파일을 별도로 통과했다. 서명한 새 Archive를 만들거나 App Store Connect에 업로드하지 않았다.

2026-10-19 개발 기기 빌드와 설치 기록은 [축소 범위 증거](../release-evidence/core-v1-scope-2026-10-19.md)에 있으며, TestFlight 또는 App Store 출시 증거가 아니다. 현재 출시 여부는 새 운영·기기·서명 증거로 별도 판정한다.

## iOS Apple 로그인 전환

2026-11-23: 서명된 `1.0(10)`의 Apple 로그인 권한을 확인하고 App Store Connect에 업로드했다. Apple은 패키지 처리 중으로 응답했다. 운영 Auth의 Apple 제공자는 비활성이었고 토큰 보관 Edge Function이 배포되지 않아, Apple 실기기 인증·삭제와 App Review 제출은 진행하지 않았다.

2026-12-01: `1.0(11)`을 기존 내부 TestFlight 그룹에 배정했다. 동의 호환 웹 `dpl_BEoQNjeHteATmVBtrbdPCntekAdy`를 운영 도메인에 반영하고 아래 세 SQL과 Apple 관련 Edge Function 세 개를 배포했다. 운영 웹의 재동의 화면에서 새 문서 5건과 14세 확인을 확인했다. 운영 Auth는 Apple·Google 모두 활성이고 Apple 허용 대상은 `com.uichanlee.jaegun`만 등록했다. 운영 토큰 보관 readiness 및 리터럴 RPC 90개 존재를 확인했다. Apple 토큰 교환용 client secret은 2027-03-30 이전에 갱신한다.

연결된 iPhone이 잠겨 설치된 빌드와 실제 Apple 로그인·삭제 경로를 검증하지 못했다. App Store Connect의 `1.0`은 제출 준비 중이며 App Review에 보내지 않았다. 합성 심사 계정, 실제 앱 스크린샷과 App Privacy 검증은 별도다.

- Apple Developer App ID `com.uichanlee.jaegun`에 Sign in with Apple을 켜고 서명된 앱의 `com.apple.developer.applesignin` 권한을 확인한다. 네이티브 전용이므로 Apple 웹 Services ID나 Google 콜백 경로는 변경하지 않는다.
- Supabase Edge 비밀에 이 App ID용 ES256 `APPLE_NATIVE_CLIENT_SECRET`와 32바이트 base64url `APPLE_REFRESH_TOKEN_ENCRYPTION_KEY`를 설정한다. Apple client secret은 만료 전에 갱신한다. 저장된 토큰을 먼저 재암호화하지 않고 암호화 키를 교체하지 않는다. 비밀값은 앱, 저장소, CLI 인자, 로그에 넣지 않는다.
- 기존·새 필수 문서를 모두 읽는 웹과 iOS 빌드를 먼저 준비한다. 대상 SQL은 `20261123000300`(토큰 보관), `20261123000400`(계정 분리), `20261123000500`(필수 동의 개정)이다. 보관·분리 적용 후 `capture-apple-authorization`, `request-account-deletion`, `process-account-deletions`를 배포한다. 호환 클라이언트 배포를 확인하고 동의를 전환한 뒤 Apple 제공자의 허용 대상에 App ID를 추가하고 nonce 검증을 유지한다. 동의 전환 시 기존 이용자도 새 문서를 직접 확인해야 한다.
- 실제 iPhone에서 Apple의 이메일 가리기, 필수 5건·14세 확인, 교회 승인, 기존 계정과 분리, 계정 삭제 예약·취소를 확인한다. 동일 이메일의 자동 연결은 거절되어야 하며 기존 계정의 로그인은 그대로 동작해야 한다. 별도 시험 계정으로 삭제 확정 뒤 Apple 토큰 폐기와 Auth 삭제를 확인한다. Google 관리 작업은 여전히 최근 Google 증명을 요구한다. 이 검증과 심사 계정 확인 전에는 App Review에 보내지 않는다.
