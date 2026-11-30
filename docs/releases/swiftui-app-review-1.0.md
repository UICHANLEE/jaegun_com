# 재건 공동체 1.0 · 개인 계정 App Review 준비

이 문서는 SwiftUI iPhone 앱의 입력 작업지다. 현재 개인 팀 `B9KPYFH6QC`, Bundle ID `com.uichanlee.jaegun`을 유지한다. 개인 Apple Developer 팀의 업로드 성공은 심사 적격성이나 승인이 아니다. 교회 소속으로 종교 관련 민감정보를 필수 처리하므로 Apple이 [5.1.1(ix)](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage)에 따라 운영 법인 명의를 요구할 수 있다. 운영 주체와 처리 목적을 사실대로 제출하고, 그 조항으로 반려되면 회피하지 말고 운영 법인 명의 제출 경로를 확인한다. [SwiftUI 출시 게이트](ios-swiftui-release-gate.md)가 우선이며 Capacitor 메타데이터는 재사용하지 않는다.

## 출시 옵션

| 항목 | 첫 출시 권고 | 적용 시 주의 |
| --- | --- | --- |
| 버전 출시 | **Manually release this version** | 승인 후 `Pending Developer Release`에서 중지된다. 운영 확인과 공개 승인 후에만 `Release This Version`을 누른다. 스토어 반영에는 최대 24시간이 걸릴 수 있다. |
| 배포 범위 | **Unlisted App** 후보 | 교회 구성원에게 링크로 배포하는 데 맞는다. 최초에는 `Public`으로 두고 Review Notes에 Unlisted 의사를 적어 App Review 제출 후 [별도 요청](https://developer.apple.com/contact/request/unlisted-app/)을 보낸다. Unlisted가 승인되기 전 공개하지 않는다. 링크 소지자는 설치할 수 있으므로 앱의 교회 승인은 그대로 유지한다. 검색 노출을 원하면 Unlisted 요청 대신 Public을 선택한다. |
| 판매 지역 | 대한민국 우선 | 실제 지원 가능한 지역만 선택한다. 국내 소재 개인 개발자는 [한국 준수 정보](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-korea-compliance-information)에서 연락처를 검증하고 상품 페이지 공개 내용을 확인한다. 사업자등록번호가 모든 무료 앱에 필수라고 가정하지 않는다. |
| 가격 / 기기 | 무료·IAP 없음 / iPhone 세로, iOS 18+ | 최종 바이너리·가격 설정과 대조한다. 1.0 첫 출시에 단계적 배포는 불가하다. 자동·예약 출시는 승인 뒤 운영자가 중지 상태를 확인할 수 없으므로 선택하지 않는다. |

[버전 출시 방식](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/select-an-app-store-version-release-option) · [배포 유형](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/set-distribution-methods) · [Unlisted 조건](https://developer.apple.com/support/unlisted-app-distribution) · [단계적 배포 조건](https://developer.apple.com/documentation/appstoreconnectapi/app-store-version-phased-releases)

특정 기관의 Apple Business Manager 조직 ID로만 공급해야 한다면 `Private / Custom Apps`가 별도 선택지다. 현재의 개인 iPhone 설치 + 앱 내 교회 승인 모델에는 권고하지 않는다. 승인 후 Public↔Private 변경에는 새 앱 레코드와 재제출이 필요하며, Public→Unlisted는 Apple 승인 시 가능한 예외다.

## App Store Connect 입력용 초안

- 이름: `재건 공동체` / 부제: `승인된 교회 구성원을 위한 소통 공간`
- 언어: 한국어 / 기본 카테고리: `Social Networking` / 보조: `Lifestyle`
- 키워드: `교회소식,교회일정,교회게시판,모임,개인채팅,노회,교회공지`
- Support URL: `https://jaegun-com.vercel.app/support`
- Privacy Policy URL: `https://jaegun-com.vercel.app/legal/privacy/2026-11-23` — 게시와 본문을 운영 도메인에서 확인할 때까지 입력 완료로 처리하지 않는다. HTTP 200만으로 확인하지 않는다.
- 계정 삭제 안내: `https://jaegun-com.vercel.app/account-deletion`
- 연령등급: UGC/소셜/채팅을 실제 기능대로 설문에 반영한다. App Store 결과 등급과 가입 시 만 14세 이상 자기확인은 별개다. 수출 규정·준수 정보·연락처·약관은 계정 소유자가 확인하고 답한다.
- App Privacy: 최종 Archive의 Privacy Report와 실제 운영 처리를 대조한다. 민감정보(교회 소속), 이름·이메일·사용자 식별자, 대화, 게시물·신고, 사진·영상, 지원 및 감사·운영 로그를 확인한다. `Other Financial Info`는 회의록·장부·영수증이 열리지 않는 이 iPhone v1의 수집 항목으로 넣지 않는다. 로그의 위치/진단 분류·보존과 Apple 인증 처리 내역, 분석·광고·추적 여부는 운영 설정과 함께 최종 승인한다.

### 설명

> 재건 공동체는 승인된 교회 구성원이 교회 소식과 일정을 확인하고 서로 소통하는 공간입니다. 홈에서 공지를 확인하고, 모임에 참석 여부를 남기고, 게시판에 글·댓글과 사진·영상을 공유할 수 있습니다. 채팅에서는 승인된 구성원과 1:1 대화를 나누거나 교회 채널에 참여할 수 있습니다.
>
> 공동체 정보와 대화는 로그인과 교회 가입 승인 뒤에 이용할 수 있습니다. 게시물과 대화의 신고·차단, 개인정보 공개 범위 설정 및 앱 내 계정 삭제를 제공합니다.

### App Review Notes

일반 회원용 계정은 이메일 인증·해당 교회 승인·현재 필수 동의를 완료한 전용 계정을 사용한다. 합성 교회 안에 공지, 다른 작성자의 게시글과 댓글, 모임, 공개 채널과 다른 회원을 준비한다. 관리 검증이 필요하면 합성 교회에만 제한한 사역자 계정을 별도로 준비한다. 실제 회원·교회 자료, 플랫폼 관리자 자격 증명, 개인 Google/Apple 계정, MFA 우회는 사용하지 않는다. 심사 기간 동안 만료·OTP·비정상 지역 제한 없이 작동하는지 최종 빌드에서 확인하고 자격 증명은 **App Store Connect의 심사 보안 필드**에만 넣는다. [Apple 심사 접근 안내](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review)

```text
Jaegun Community is a private church community. Access to member posts, schedules and chats requires authentication and church membership approval. Church affiliation is used to verify membership and enforce church-scoped access. The app interface is in Korean.

The credentials in App Review Information sign in through the email form. This approved member account is assigned to a synthetic review church and does not require a new application or real member data.

• Home: 홈. Events and RSVP: 모임 → an upcoming event.
• Posts and comments: 게시판 → a sample post. For a post by another user, 게시글 신고 reports the post and 작성자 차단 blocks the author.
• Direct messages and channels: 채팅. The review church contains sample content and another synthetic member.
• In-app account deletion: 내 정보 → 내 정보·설정 → 계정 삭제·예약 취소. An in-app reauthentication step confirms the request. The 14-day grace period and cancellation are shown in the app.
• New Apple accounts do not merge with existing Google or email accounts. New sign-ins require the five explicit disclosures, age confirmation and membership approval. Use the provided approved account to review community screens without waiting for approval.
```

Unlisted로 결정한 경우 제출 전 Review Notes 마지막에 `This app is intended for unlisted distribution via a direct link. Community access still requires approval.`을 추가한다.

### iPhone 스크린샷

[Apple 사양](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications)에 맞는 Dynamic Island 중형 iPhone용 실제 화면을 올린다. iPad는 지원 대상이 아니다. 최종 빌드와 합성 계정으로 **홈 → 모임 → 게시판 상세 → 채널/DM → 내 정보**를 캡처한다. 타인 정보·승인 대기 화면·개발 오버레이를 노출하지 않고, 대부분을 실제 앱 사용 화면으로 구성한다.

번들 오프라인 개역한글 본문의 재배포 근거 및 출처는 [성경 본문 공급 기록](../faith-bible-source-evidence.md)을 보관한다. 제출 SDK는 [Apple의 현재 기준](https://developer.apple.com/app-store/submitting/)을 따른다. iOS 26 SDK는 현재 기준을 충족하지만 2027년 4월부터는 iOS 27 SDK 이상이 필요하다. 최소 지원 버전 iOS 18과 제출용 SDK 버전은 별개다.

## 제출 직전 체크

1. ASC에 로그인해 빌드 10의 처리 상태와 최고 사용 빌드 번호를 확인한다. 소스 변경을 포함하려면 그보다 높은 번호를 명시해 서명 Archive → Organizer Validate → 업로드 → 내부 TestFlight를 수행한다. 현재 코드 검증 결과를 기존 빌드 10에 소급하지 않는다.
2. 구·신 동의 호환 웹과 공개 URL을 먼저 승인·반영한다. 운영에서 Apple 제공자, 필수 법적 문서, 토큰 보관 함수 및 탈퇴 작업이 모두 준비되기 전 Apple 로그인을 노출하지 않는다. 순서는 [Apple 전환 절차](ios-swiftui-release-gate.md#ios-apple-로그인-전환)를 따른다. 이미 로그인한 웹 사용자도 동의 전환 후 새 문서를 직접 확인해야 한다.
3. 최종 빌드 실기기에서 Apple 이메일 가리기·기존 동일 이메일 자동 연결 거절, 동의·승인·두 계정 채팅, 신고·차단과 탈퇴 예약·취소를 확인한다. 별도 합성 시험 계정으로 Apple 토큰 폐기와 Auth/Storage 삭제 완료 및 실패 알림을 확인한다. 검증된 빌드의 새 운영 RPC snapshot을 확보한다. RPC 존재 확인은 권한이나 E2E 검증을 대신하지 않는다.
4. 제출할 동일 빌드에서 심사 자격 증명을 다시 검증하고, 연락처·정책 URL·App Privacy·스크린샷·연령·수출 규정과 수동 출시 설정을 검토한다. 심사 제출, Unlisted 신청, 승인 후 공개는 각각 별도 실행이다.

## 준비 작업 검증 기록

- 운영의 새 읽기 전용 RPC snapshot에서 현재 출하 타깃의 리터럴 RPC 90개가 모두 존재했다. 운영 AASA에는 현재 팀과 App ID가 있다. 운영 Apple Auth는 비활성, `capture-apple-authorization`는 HTTP 404, 활성 필수 문서는 다섯 건 모두 `2026-10-14`였다. 운영에서 지원·삭제 안내 본문은 확인했지만 `/legal/privacy/2026-11-23`은 문서를 찾을 수 없다고 표시했다.
- 웹 TypeScript·프로덕션 번들, 안전·개인정보 회귀 19개, 동의 계약 5개, Swift 라우팅 검사 4개, RPC 검사기 6개, Edge 보안 검사 42개와 Apple 코드 교환·폐기 테스트 1개가 통과했다. 이들은 기기 또는 운영 계정 증거가 아니다.
- 새 Archive와 iOS 시뮬레이터 XCTest는 Xcode 빌드 단계에서 시간 초과로 중단됐다. 새 빌드로 설치·실행·스크린샷을 확인하지 못했다. App Store Connect는 로그인이 필요해 최신 상태와 옵션을 확인하거나 저장하지 않았다.
- 격리 PostgreSQL 호환 엔진에서 실제 Apple 계정 분리 마이그레이션을 적용해 6개 시나리오를 통과했다. 전체 Supabase 초기화·pgTAP과 변경 웹 화면의 로컬 브라우저 재확인은 시간 초과됐다. 실제 GoTrue·TestFlight 검증은 별도다.
- 운영 SQL·Edge·웹 도메인 및 App Store Connect 설정은 변경하지 않았다. 합성 운영 계정, TestFlight 배정, 심사 제출, Unlisted 요청, 공개도 수행하지 않았다.
