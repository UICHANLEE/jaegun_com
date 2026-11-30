# 게시판 사진 업로드 호환 수정 — 2026-10-19

## 재현과 원인

운영 Chrome에서 앱 로고 PNG 1장을 선택하면 미리보기는 보이지만, 등록 시 `new row violates row-level security policy` 오류가 발생했다. 사용자에게 테스트 글의 잠시 공개와 삭제 승인을 받은 뒤 재현했다.

Supabase Storage의 사전 업로드 권한 검사는 메타데이터에 `mimetype`과 `contentLength`를 전달한다. 기존 `private.authorize_direct_media_upload`는 최종 객체의 `size`만 인정하여 정상 사전 검사도 거부했다. 근거: [공식 uploader 소스](https://github.com/supabase/storage/blob/master/src/storage/uploader.ts).

## 적용 범위

`20261019062448_storage_upload_preflight_metadata.sql`은 같은 함수의 앞부분에서 `size`가 없을 때만 1~18자리 숫자 `contentLength`를 `size`로 정규화한다. 실제 `size`가 있으면 우선한다. 기존 RLS, actor, MIME/확장자, 조직/대상, 정리 대기, 단일 사용 예약, 비율·용량 검사를 그대로 호출한다. 새 클라이언트 권한·버킷 공개·문서 허용·스캐너 활성화는 없다.

운영 DB 적용과 migration history 기록을 확인했다. 웹/iOS 바이너리 변경은 없으므로 이 서버 수정에 재배포나 재설치는 필요하지 않다.

## 검증

- 수정 전후 롤백 회귀 검사: 15개. 사전 검사/최종 저장, 첨부 게시, 실제 크기 우선, 누락/음수/잘못된 숫자/오버플로/용량 초과, PDF 위장, 다른 actor/교회, 예약 확정/경로 재사용 거부, 동의 만료 차단.
- 기존 게시판 DB 검사 finish: `1..74`. HTTP Storage 업로드를 대신하는 증거는 아니므로 실제 브라우저로 별도 확인했다.
- 웹 업로드·계정 전환 테스트: 2개 파일, 38개 통과.
- 운영 웹: 같은 UUID 글 재시도로 사진 업로드·게시 성공. 사진 `complete=true`, 자연 크기 192×192 확인. 증거 `/private/tmp/jaegun-board-upload-success.jpg`.
- 테스트 글 `eb4ac35c-a458-4940-a9bc-ff06239a74e3`은 사용자 승인에 따라 앱의 삭제 버튼으로 삭제했다. DB status `deleted`, `post_media` 0개 확인. 이력 보존 삭제이므로 원문 복구를 임의로 수행하지 않는다. 사용자의 기존 글은 변경하지 않았다.
- runtime 28개 무결성 검사와 diff 공백 검사 통과.

## 남은 확인

iPhone 코드 회귀 테스트는 앱/테스트 번들 빌드 후 시뮬레이터 실행이 진행되지 않아 중단했다. 병렬 실행 비활성화 후 재시도도 실행 대기에서 진행되지 않아 중단했으며 XCTest 통과로 계산하지 않는다. 로그는 `/private/tmp/jaegun-board-native-tests.log`, `/private/tmp/jaegun-board-native-tests-serial.log`에 보존했다. 실제 iPhone의 사진 선택·등록은 사용자에게 재시도를 요청했으며 확인 대기다. 새 ‘채팅 참여’의 첨부는 여전히 미구현이며 이번 게시판 서버 수정으로 구현됐다고 주장하지 않는다. PDF/문서/압축 파일은 기존 정책대로 비활성 상태다. 이번 작업의 Git push는 수행하지 않았다.

보안 advisors는 기존과 같은 private RLS 정책 없음 INFO 61개, anon SECURITY DEFINER WARN 1개, authenticated SECURITY DEFINER WARN 142개, 유출 비밀번호 보호 WARN 1개다. 이번 수정이 전체 보안 출시 승인을 뜻하지 않는다. [정책 없음](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy), [인증 RPC](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable), [비밀번호 보호](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection).
