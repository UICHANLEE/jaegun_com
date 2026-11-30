import { useRef, useState, type ReactNode } from "react";
import { ArrowCounterClockwise, SlidersHorizontal } from "@phosphor-icons/react";
import { Link, useOutletContext } from "react-router-dom";
import { useAppData } from "../data/AppDataProvider";
import { HomeWidgetEditor } from "../components/home/HomeWidgetEditor";
import { HomeFeedWidget, HomeGroupsWidget, HomeNoticeWidget, HomeScheduleWidget } from "../components/home/HomeWidgets";
import { HOME_WIDGET_IDS, type HomeWidgetId } from "../components/home/homeWidgetTypes";
import { useHomeWidgetLayout } from "../components/home/useHomeWidgetLayout";
import "./member-community-home.css";

const issueDate = new Intl.DateTimeFormat("ko-KR", {
  timeZone: "Asia/Seoul", year: "numeric", month: "long", day: "numeric",
});
const issueWeekday = new Intl.DateTimeFormat("ko-KR", { timeZone: "Asia/Seoul", weekday: "short" });

const HOME_WIDGET_COMPONENTS = {
  faith: () => null,
  notice: HomeNoticeWidget,
  feed: HomeFeedWidget,
  groups: HomeGroupsWidget,
  schedule: HomeScheduleWidget,
};

export function MemberHomePage() {
  const { viewer, mode } = useAppData();
  const scope = viewer?.membership
    ? `${mode}:${viewer.profile.id}:${viewer.membership.organizationId}`
    : null;

  // Remount drafts as well as preferences when the actor or church changes.
  return <MemberHomeLayout key={scope ?? "signed-out"} scope={scope} />;
}

function MemberHomeLayout({ scope }: { scope: string | null }) {
  const { viewer, organizations } = useAppData();
  const mobileTools = useOutletContext<ReactNode>();
  const { layout, saveLayout } = useHomeWidgetLayout(scope);
  const [draft, setDraft] = useState<HomeWidgetId[] | null>(null);
  const [status, setStatus] = useState<string | null>(null);
  const editButton = useRef<HTMLButtonElement>(null);
  const church = organizations.find((organization) => organization.id === viewer?.membership?.organizationId);
  const coreLayout = layout.filter(id => id !== 'faith');
  const visibleWidgets = draft ?? (coreLayout.length ? coreLayout : ['notice', 'feed', 'schedule'] as HomeWidgetId[]);
  const today = new Date();

  function closeEditor() {
    setDraft(null);
    editButton.current?.focus();
  }

  function saveHome() {
    if (!draft) return;
    const persisted = saveLayout(draft);
    closeEditor();
    setStatus(persisted
      ? "홈 구성을 이 기기에 저장했습니다."
      : "현재 화면에 적용했습니다. 이 기기에는 저장하지 못했습니다.");
  }

  return (
    <div className={`member-home-page${draft ? " member-home-page--editing" : ""}`}>
      <header className="member-home-heading">
        <div className="member-home-masthead">
          <img src="/assets/brand-mark-tight.png" width="34" height="44" alt="" />
          <h1>{church ? <Link to={`/app/churches/${church.id}`}>{church.name}</Link> : "재건 공동체"}</h1>
          <span className="member-home-edition">공동체 주보</span>
        </div>
        <div className="member-home-issue">
          <time dateTime={today.toISOString()}>{issueDate.format(today)} ({issueWeekday.format(today)})</time>
          <div className="member-home-tools">
            <button
              ref={editButton}
              className="member-home-edit-button"
              type="button"
              aria-expanded={draft !== null}
              aria-controls={draft ? "home-widget-editor" : undefined}
              onClick={() => {
                setStatus(null);
                setDraft(draft ? null : [...visibleWidgets]);
              }}
            >
              {draft ? <ArrowCounterClockwise aria-hidden="true" /> : <SlidersHorizontal aria-hidden="true" />}
              {draft ? "편집 취소" : "홈 편집"}
            </button>
            {mobileTools}
          </div>
        </div>
      </header>

      {status ? <p className="member-home-status" role="status">{status}</p> : null}
      {draft ? (
        <div id="home-widget-editor">
          <HomeWidgetEditor
            layout={draft}
            onChange={setDraft}
            onSave={saveHome}
            onCancel={closeEditor}
            onReset={() => setDraft(HOME_WIDGET_IDS.filter(id => id !== 'faith'))}
          />
          <div className="member-home-preview-label"><span>미리보기</span><small>저장 전에는 기존 구성을 변경하지 않습니다.</small></div>
        </div>
      ) : null}

      <div className="member-home-widgets" aria-label="홈 위젯">
        {visibleWidgets.map((id) => {
          const Widget = HOME_WIDGET_COMPONENTS[id];
          return <Widget key={id} />;
        })}
      </div>
    </div>
  );
}
