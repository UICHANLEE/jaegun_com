import { useEffect, useRef, useState } from "react";
import { useLocation, useNavigate } from "react-router-dom";
import { Bird, X } from "@phosphor-icons/react";
import "./app-guide.css";

type GuideStep = { title: string; text: string; to: string; target: string; practice?: "search" | "post" | "chat" };
const steps: readonly GuideStep[] = [
  { title: "교회 공지", text: "여기서 우리 교회의 공지와 소식을 확인해요.", to: "/app/home", target: ".home-widget--notice" },
  { title: "달력의 화살표", text: "왼쪽은 이전 달, 오른쪽은 다음 달이에요. 오늘 버튼은 이번 달로 돌아와요.", to: "/app/events", target: ".event-calendar__toolbar" },
  { title: "날짜 선택", text: "날짜를 누르면 그날의 모임이 아래에 나타나요. 모임을 열어 참석 여부를 선택할 수 있어요.", to: "/app/events", target: ".event-calendar__grid" },
  { title: "게시글 검색", text: "돋보기 입력칸에 제목이나 작성자 이름을 적어 찾아요. 아래에서 연습해 볼까요?", to: "/app/posts", target: '.feed-tools .search-field', practice: "search" },
  { title: "글쓰기 버튼", text: "글쓰기를 누르면 제목과 내용을 적는 화면이 열려요. 여기서는 등록 없이 연습해요.", to: "/app/posts", target: '.feed-page .page-intro__action', practice: "post" },
  { title: "채널과 개인 대화", text: "채널은 여러 사람이 함께 이야기하는 공간이고, 개인 대화는 두 사람이 나누는 대화예요.", to: "/app/chats", target: ".channel-tabs" },
  { title: "새 대화 버튼", text: "새 대화를 누르고 상대방을 선택하면 메시지를 보낼 수 있어요. 아래에서 먼저 연습해 보세요.", to: "/app/chats", target: ".chat-list-page__content > button", practice: "chat" },
  { title: "계정과 안전", text: "내 정보에서 개인정보 동의, 차단 목록, 신고와 계정 삭제를 확인해요.", to: "/app/more", target: ".community-account-settings h2" },
];

export function AppGuide({ showNotice }: { showNotice: boolean }) {
  const [step, setStep] = useState<number | null>(null);
  const [practice, setPractice] = useState("");
  const [practiced, setPracticed] = useState(false);
  const [rect, setRect] = useState<{ top: number; left: number; width: number; height: number } | null>(null);
  const navigate = useNavigate();
  const location = useLocation();
  const navigationFrom = useRef<string | null>(null);
  const current = step === null ? null : steps[step];
  function moveTo(next: number | null) {
    setPractice("");
    setPracticed(false);
    setRect(null);
    const destination = next === null ? undefined : steps[next]?.to;
    navigationFrom.current = destination && destination !== location.pathname ? location.key : null;
    setStep(next);
    if (navigationFrom.current && destination) navigate(destination);
  }
  useEffect(() => {
    if (!current) return;
    if (location.pathname !== current.to) {
      // A guide button may update the step before the router commits its navigation.
      if (navigationFrom.current !== location.key) setStep(null);
      return;
    }
    navigationFrom.current = null;
    let target: Element | null = null;
    let frame = 0;
    const update = () => {
      const next = document.querySelector(current.target);
      if (next !== target) {
        target = next;
        if (target && typeof target.scrollIntoView === "function") target.scrollIntoView({ block: "start", behavior: "auto" });
      }
      if (!target) { setRect(null); return; }
      const box = target.getBoundingClientRect();
      setRect({ top: box.top, left: box.left, width: box.width, height: box.height });
    };
    const schedule = () => { cancelAnimationFrame(frame); frame = requestAnimationFrame(update); };
    const observer = new MutationObserver(schedule);
    observer.observe(document.getElementById("community-main") ?? document.body, { childList: true, subtree: true });
    window.addEventListener("resize", schedule);
    window.addEventListener("scroll", schedule, true);
    schedule();
    return () => { observer.disconnect(); cancelAnimationFrame(frame); window.removeEventListener("resize", schedule); window.removeEventListener("scroll", schedule, true); };
  }, [current, location.key, location.pathname]);
  return (
    <>
      {showNotice ? <aside className="app-guide-notice" aria-label="앱 이용 안내">
        <div><strong>앱 안내 에이전트를 사용해보세요</strong><p>캐릭터와 함께 주요 기능을 둘러보세요.</p></div>
        <button type="button" onClick={() => moveTo(0)}>안내 시작</button>
      </aside> : null}
      {current && step !== null && location.pathname === current.to ? (
        <>
        {rect ? <div className="app-guide__spotlight" aria-hidden="true" style={{ top: rect.top - 4, left: rect.left - 4, width: rect.width + 8, height: rect.height + 8 }} /> : null}
        <section className="app-guide" aria-label="앱 이용 안내 에이전트">
          <div className="app-guide__character" aria-hidden="true"><Bird weight="fill" /></div>
          <div className="app-guide__body" aria-live="polite">
            <span>{step + 1} / {steps.length}</span>
            <strong>{current.title}</strong>
            <p>{current.text}</p>
            {!rect ? <small>강조할 항목이 아직 없어요. 다음 단계로 넘어갈 수 있어요.</small> : null}
          </div>
          <button className="app-guide__close" type="button" aria-label="안내 종료" onClick={() => moveTo(null)}><X /></button>
          {current.practice ? <form className="app-guide__practice" onSubmit={(event) => { event.preventDefault(); setPracticed(true); }}>
            <label htmlFor="guide-practice">{current.practice === "search" ? "검색어 연습" : current.practice === "post" ? "글 제목 연습" : "메시지 연습"}</label>
            <input id="guide-practice" value={practice} maxLength={100} onChange={(event) => { setPractice(event.target.value); setPracticed(false); }} placeholder={current.practice === "search" ? "예: 청년 모임" : current.practice === "post" ? "예: 이번 주 모임 안내" : "예: 안녕하세요!"} />
            <button type="submit" disabled={!practice.trim()}>연습하기</button>
            <small role="status">{practiced ? "잘했어요! 연습 내용은 저장되거나 전송되지 않았어요." : "연습용이에요. 실제로 등록하거나 보내지 않아요."}</small>
          </form> : null}
          <div className="app-guide__controls">
            <button type="button" onClick={() => moveTo(step - 1)} disabled={step === 0}>이전</button>
            <button type="button" onClick={() => moveTo(step === steps.length - 1 ? null : step + 1)}>{step === steps.length - 1 ? "완료" : "다음"}</button>
          </div>
        </section>
        </>
      ) : null}
    </>
  );
}
