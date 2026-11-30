# 채팅 사진·영상 첨부 — 2026-10-19

## 구현

웹의 새 ‘채팅 참여’ 화면과 순수 SwiftUI 앱에 최대 4개 사진·영상 첨부를 추가했다. 사진 15MB, 영상 500MB의 기존 형식·헤더·크기 정책을 재사용한다. 사진만 전송하거나 텍스트와 함께 보낼 수 있다. PDF/문서/압축 파일, 스캐너와 영상 변환은 활성화하지 않았다. 기존 일반 DM을 새 게임 대화로 재해석하지 않았다.

웹·iPhone은 업로드와 전송 요청을 동결하고 동일 UUID/경로로 재시도한다. 이미 올라간 객체는 실제 크기·형식을 확인하여 다시 업로드하거나 덮어쓰지 않는다. 중복 클릭, 계정/동의/교회 전환, 화면 이탈의 오래된 결과가 다른 계정 메시지로 전송되지 않도록 방어한다.

`20261019064748_game_chat_media`를 운영 적용하고 이력 기록을 확인했다. 첨부는 기존 private `community-media`의 exact room 경로이며, live Auth 세션·현재 동의·PPT 참여 확인·소유권·교회/방 범위·차단 관계와 기존 업로드 한도를 유지한다. 원자적 메시지/첨부 저장과 삭제 시 즉시 participant projection 차단을 적용했다. 진행자는 기존 사유·fresh Google·감사 기록을 거친 동일 Auth session의 짧은 room review lease로만 서명할 수 있다. 발급 URL의 최대 60초 bearer SLA는 그대로다.

## 자동 파일 정리 (사용자 별도 승인)

`20261019070254_media_cleanup_dispatch`와 `cleanup-media` v2를 운영에 적용했다. 처음의 JWT 비활성화 배포와 CLI 인자에 비밀 값을 전달하는 시도는 승인 검토에서 차단되어 실행하지 않았다. 최종 방식은 JWT gateway 검증을 **유지**하고 Vault 내부에서 생성한 전용 키를 서비스 전용 SHA-256 digest RPC로 추가 검증한다. 실제 전용 키는 로컬 파일/CLI 인자/소스/도구 출력으로 내보내지 않았다. 서버에 공개 anon JWT를 보관하는 것은 gateway 확인 용도이며 이것만으로 정리 권한이 생기지 않는다.

`jaegun-media-cleanup` job 9는 5분마다 최대 25개를 처리한다. 이미 참조된 파일은 claim에서 제외하고 실패·재시도를 보존한다. 채팅 삭제 첨부는 30일 후 참조를 해제하고 exact-path 큐를 통해 Storage API로 원본을 정리한다. 공급자 백업까지 즉시 없어진다는 보장은 하지 않는다.

수동 시험 실행 request 1은 HTTP 200, claimed=1/deleted=1/failed=0/completionErrors=0이었다. 대상은 이전에 사용자 승인을 받고 만든 뒤 삭제한 게시판 테스트 글의 로고 첨부 1개뿐이다. 해당 cleanup item은 deleted, Storage 객체 없음으로 재확인했다. 로고 원본은 프로젝트에 남아 있고 다른 글·첨부를 삭제하지 않았다. 전용 키 없음/오류는 HTTP 401, browser Origin은 403이었다. 사용자가 호출할 수 있는 정리 API를 만들지 않았다. 2026-10-19 16:15 KST의 실제 cron 실행도 succeeded, request 5의 HTTP 200/claimed=0/failed=0으로 확인했다.

## 검증 근거

- 웹 전체: 69개 파일, **526개 테스트 통과** (`/private/tmp/jaegun-game-media-all-web-tests.log`).
- 실제 운영 DB 롤백 검사: **59개 통과**. 이미지 전용 전송·영상 첨부·4개 제한·소유권·방/참여자 경계·중복 UUID·삭제 사진·진행자 lease 만료·30일 후 정리·기존 DM 불변·참조 중인 첨부의 cleanup claim 거부 포함 (`/private/tmp/jaegun-game-media-live-tests-final.log`). 실제 사용자 동의를 대리한 것이 아니라 합성 계정을 롤백 검증했다. 영상 테스트 추가 중 겹친 합성 UUID로 예상한 거부 코드가 달라졌던 검사는 UUID를 분리한 뒤 재검증했으며 구현의 거부 조건은 완화하지 않았다.
- 정리 인증/스케줄 DB 검사 **12개 통과** (`/private/tmp/jaegun-media-cleanup-live-tests.log`).
- Edge 보안 테스트 **42개 통과**, fixed-search-path 검사 별도 2개 통과. PostgreSQL의 `SET search_path TO 'pg_catalog'`도 원래 고정 경로와 동일하게 인식하도록 linter를 수정했으며 추가 schema는 허용하지 않는다.
- 웹 최종 production build, signed native Debug build 통과.
- iPhone 16 업데이트 **설치 및 실행 성공** (`/private/tmp/jaegun-game-media-install.json`, `/private/tmp/jaegun-game-media-launch.json`). 실제 두 사람 사이 사진/영상 전송 UI 확인은 아직 완료하지 않았다. 기존 시뮬레이터 실행 문제가 있으므로 XCTest 통과를 주장하지 않는다.
- migration lint 49개, runtime 28개 무결성, light/dark 디자인 검사 5개, secret scan, diff 공백 검사 통과.

## 경계와 남은 확인

실제 게임/방은 마지막 조회에서 0개였다. PPT 설명·참여 확인을 대신 체크하거나 기존 회원을 임의로 매칭하지 않았다. 두 실제 계정으로 참여 후 양쪽 기기에서 전송/열람하는 검증은 사용자 확인 대기다.

운영 DB/정리 함수와 iPhone Debug 업데이트는 반영했다. **이 작업에서 Git push·운영 웹 프런트엔드 배포는 하지 않았다.** 웹 소스와 빌드는 준비됐지만 새 버튼이 운영 웹에 배포됐다고 주장하지 않는다. 기존 App Store 출시 차단 항목이 이 작업으로 모두 해결된 것은 아니다.

최종 advisors에서는 private 신규 테이블 3개에 따른 정책 없음 INFO만 61→64로 늘었고 기존 anon/authenticated SECURITY DEFINER 및 비밀번호 보호 경고는 동일했다. 이는 클라이언트 grant가 없는 의도적 내부 테이블이다. [RLS 정책 없음 안내](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy).
