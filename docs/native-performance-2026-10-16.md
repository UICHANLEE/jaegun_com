# 네이티브 앱 공통 성능 최적화 — 2026-10-16

## 범위와 판정

사용자가 앞선 로그인 화면의 속도 개선을 확인한 뒤 앱 전반의 불필요한 처리를 줄이도록 요청했다. 이번에는 네이티브 공통 API 계층, 게시판 목록·상세, 사진 표시, 성경 읽기, 회의·라이브의 화면 수명 코드를 점검하고 아래 병목을 수정했다. 모든 기능의 실기기 성능 검증이나 웹·DB 전체 최적화 완료를 의미하지 않는다. 운영 DB·RLS·배포 설정은 변경하지 않았다.

| 영역 | 확인한 불필요한 작업 | 변경 |
| --- | --- | --- |
| 공통 API | `@MainActor NativeAPI`에서 성공 응답 JSON 파싱 | immutable JSON 결과를 백그라운드 worker에서 만든 뒤 호출자에 전달 |
| 게시판 목록 | 각 행이 계산 프로퍼티의 전체 필터를 다시 실행하고 게시판 이름을 선형 검색 | 렌더링당 필터 결과 1회 계산, 이름 lookup dictionary 구성 |
| 게시글 상세 | 게시글 접근 확인 후 미디어 목록, 댓글을 순차 조회 | 접근 확인은 유지하고 이후 두 독립 조회를 병렬 실행 |
| 사진 표시 | 최대 15MB 원본을 그대로 화면용 이미지로 생성 | ImageIO에서 화면용 raster를 최대 2048px로 제한하고 백그라운드에서 생성. 원본 업로드 파일은 변경하지 않음 |
| 성경 읽기 | 장 이동마다 manifest 읽기·파싱·전체 메타데이터 검증과 장 파일 해시 계산이 화면 처리 경로에서 실행 | 같은 reader에서 검증된 manifest 재사용, 장 읽기·해시·파싱은 백그라운드 실행. 장별 SHA-256 검증은 유지 |
| 회의·라이브 | 백그라운드/숨은 탭 진입 시 첫 조회, sleep 취소 후 마지막 불필요한 조회 가능 | 활성 앱·탭에서만 polling 시작, 취소된 sleep은 즉시 종료하고 재조회 직전 신원·가시성 확인 |

