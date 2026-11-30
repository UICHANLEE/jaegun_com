# v1.0 핵심 범위 안정화: 1차 결과

## 완료와 미완료를 구분

2026-10-16 사용자가 승인한 핵심 기능 정리의 첫 단계다. 전체 v1.0 구현·출시·스토어 제출 완료가 아니다. 기존 개인/교회 자료를 정리·삭제하거나 조직 계층을 재작성하지 않았다. 몰래 DM 감시, 관리자 원본 무조건 열람, 자동 통독 공개는 도입하지 않았다.

## 실제 변경

1. SwiftUI 및 웹의 모바일 기본 메뉴를 홈·모임·게시판·채팅·더보기로 정리했다. 기존 교회·AI·프로필·법적 동의·탈퇴 경로를 보존하고 더보기에서 연결한다. 데스크톱 직접 바로가기는 유지한다. 기존 clean feed B/semantic 색상은 바꾸지 않았다.
2. 네이티브는 탭을 정확히 다섯 개로 줄이고 각 NavigationStack과 상태를 유지한다. 관리자 시작점은 더보기의 역할별 관리 진입이며, 목사/임원/플랫폼 관리자 내부 업무는 기존 별도 관리 화면을 유지한다. 새 메뉴 진입 자체는 AI·장부·관리 API를 미리 호출하지 않는다. 내부 링크가 서버 권한을 부여하지 않는다.
3. `check-native-rpcs.mjs`를 추가했다. 현재 네이티브 소스의 고정 `.rpc("name")` 호출을 수집해 fresh 운영 메타데이터와 비교한다. 동일 프로젝트·15분 이내 timestamp·현재 호출 목록의 coverage를 확인하고 누락/오래된 snapshot은 실패한다. `scripts/build-ios-native.mjs --release`는 해당 검사가 통과해야 xcodegen/출시 컴파일로 진행한다. Debug 개발 빌드는 유지한다.
4. 운영에서 빠진 `validate_chat_access`를 발견해 `20261015060000_chat_parity`를 개별 검증한 뒤 적용했다. actor/현재 동의/채널 참여/DM 참여를 검사하며, 채널 관리의 충돌 및 초대 철회·탈퇴 재시도 처리를 보완한다. 운영 반영은 원래 버전 migration 이력과 한 트랜잭션으로 기록했고 PostgREST schema reload를 알렸다. 회원 역할을 올리거나 실제 메시지를 삭제하지 않았다.

## 운영 대조: 아직 출시를 막는 항목

최초 93개의 고정 RPC 중 52개 존재/41개 누락. 채팅 반영 후 53개 존재/40개 누락이다. 이는 기능 수가 아니라 호출 함수 이름 수다. 명세와 grants, Edge 배포, 동적 RPC 이름, 외부 서비스 설정은 별도 검사해야 한다. 메타데이터 파일도 권한 근거나 인증된 런타임 capability가 아니다.

| 영역 | 누락 함수 수 | 다음 검증/반영 단위 |
| --- | ---: | --- |
| 통독 공동체/묵상 공유 | 4 | 개인 동의, 별도 집계 참여, 최소 표본, 공유 사본 경계 |
| 조직/연합부서/직책 이력 | 6 | 정확한 조직·연도·위임 범위, 과거 이력, 현재 Google 증명 |
| 행사 현장 배정/엑셀/QR | 7 | 참석 확정자 범위, 차량 정원, 만료/중복 체크인 |
| 조직 기록/장부/회비 | 8 | 읽기/쓰기 범위, revision, 회계 합계·영수증·엑셀 |
| 화상회의/라이브 | 4 | 호스팅/외부 URL, 교회 방송 권한, 미디어 권리, 실패 복구 |
| 운영 관제/감사/신고·이의신청 | 11 | 사건별 열람 사유, 민감 행위 재인증, 증거/감사 보존 |

전체 누락 이름과 인자는 `docs/release-evidence/native-rpcs-after-chat-2026-10-16.json`에 보존했다. 당시 상태의 증거일 뿐, 15분이 지난 이 파일로 이후 출시를 승인할 수 없다. 다음 검증 때는 다시 조회해야 한다.

## 검증 근거

- 채팅 운영 반영 전 rollback preflight 28개, 반영 후 DM 참여자/제3자/혼합 scope 검사를 추가한 pgTAP 32개: `finish = 1..32`, 실패 보고 없음. 실제 회원 대신 fixture만 만들고 롤백했다.
- 웹 typecheck 통과. 최종 웹 전체 61파일/488개 테스트 통과(`--maxWorkers=2`). 초기 실행은 이전 6개 메뉴를 기대하던 검사 2개 실패 → 승인된 5개 메뉴와 AI 왕복 이동 검사로 갱신. 다음 동시 실행에서는 기존 임원 화면 검사 1개가 5초 timeout → 시간 제한을 늘리거나 검사를 삭제하지 않고 worker 2개로 전체 재실행해 통과했다.
- RPC 검사 단위 테스트 3개, 실제 Swift worker/진입 라우터 및 탭 경계 검사 6개, 색상 대비/token parity 4개 통과. 보호 runtime 28파일 통과.
- 비밀정보 스캔, 법적 문서 12개 hash, SQL lint, Edge 보안 51개 통과. `git diff --check` 통과.
- SwiftUI generic iOS Release target 컴파일 exit 0. 기존 Pods deployment-target/일부 deprecated API 경고가 남아 있다. 전체 XCTest 런타임 또는 실제 화면/VoiceOver 검증 성공을 뜻하지 않는다.
- 새 Release preflight를 fresh snapshot과 실행해 실제로 `missingCount=40`, exit 1로 중단됨을 확인했다. 이 차단은 의도된 검사 결과이며 컴파일 오류가 아니다.
- Supabase 보안 advisor를 채팅 반영 후 확인했다. RPC-only private departures 테이블은 RLS와 직접 grant 차단을 유지한다. 새 public SECURITY DEFINER 함수는 actor-bound API로 의도된 것이며 anon 실행 차단과 참여 범위를 검증했다. 기존 유출 비밀번호 보호 등의 별도 경고를 이번에 해결했다고 보고하지 않는다. [SECURITY DEFINER 검사](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable).

## 미배포/미검증

새 메뉴는 소스·테스트·컴파일까지만 반영했다. 이번 턴에서 새 메뉴의 iPhone 설치, 웹 운영 배포, Git push, 실기기 E2E, 300명 부하 시험, TestFlight/App Store 제출은 하지 않았다. 운영에는 검증한 채팅 DB 변경만 반영했다. 직전 공지 복구 웹 배포는 그대로 유지했다. 남은 40개를 채우려고 검증 전 전체 migrations를 일괄 적용하지 않았다.

다음 단계는 위 단위별 rollback 검증 → 필요한 권한/동의/호환성 검토 → 개별 DB 및 외부 서비스 반영 → 실제 폰 검증이다. 로그인·동의·탈퇴·신고 및 상세 화면을 억지로 제거해 여덟 화면 숫자를 맞추지 않는다.
