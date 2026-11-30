# SwiftUI App Store 사전 점검 · 2026-11-16

**판정: 업로드 보류.** Xcode에서 SwiftUI 워크스페이스를 열고 일반 iOS 무서명 Release 컴파일을 검증했다. 서명된 Archive, App Store Connect 업로드, TestFlight, App Review 제출은 하지 않았다.

- Xcode 26.6, iOS SDK 26.5, 최소 iOS 18.0, 번들 ID `com.uichanlee.jaegun`. 프로젝트 팀과 일치하는 Apple Distribution 인증서는 로컬에서 확인했으나 실제 운영 법인 팀과 App Store Connect 앱 레코드의 일치 여부는 확인하지 않았다.
- Xcode 프로젝트는 빌드 2였지만 최초 컴파일 산출물은 Info.plist의 고정값 때문에 빌드 1이었다. Info.plist와 XcodeGen 사양에서 프로젝트의 마케팅 버전·빌드 번호 변수를 사용하도록 변경했다. 다음 업로드 전 App Store Connect의 기존 빌드 번호와 대조한다.
- 운영 DB의 신선한 읽기 전용 메타데이터로 리터럴 RPC **94개 중 4개 누락**을 확인했다: `church_live_command`, `church_live_snapshot`, `meeting_command`, `meeting_snapshot`. 모두 미출시 기능이다. 점검기를 변경하거나 운영 마이그레이션을 실행하지 않았다. 보류 기능과 SDK를 출시 타깃에서 분리하고, 실제 출하 소스가 전부 검사되는지 검증한 뒤 사전 점검을 다시 실행한다.
- 네이티브 로그인에 Google이 있지만 Apple 로그인 구현/권한은 확인되지 않았다. Google을 유지할 경우 [App Review 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services)에 맞는 동등 로그인과 실기기 검증이 필요하다. [5.1.1(ix)](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage) 관점에서 서비스 운영 법인 명의 팀도 확인한다.
- 개인정보 매니페스트 파일이 앱 번들에 포함됐다. 이는 설명의 사실성이나 스토어 개인정보 공개 검증이 아니다. 현재 번들이 보류한 화상회의 의존성까지 링크하므로 v1 권한·백그라운드 모드·SDK 구성, 실제 계정 핵심 흐름, 계정 삭제·UGC 운영 및 합성 데이터 심사 계정은 별도 점검이 필요하다.