사진 구현은 Apple의 [썸네일 최대 픽셀 크기 및 방향 보정 옵션](https://developer.apple.com/documentation/imageio/kcgimagesourcethumbnailmaxpixelsize)을 사용한다. 전체 JSON/사진 worker는 취소를 전달하고 반환 직전에도 취소 여부를 확인한다. 이미지 처리가 끝나도 계정·동의·앱 활성 상태가 달라졌으면 화면에 적용하지 않는다. 성경은 장/재시도 식별자가 바뀌면 이전 결과를 버린다.

## 바꾸지 않은 것

- 권한 확인·정확한 동의 문서 검증·MFA·RLS/RPC와 실제 mutation 흐름.
- 미디어 서명 URL 60초 / 클라이언트 URL 캐시 45초, 현재 세션·동의 경계.
- 개인 QT/동의 화면의 민감정보 초기화, 계정별 보호 데이터 경계. 빠르게 보이도록 공용 데이터 캐시를 추가하지 않았다.
- 원본 미디어, 영상 갱신·재검증, dormant scanner/transcoder.
- 데이터 영구 캐시, 자동 권한 승인, 쓰기 재시도는 추가하지 않았다.

## 테스트 근거

- `npm run test:native-performance`: 5개 통과.
  - 실제 `NativeBackgroundWork.swift`를 macOS Swift로 실행했다. 5,000행 JSON·null·잘못된 JSON·취소를 확인했다.
  - 테스트용 4000×3000 PNG가 512×384 raster로 생성되고 alpha가 유지되는지 확인했다. JPEG EXIF 방향 6은 384×512로 보정됐다. 잘못된 이미지/크기와 취소를 확인했다.
  - 축소 raster의 `bytesPerRow × height`가 원본 fixture의 10% 미만인지 확인했다. 이는 앱의 peak RAM이나 사용자 iPhone의 FPS를 측정한 수치가 아니다.
  - 실제 Swift 로그인 라우터의 64조합 실행과 코드 통합 경계 정적 검사도 포함한다. UIKit 전체 단위 테스트를 실행한 것은 아니다.
- `npm run test:design`: 4개 통과.
- `npm run check:runtime`: 보호 파일 28개 통과.
- `npm run test:security-static`: 비밀정보 스캔·법적 문서 해시·migration lint와 Edge 보안 테스트 51개 통과.
- `xcodebuild ... -destination 'generic/platform=iOS Simulator' ... build-for-testing`: 앱과 기존 XCTest 타깃 컴파일 성공(exit 0). 이전부터의 Pods/deprecated API 경고는 남아 있다.
- `git diff --check`: 통과.

성능 수치가 없으므로 ‘몇 배 빨라졌다’, ‘버벅임이 사라졌다’고 판정하지 않는다. 이전 로그인 개선에 대한 사용자 확인과 이번 최적화의 실측 결과를 혼동하지 않는다.

## 실기기 배포 기록

2026-10-16 한국 시각 08:09 이후, 현재 소스의 실기기 Release 빌드 성공과 코드 서명 검증을 확인한 뒤 iPhone 16의 기존 `com.uichanlee.jaegun` 앱을 업데이트했다. `devicectl`이 설치 성공을 반환했다. 앱 삭제·Keychain 초기화·운영 DB 변경은 하지 않았다.

설치 실행 파일 SHA-256은 `778174b042a9e7ed7d7f990df01fb3726f6d207bf5f869f648306a1c38c48c29`다. Info.plist의 bundle version은 여전히 `1`이므로 이번 개발 기기 업데이트는 실행 파일 해시와 설치 기록으로 구분한다. App Store/TestFlight 제출 전 빌드 번호 정리는 별도 출시 과제다.

설치 후 실행 요청은 iPhone 잠금으로 거절됐다(`Locked`). 사용자 잠금 해제 후 사진이 있는 게시글·성경 장 이동·탭 복귀 등 실제 화면 확인이 남아 있다. 설치 성공을 기능·속도 검증 완료로 기록하지 않는다.

## 다음 측정·최적화 대상

1. iPhone Release 빌드에서 사진이 있는 게시글 열기/스크롤, 본문 장 이동, 큰 목록 검색, 회의/라이브 진입·이탈 시간을 재현하고 Instruments로 측정.
2. 영수증 WebP 변환: 현재 메인 실행 경로에 반복 압축이 남아 있다. OCR·판독 품질, 카메라 이미지 방향, 계정/장부 전환 중 취소를 별도로 검증한 다음 전환한다. 일반 사진 표시용 축소를 영수증 업로드 원본에 적용하지 않았다.
3. 성경 전체 검색은 이미 background worker와 취소를 사용한다. 영속 검색 인덱스는 필요성·효과를 측정한 뒤 판단한다.
4. 대규모 통신 지연은 authenticated RPC별 실제 응답 시간과 DB 실행 계획을 확인한 뒤 다룬다. 이번 작업에서는 추측으로 인덱스나 권한 정책을 수정하지 않았다.
5. 웹은 별도 React 렌더링·네트워크 프로파일링 대상이다. 네이티브 최적화만으로 웹 전체가 개선됐다고 보고하지 않는다.

## 재점검: 공통 진입 DB 병목 (같은 날 후속 작업)

사용자는 앱 전반이 여전히 느리다고 보고했다. 앞선 클라이언트 최적화만으로 체감 문제가 해결됐다고 판정하지 않는다. 아래는 이번 후속 작업에서 새로 확인한 근거다.

- 운영 `pg_stat_statements`에서 기존 `get_my_context`는 누적 100회, 평균 290.95ms, 최대 481.18ms였다. 통계 누적 기간/호출 주체가 섞인 수치이므로 이번 iPhone의 HTTP 지연으로 해석하지 않는다. 통계는 초기화하지 않았다.
- 기본 계정 상태 조회가 매번 `get_my_governance_access`를 통해 총회·노회·교회 42개 활성 범위의 임원 권한을 계산했다. 네이티브 기본 진입과 채팅 재검증은 이 `governance_access` 필드를 사용하지 않는다. 관리 화면은 별도 권한 RPC를 이미 사용한다.
- `get_my_native_context()`를 추가해 불필요한 권한 목록 계산만 분리했다. 호출자 UID, 현재 필수 동의, 본인 프로필·멤버십·가입 신청·관리자 상태는 기존과 동일하다. 고정 search_path, 인자 없는 actor-bound 함수, authenticated에만 실행 허용을 적용했다. 기존 웹/구버전 RPC와 조직별 관리 권한 검사는 변경하지 않았다.
- 운영 migration `20261016002835_native_lightweight_context` 적용 성공 및 이력 일치를 확인했다. 네이티브 진입과 실시간 채팅 재검증의 두 호출 지점을 새 RPC로 전환했다. 권한 캐시나 보호 데이터 영속 캐시는 추가하지 않았다.

### 실행한 회귀/성능 검사

`supabase/tests/native_lightweight_context.sql`을 운영 DB의 rollback 트랜잭션으로 실행했다. 실제 회원이 아닌 임시 synthetic 계정으로만 동의를 만들고 모든 fixture를 롤백했다. 후속 조회에서 잔여 synthetic 계정은 0개였다.

- 9개 검사 통과: anon 실행 차단, authenticated 실행 허용, actor 인자 없음, 비인증 차단, 미동의 관리자 차단, 기존 필드 일치, 본인/교회 범위, 동의 철회 차단, 신규 미동의 계정 차단.
- 동일 synthetic 관리자, DB 내부 각 3회 실행 평균: 기존 183.386ms → 새 조회 2.141ms. 이는 HTTP 왕복·렌더링·일반 회원 시나리오를 포함하지 않으며 앱 전체가 약 86배 빨라졌다는 뜻이 아니다.
- 변경 후 `test:native-performance` 5개, `test:design` 4개, 보호 runtime 28파일, Edge 보안 51개, 비밀정보/동의 문서/migration 검사와 `git diff --check` 통과.

### 후속 빌드·설치

09:31 한국 시각에 현재 소스의 iPhone Release 빌드가 exit 0으로 완료됐다. 기존 Pods deployment-target 및 deprecated API 경고는 남아 있다. 앱 ID와 codesign strict 검증을 통과한 빌드를 연결된 iPhone 16에 업데이트했고, 09:32 전 `devicectl`이 설치 성공을 반환했다. 실행 파일 SHA-256은 `ca2745fa3a2cb0659153d2a5c3a4d4a54f6449ccab42f3911bde7af30456ab6e`다. 기존 데이터/Keychain을 삭제하지 않았다. 설치 성공은 화면별 체감 속도 검증을 대신하지 않는다.

### 실기기 측정의 한계

기존 설치 앱을 실행한 iPhone 16에 Time Profiler를 PID로 연결해 20초 캡처했다. 250ms 이상 potential-hang 항목은 없었지만 CPU 샘플은 9개뿐이었다. 느린 모든 화면을 실제 조작했다고 검증할 수 없는 캡처이므로 '앱에 버벅임이 없다'거나 'CPU 병목이 없다'는 근거로 쓰지 않는다. trace에는 인증 토큰·요청 본문을 출력하거나 외부로 전송하지 않았다. 실제 화면별 HTTP 왕복 및 화면 표시 시간 검증은 별도다.
