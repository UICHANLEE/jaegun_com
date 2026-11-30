import { Link } from 'react-router-dom';
import { useAppData } from '../data/AppDataProvider';
import { canModerateCommunity, resolveAppBranch, reviewableApplications } from './access';

export function DeferredFeaturePage() {
  return <section className="page-stack" aria-labelledby="deferred-feature-title">
    <h1 id="deferred-feature-title">다음 버전에서 만나요</h1>
    <p>v1.0은 교회 소식·게시판·채팅·모임에 집중합니다. 이 기능의 기존 기록은 삭제하지 않았습니다.</p>
    <Link className="button button--primary" to="/app/home">홈으로 돌아가기</Link>
  </section>;
}
export function CoreManagementHome() {
  const { viewer, applications } = useAppData();
  const branch = resolveAppBranch(viewer);
  const delegateOnly = branch === 'governance_delegate';
  const title = branch === 'minister' ? '사역자 관리' : branch === 'executive' ? '임원 관리' : '공동체 관리';
  return <div className="page-stack">
    <h1>{title}</h1><p>가입 승인·기본 회원관리·공동체 안전을 확인하세요.</p>
    {!delegateOnly ? <nav className="card community-shortcuts" aria-label="기본 관리">
      <Link to="/manage/approvals">가입 승인 · 대기 {reviewableApplications(viewer, applications).length}건</Link>
      <Link to="/manage/members">회원 관리</Link>
    </nav> : <p>조직 위임 도구는 다음 버전에서 제공합니다. 기존 위임 권한은 변경하지 않았습니다.</p>}
    {canModerateCommunity(viewer) ? <Link className="button button--secondary" to="/manage/moderation">신고 검토</Link> : null}
    {viewer?.profile.globalRole === 'platform_admin' ? <Link className="button button--secondary" to="/manage/operations">안전 운영·감사</Link> : null}
    <Link to="/app/events">일정 관리</Link><Link to="/app/home">공동체 홈</Link>
  </div>;
}
