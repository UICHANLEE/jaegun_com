# 성경 통독·개인 QT RPC

현재 필수 동의와 정확한 교회의 활성 회원권을 모두 서버에서 확인한다. 플랫폼 관리자도 회원권 없이 통과하지 않는다. 개인 기록은 계정 귀속이며 교회를 옮겨도 다른 교회에 노출되지 않는다. `private` 테이블은 RLS 활성화 및 클라이언트 직접 권한 제거, 공개 RPC만 사용한다. 계정 삭제 시 FK cascade로 삭제된다.

기존 필수 5종 동의를 변경하지 않는다. 별도 선택 문서 `faith_private_records` 버전 `2026-10-14`, SHA-256 `4572f759bdcf51050b55f208af2513c63761db5127bc7c754175b4c8a31b8aa4`의 명시적 동의가 개인 기록의 추가 서버 접근 조건이다. 동의 상태 확인은 기록을 생성하지 않으며, Google 인증·회원 승인으로 대신하지 않는다.

- `get_faith_consent_status(p_organization_id uuid)` → `{accepted,document:{document_key,version,content_sha256,title,url}}`. 현재 필수 동의 및 활성 교회 회원만 본인 상태 확인.
- `accept_faith_consent(p_organization_id uuid,p_version text,p_content_sha256 text)` → 위 상태. 정확한 문서만 허용하고 동일 동의 재시도는 최초 시각을 보존한다.
- `withdraw_faith_consent(p_organization_id uuid,p_confirm_delete boolean)` → `{accepted:false,deleted:true}`. 살아 있는 본인 Auth 세션과 명시적 삭제 확인 필수. 조직 인수는 권한에 사용하지 않으며 필수 동의 갱신 전·교회 탈퇴 후에도 자기 기록 철회 가능. 모든 연도의 개인 진도·QT·요청 해시를 제거하고 기능 접근을 중단한다. 기존 게시판 사본은 별도 삭제한다.

- `get_faith_snapshot(p_organization_id uuid)` → JSON `{server_today,service_year,completed_chapters:int[],completed_count,total_chapters:1189,streak_days,last_read_date,latest_private_qt:[{id,reference,body,created_at}]}`. 날짜는 Seoul 서버 날짜이며 최신 QT 최대 25개.
- `set_my_reading_chapter(p_organization_id uuid,p_service_year int,p_chapter_id int,p_completed bool)` → 위 snapshot. 현재 서버 연도만, 개신교 66권 순서의 장 번호 1–1189. 명시한 상태 저장, 중복 완료는 날짜를 갱신하지 않는다. 완료 취소는 해당 기록을 제거하므로 그날 마지막 장을 취소하면 연속 일수에서도 제외된다. 오늘 또는 어제부터 이어지는 실제 완료 날짜만 연속 일수로 계산하며 연도 경계를 넘기지 않는다. 클라이언트 날짜/사용자 ID 입력 없음.
- `create_my_qt(p_organization_id uuid,p_client_request_id uuid,p_reference text,p_body text)` → UUID. 본문 1–500자, 구절 표기 1–80자, 양끝 공백 제거. plain text로 렌더링하며 HTML 실행 금지. 계정과 요청 UUID의 동일 payload 재시도는 같은 UUID 반환, 변경 payload는 거부. 삭제 후 같은 UUID 재전송도 복구하지 않는다; 새 QT에는 새 요청 UUID 필요. 서버 서울 날짜 기준 신규 작성은 하루 20개, 보관 중인 QT는 계정당 1,000개까지이며 초과 시 거부하고 자동 삭제하지 않는다. 삭제해도 당일 작성 횟수는 복구되지 않는다. 계정 단위 트랜잭션 잠금으로 동시 요청이 제한을 우회하지 못하며 기존 동일 요청 재확인은 한도를 소모하지 않는다.
- `list_my_qt(p_organization_id uuid,p_limit int=25,p_offset int=0)` → JSON array, 오직 자신의 기록. limit 1–100, offset 0–10000.
- `delete_my_qt(p_organization_id uuid,p_qt_id uuid)` → changed boolean. 다른 사용자의 UUID와 없는 UUID 모두 false로 반환하여 존재 여부를 공개하지 않는다.

중복 처리용 영수증에는 canonical JSON의 SHA-256 해시, 요청/기록 UUID, 작성 시각만 저장한다. 본문이나 구절 원문은 저장하지 않는다. QT 삭제 후에도 중복 생성 방지를 위해 해시 영수증은 계정 삭제까지 보존하며 계정 삭제 시 자동 제거한다. 본문은 실제 개인 QT 작성 호출에서만 저장하고 숨은 자동 기록을 만들지 않는다.

QT 원본은 **비공개로 저장**한다. 웹·SwiftUI 모두 명시적 공개 확인 후 `share_my_qt`를 호출해 기존 신고·차단·삭제가 적용되는 교회 게시판에 사본을 만든다. 원본 삭제·선택 동의 철회는 이미 공개한 사본을 삭제하지 않으며 게시글 상세에서 별도로 삭제한다. 본문은 [검증한 전자 모듈 배포 근거](faith-bible-source-evidence.md)에 따라 개역한글 KorRV 2.0.1의 장별 파일을 웹·native에 동일 바이트로 포함한다. `/bible` 공개 화면과 native `NativeBibleReaderView`는 개인 기록 동의 없이 오프라인 본문을 읽을 수 있다.

법적 안내는 웹 `/legal/faith/2026-10-14`와 동일 바이트의 native `FaithConsent.md`로 제공한다. 두 클라이언트 모두 SHA-256와 서버 manifest를 검증하고 읽기 동작·선택 체크·명시적 저장 이전에 기능을 활성화하지 않는다. 가입·기존 5종 문서와 이력은 보존한다. 로컬 pgTAP 60건은 트랜잭션 후 롤백하여 검증한다.

