# 공지 조회 장애 복구 — 2026-10-16

## 확인된 원인과 범위

iPhone 홈 공지와 게시판/상세는 `list_community_posts`를 사용하지만 운영 DB의 `to_regprocedure('public.list_community_posts(uuid,uuid,integer,integer)')`는 NULL이었다. 댓글 조회 함수도 없었고 게시판 확장 스키마가 적용되지 않았다. 이는 단순 성능 문제가 아니라 네이티브 앱과 DB의 배포 불일치다. 이 불일치만으로 사용자가 겪은 모든 지연 시간의 원인이 입증된 것은 아니다.

기존 웹 운영 배포는 `62d1fbb7836f9e74f0573a756fb9318c3be41c2e`, `dpl_DYKByymzGNTA6SUw69QXHrHLbah7`이었다. 이 버전은 posts/comments를 직접 읽으므로 DB만 변경하면 기존 웹이 깨질 수 있었다. 사용자는 게시판 DB·웹의 동시 반영을 명시적으로 승인했다.

## 반영

- `20261015050000_board_community`를 운영 프로젝트 `opwzujhfsxqaivtbjewg`에 적용했다. 기존 게시글/댓글을 삭제하지 않았다. 익명 projection, 현재 동의와 교회 범위, 소유권/신고 경계를 유지한다.
- MCP migration 요청이 두 차례 `Invalid or expired requestState`로 실패했다. 각 실패 후 함수/이력 부재를 확인했다. 구 CLI는 상대 template 경로 및 IPv6 직접 연결로 실패했다. 최종적으로 공식 CLI 2.121.0의 linked/project-ref 경로에서 단일 트랜잭션으로 migration과 정확한 기존 버전 이력을 함께 기록했다. lock timeout 2초, statement timeout 25초를 설정했고 성공 응답을 받은 후 이력을 별도 재조회했다. 버전 이력은 1개다.
- 웹은 작업 폴더 전체를 배포하지 않았다. 위 운영 커밋을 임시 디렉터리에 추출한 후 게시글·댓글 읽기만 redacting RPC로 바꾸고 실시간 구독을 `community_board_changes`로 변경했다. 기존 로그인·일정·회의록·장부 등의 운영 코드는 그대로다. 재현 패치는 `scripts/releases/board-read-compat-2026-10-16.patch`에 보존했다.
- 웹 배포 `dpl_FAprjsgcULi6TeRZx1itsNohNjc8` / `jaegun-5uvrf3k4w-uichanlees-projects.vercel.app`를 먼저 production/skip-domain으로 빌드한 후, DB 적용 성공 뒤 promote했다. 운영 `https://jaegun-com.vercel.app/`이 동일한 `index-ynQ0lApe.js` 자산을 응답하는 것을 확인했다. 이는 Git main 푸시가 아닌 운영 커밋 기반의 CLI hotfix 배포다.
- migration SHA-256: `a93b3f3564a15821973915badb78fb94128fe1e40afda6fc5c68af400f2e2cf1`. 배포 AppDataProvider 소스 SHA-256: `fc5c00243048d35125bbcdfe0eeb521bd24be2a78a115bde629fe6658d189b70`.

## 검증

- 적용 전 rollback preflight와 적용 후 운영 DB에서 `supabase/tests/board_community.sql` 실행: pgTAP `finish = 1..74`, 실패 보고 없음. 교회 범위, 동의 철회, 익명 신원 비노출, 신고 읽기, 문서 확인 revision/idempotency, 게시글 편집·삭제 및 첨부 정리를 포함한다. 실제 회원 대신 fixture만 사용했고 롤백했다.
- 후속 조회: 게시글/댓글 RPC 존재, anon 실행 불가, authenticated 실행 가능, migration 이력 1개, 해당 테스트 계정 0개.
- hotfix 웹 typecheck, 원격 production build, production bundle의 demo 비노출 검사 통과.
- hotfix 웹 51파일/424테스트 통과. 첫 실행의 미디어 2개 timeout은 구 테스트 fixture가 직접 posts 테이블만 제공하고 새 RPC에는 빈 배열을 반환해서 발생했다. 모의 RPC를 동일 fixture로 연결한 뒤 기존 검사를 그대로 재실행했다.
- 보호 runtime 28파일 통과. 재현 패치의 reverse/apply check 통과. 원래 작업 폴더 `git diff --check` 통과. 임시 추출 디렉터리는 Git 체크아웃이 아니므로 그 디렉터리에서의 `git diff --check` 실패를 소스 검사 성공으로 기록하지 않는다.

## 보안 검토와 남은 검증

Supabase advisor를 적용 전후 확인했다. 새 private reaction/block 테이블 2개는 RLS 및 클라이언트 grant 차단 상태로 내부 함수만 사용하므로 정책 없음 INFO가 예상된다. 새 authenticated SECURITY DEFINER RPC 9개는 의도된 actor-bound API이며 현재 동의·범위와 anon 실행 차단을 테스트했다. 이를 blanket SECURITY INVOKER로 바꾸거나 public 실행을 열지 않았다. 기존 anon SECURITY DEFINER 경고 1개 및 유출 비밀번호 보호 설정 경고 1개는 이번 변경 전부터 있었으며 이번 작업에서 해결한 것으로 보고하지 않는다. 참고: [SECURITY DEFINER 검사](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable), [RLS 정책 없음 검사](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy).

HTTP 문서 응답과 DB/RPC 동작 검증은 실제 iPhone 사용자의 인증된 네트워크 왕복·화면 렌더링 시간 측정을 대체하지 않는다. 이번에는 설치된 iPhone 앱 소스를 바꾸지 않았으며 같은 endpoint가 복구됐으므로 재설치는 필요하지 않다. 홈에서 아래로 당겨 새로고침한 후 실제 표시 여부와 체감 시간을 확인해야 한다. 브라우저 로그인 상태의 게시판 UI E2E도 미확인이다. 전체 앱 성능 문제가 모두 해결됐다고 판정하지 않는다.
