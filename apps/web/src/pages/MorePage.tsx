import { Link } from "react-router-dom";
import { useAppData } from "../data/AppDataProvider";
import { canManageChurch, resolveAppBranch } from "../components/access";
import { Avatar, PageIntro } from "../components/ui";
import { AppearancePicker } from '../components/AppearancePicker';
import { SessionAction } from '../components/SessionAction';
import { CaretRight } from "@phosphor-icons/react";

const ACCOUNT_LINKS = [
  ["/app/privacy", "개인정보·동의"],
  ["/app/security", "로그인·보안"],
  ["/app/blocked-users", "차단한 사용자"],
  ["/app/reports", "내 신고·이의신청"],
  ["/support", "고객지원"],
  ["/app/account", "계정 삭제"],
] as const;

export function MorePage() {
  const { viewer, organizations } = useAppData();
  const church = organizations.find(item => item.id === viewer?.membership?.organizationId);
  const manager = canManageChurch(viewer);
  const branch = resolveAppBranch(viewer);
  const managementLabel = branch === "platform_admin" ? "최고 관리자 관제" : branch === "minister" ? "목사님·사역자 관리" : "임원·위임 업무";
  return (
    <div className="page-stack community-account-page">
      <PageIntro eyebrow="재건 공동체" title="내 정보" description="소속과 계정, 안전 설정을 확인하세요." />
      <Link className="community-account-identity" to="/app/profile">
        <Avatar name={viewer?.profile.displayName ?? "회원"} size="medium" />
        <div><strong>{viewer?.profile.displayName}</strong><span>{church?.name ?? "교회 소속 없음"}</span></div>
        <span className="community-account-identity__action">프로필·소속 확인 <CaretRight aria-hidden="true" /></span>
      </Link>
      {manager ? <section className="card"><h2>{managementLabel}</h2><Link className="button button--secondary" to="/manage/home">관리 화면 열기</Link></section> : null}
      <section className="appearance-panel"><h2>화면 설정</h2><p>이 기기에만 적용됩니다.</p><AppearancePicker /></section>
      <section className="community-account-settings"><h2>계정·안전</h2>
        <nav aria-label="계정과 안전">
          {ACCOUNT_LINKS.map(([url, label]) => <Link to={url} key={url}>{label}<CaretRight aria-hidden="true" /></Link>)}
        </nav>
        <SessionAction />
      </section>
    </div>
  );
}