## 공동체 집계·명시적 공유 (2026-10-15)

- `get_faith_community(p_organization_id uuid)` → `{server_today,service_year,opted_in,challenge_department_code,revision,notice_version,notice,minimum_group:5,rankings:[{kind,id,name,participants,chapters,average_chapters,rank}]}`. 최신 필수 동의와 정확한 활성 교회 회원권을 확인한다. `kind`는 `church|presbytery|department`. 개인 UUID·이름·QT·읽은 날짜·장 목록은 반환하지 않는다. 현재 서버 한국 연도, 정확한 선택 동의, 해당 연도 집계 옵트인, 유효 회원권과 현재 필수 동의가 모두 있는 계정만 포함한다. 교회/노회 및 **현재 조회자의 정확한 교회 안에서** 직접 선택한 부서별 통독 모임만 집계한다. 각 그룹 참여자가 5명 미만이면 행을 아예 반환하지 않는다. 다른 교회의 같은 부서 코드를 섞거나 해당 교회의 부서 행을 공개하지 않는다. 부서 행 ID는 고정 부서 catalog UUID이며 개인 ID가 아니다. 순위는 1인 평균 읽은 장 수로 계산한다.
- `set_faith_ranking_participation(p_organization_id uuid,p_service_year int,p_opted_in bool,p_notice_version text,p_expected_revision int,p_expected_actor_id uuid,p_challenge_department_code text)` → `{opted_in,challenge_department_code,revision,service_year}`. 진입·기본 동의·개인 기록 동의는 집계 참여를 의미하지 않는다. 서버가 제공한 별도 안내 `2026-10-15`와 사용자의 명시적 선택을 필요로 한다. `p_challenge_department_code`는 `null|adult|young_adult|teen|elementary`; null이면 교회·노회 집계에만 참여한다. 실제 부서 소속·나이·프로필·직책에서 추론하지 않는 **자기 선택 통독 도전 그룹 메타데이터**이며 회원권·부서 임원·권한을 만들거나 변경하지 않는다. 서버 actor/연도 일치와 revision 검증, actor 단위 잠금, 같은 상태·부서 재시도 멱등성, 감사 기록을 적용한다. 참여 취소는 부서 선택도 null로 지우며 개인 기록 동의 철회는 모든 연도의 설정을 삭제한다. 다음 연도는 기본 미참여·부서 미선택으로 다시 시작한다. 참여 취소는 살아 있는 본인 세션으로 필수/선택 동의 만료나 회원권 종료 후에도 가능하다. 권한·동의 만료는 조회 시 즉시 기여를 제외한다.
- `share_my_qt(p_organization_id uuid,p_qt_id uuid,p_client_request_id uuid)` → 게시글 UUID. 해당 actor의 원본만 읽고, 동일 트랜잭션에서 `fellowship` 게시판 초안·발행·공유 표식을 만든다. 요청 UUID=공유 게시글 UUID이다. 동일 요청·QT·교회 재시도는 사본을 추가하지 않고, 다른 원본/actor/교회에 재사용하면 거부한다. 게시글 삭제 뒤 재시도해도 복원하지 않는다. 관리자의 개인 원본 조회 경로는 없다.
- `list_shared_qt(p_organization_id uuid,p_day date=null,p_limit int=25,p_offset int=0)` → `{server_today,day,items:[{id,title,body,created_at,amen_count,reacted_amen}]}`. 기본 날짜는 서버 서울 오늘. 명시적으로 공유된 사본 중 기존 `can_read_post`를 통과한 같은 교회의 발행 글만 날짜별로 반환한다. 페이지 1–50, offset 0–10000. 개인 원본을 자동 조회/공개하지 않는다.
- `set_post_reaction(p_post_id,p_kind:'amen',p_active,p_expected_actor_id)`는 공통 게시판 RPC이며 actor 일치와 actor·게시글·종류 유일키로 아멘을 처리한다. 원하는 상태 재시도는 카운트를 중복 증가시키지 않는다.

본문 선택→AI 연결은 선택한 구절·출처만 로컬 메모리의 편집 가능한 질문으로 준비한다. 개인 QT·진도는 첨부하지 않으며 AI 화면에서 별도 공급자 안내 확인 및 의도적 제출 전에는 전송하지 않는다.

## 오늘의 연간 통독 목표

웹 `faithTodayPlan`과 SwiftUI `NativeBibleCanon.todayPlan`은 snapshot의 서버 `server_today`만 사용한다. 그 해의 총 일수 D(평년365/윤년366), 서버 날짜의 연중 일수 n에 대해 `floor((n-1)*1189/D)+1 ... floor(n*1189/D)`를 목표로 제공한다. 연중 하루 3~4장, 첫날 1~3장, 마지막 날 1186~1189장이고 1,189장 전체가 중복·누락 없이 한 번씩 포함된다. 기기 시계나 임의 완료 이력으로 계획 날짜를 만들지 않는다. 홈과 상세에 목표·읽음 상태·해당 장 본문 링크를 표시하며, 상세의 명시적 읽음 버튼만 기존 단일 장 RPC를 호출한다. 이전에 체크한 장·원래 완료 날짜·streak 계산을 재생성하거나 자동으로 덮어쓰지 않는다.


회귀 소스: `supabase/tests/faith_community.sql`, `apps/web/src/test/faithBible.test.tsx`, `faithCommunity.test.tsx`, `faithPlan.test.ts`, `faith.test.tsx`, `apps/ios-native/Tests/NativeFaithTests.swift`. 이 변경의 통합 시험 실행 결과는 통합 담당자가 별도로 기록한다.
