# 미디어 격리·검사·정리 운영 런북

## 현재 운영 상태 (2026-10-19)

현재 업로드는 hardened direct-upload 모드다. 아래 격리·검사·파생 파일 흐름은 향후 설계이며 스캐너·트랜스코더를 배포하거나 켜지 않았다. 사용자 승인으로 `cleanup-media`만 배포하고 5분 주기 exact-path 정리를 활성화했다. 과거 cleanup 함수의 README에 있는 JWT 비활성화·환경변수 bearer 안내는 현재 운영 방식이 아니다.

정리 함수는 gateway JWT 검증을 유지하고, 별도 서버 전용 헤더를 서비스 전용 digest 검증 RPC로 다시 확인한다. 전용 키는 Vault 안에서 생성·보관하며 로컬 파일, CLI 인자, 클라이언트 또는 Git으로 내보내지 않는다. 브라우저 Origin은 거절한다. 일반 회원·anon은 검증 RPC, dispatch 함수, Vault와 private 작업 이력에 접근할 수 없다.

호출당 25개를 최대 8개 동시 처리하며, 아직 참조 중인 파일은 claim에서 제외한다. 삭제 큐에 들어간 경로는 신규 첨부·재업로드가 불가능한 단일 사용 경로다. 실패는 오류 상태와 다음 시도 시각을 보존하고, 함수 응답도 실패로 반환한다. 작업 이력에는 요청 ID와 시간만 남기며 인증 헤더나 파일 경로를 노출하지 않는다.

채팅 삭제 첨부는 즉시 새 사용자 열람/서명을 막고, 30일이 지난 후 참조를 해제해 이 정리 큐에 넣는다. 이미 발급된 signed URL의 최대 60초 SLA와 공급자 백업 보존은 별개다.

## 공개 전 필수 흐름

1. 클라이언트가 목적·대상·예상 MIME·크기로 upload intent를 만든다.
2. 원본은 읽기 정책이 없는 `community-media-quarantine`에만 업로드한다.
3. 외부 검사 서비스가 service claim lease를 획득하고 원본을 magic-byte 판별, 완전 디코딩, 악성코드 검사한다.
4. 이미지는 재인코딩해 EXIF·프로필·부가 청크를 제거하고 픽셀 상한을 확인한다. 영상은 허용 코덱/길이/해상도로 트랜스코딩하고 썸네일을 생성한다.
5. 정제된 파생 파일을 DB가 지정한 approved bucket/path에 먼저 쓴 다음 `service_record_media_scan`에 해시·실제 MIME·바이트·치수/길이·도구 버전을 기록한다.
6. 승인 상태가 된 intent만 게시글/채팅 RPC가 한 번 claim해 연결한다. 격리 원본은 어떤 클라이언트에도 서명 URL을 발급하지 않는다.
7. 만료·반려·사용자 포기 파일은 `cleanup-media`가 private queue에서 exact path를 claim해 제거한다.

Edge Function 자체를 악성코드 검사기나 영상 트랜스코더로 간주하지 않는다. 실제 출시에는 격리 파일을 처리할 샌드박스 서비스(ClamAV 또는 상용 malware scanning, 이미지 decoder/re-encoder, ffmpeg 계열 isolated worker)가 필요하다. 서비스가 없거나 응답이 불완전하면 intent는 승인하지 않고 만료시킨다.

## Secret과 scheduler

- 외부 검사 자격증명과 service role은 서버에만 둔다. 현재 자동 정리의 전용 키는 Vault 내부 생성 방식이며 환경변수 worker secret으로 설정하지 않는다.
- `cleanup-media`의 현재 인증·한도는 위 현재 운영 상태를 따른다. 스캐너 설정 변경은 별도 승인 대상이다.
- worker는 bucket/path/token/Authorization을 로그에 남기지 않는다.
- lease timeout보다 짧은 주기로 실행하고 `processing`이 lease를 초과하면 DB claim RPC가 재처리한다.
- 8회 실패, dead-letter 증가, 격리 대기 10분 초과, 스토리지 quota 80%를 경보한다.

## 장애·복구

- scanner 장애 중에는 업로드 UI에 “검사 지연”을 표시하고 기존 승인 미디어는 계속 제공한다. 미검사 파일을 임시 승인하지 않는다.
- approved copy 후 DB 기록 전 장애는 동일 intent/hash로 멱등 재개하고, orphan derivative는 정리 queue가 제거한다.
- 삭제 worker 장애는 데이터 노출보다 비용/보존 위험이므로 즉시 우회 삭제하지 말고 queue와 exact path를 보존한 채 복구한다.
- 분기별로 악성 샘플(EICAR는 격리 환경에서만), 이미지 폭탄, 잘못된 MIME, 손상 영상, 중복 callback, scanner timeout, cleanup 재시도를 staging에서 검증한다.
