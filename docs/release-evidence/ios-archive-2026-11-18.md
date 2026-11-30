# SwiftUI v1.0(7) Archive · 2026-11-18

개인 Apple Developer 팀을 유지해 준비를 계속하라는 사용자 지시에 따라 로컬 서명 Archive를 생성했다. 이 문서는 App Store 심사 승인 또는 공개 출시 증거가 아니다.

## 실제 확인

- `xcodebuild archive`: **ARCHIVE SUCCEEDED**. 새 경로 `apps/ios-native/.build/JaegunNative-20261118-1.0-7.xcarchive`. 기존 Archive는 덮어쓰지 않았다.
- Archive Info.plist: `com.uichanlee.jaegun`, `1.0 (7)`, `arm64`, 팀 `B9KPYFH6QC`. Apple Development로 서명된 Archive이며 App Store 배포 단계의 재서명은 별도다. `codesign --verify --deep --strict` 통과.
- 현재 작업본에 이미 있던 라이브·화상회의 소스 제외 및 Jitsi 의존성 제거를 보존했다. 실제 Archive의 SwiftFileList에 두 소스가 없고, Frameworks에는 SDWebImage·SDWebImageWebPCoder·libwebp만 있다. audio/voip 백그라운드 모드도 없다.
- 새 운영 DB snapshot으로 현재 출하 타깃의 리터럴 RPC **90개, 누락 0개**. 검사 범위는 XcodeGen에서 실제 소스로 포함하는 파일이며, 미출시 두 파일만 명시적으로 제외했다. DB 스키마·권한·사용자 데이터는 변경하지 않았다.
- RPC 검사 회귀 **6개 통과**. 이 작업에서 보류 4개 RPC 제외와 필수 게시판·채팅·일정·승인·안전·철회 함수 유지 회귀를 추가했다. 이름의 존재는 시그니처·RLS·실계정 E2E 검증이 아니다.

## 남은 출시 조건

- App Store Connect validation/upload 및 TestFlight 처리 결과는 별도 확인해야 한다.
- Apple 로그인 또는 [App Review 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services)에 부합하는 동등 로그인 경로, 실제 기기 OAuth·탈퇴·UGC 운영 및 심사용 합성 계정 검증은 아직 완료로 기록하지 않는다.
- 개인 계정 사용 승인은 Apple의 민감정보 앱 운영 법인 제출 요건을 면제하지 않는다. 계정 유형을 법인으로 가장하거나 팀/번들 ID를 임의 변경하지 않는다.

## App Store Connect 전송 결과

- Xcode Organizer의 **Validate App** 완료: 오류 없이 SDK 향후 기준 경고 1개. iOS 26.5 SDK로 빌드됐으며 2027년 4월부터 iOS 27 SDK가 필요하다는 안내다.
- **Distribute App → App Store Connect** 전송 완료. 최종 화면은 **Uploaded with warnings**, Submission Status의 **Build Number 8**이다. Xcode 자동 빌드 번호 관리로 로컬 Archive의 7에서 전송본은 **1.0(8)**로 변경됐다.
- 화면에서 대상 `com.uichanlee.jaegun`과 팀 `uichan lee`를 확인했다. 업로드 완료는 TestFlight 처리 완료·테스터 배포·심사 제출·App Store 공개가 아니다. 이 후속 상태들은 아직 검증하지 않았다.
- 최종 Apple 경고 외 오류를 숨기거나 심사 답변·개인정보·수출 규정·법적 계약에 임의로 동의하지 않았다. Review 제출은 수행하지 않았다.
