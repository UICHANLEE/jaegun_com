import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  __resetDemoEventsForTests,
  getEventOccurrence,
  getEventLogistics,
  normalizeEventOccurrence,
  respondToEvent,
  saveEvent,
  saveEventLogistics,
  validateEventDraft,
} from "../data/events";
import type { EventDraft } from "../data/events";

const mockAppData = {
  mode: "demo" as const,
  viewer: {
    profile: { id: "event-test-manager", displayName: "일정 관리자", email: "manager@example.com", globalRole: "platform_admin" as const },
    membership: { id: "membership-1", organizationId: "org-19", userId: "event-test-manager", role: "executive" as const, status: "active" as const, executiveOfficeCodes: [] },
  },
  organizations: [{ id: "org-19", name: "재건테스트교회" }],
  getServerNow: () => Date.now(),
};

vi.mock("../data/AppDataProvider", () => ({
  useAppData: () => mockAppData,
}));

import { EventCalendarPage, EventDetailPage, EventEditorPage } from "../pages/EventPages";

const demoContext = {
  scopeId: "demo-church-org-19",
  scopeName: "재건테스트교회",
  canManageLogistics: true,
  actorName: "참석 회원",
};

function singleDraft(overrides: Partial<EventDraft> = {}): EventDraft {
  return {
    id: "event-capacity-test",
    create: true,
    scopeId: "demo-church-org-19",
    title: "정원 테스트",
    hostName: "일정 개최자",
    description: "",
    location: "교육관",
    startsAt: "2099-09-04T01:00:00.000Z",
    endsAt: "2099-09-04T02:00:00.000Z",
    capacity: 1,
    recurrenceFrequency: "none",
    recurrenceInterval: 1,
    recurrenceWeekdays: [],
    recurrenceMonthDay: null,
    recurrenceUntil: null,
    recurrenceCount: null,
    reminderOffsetsMinutes: [60],
    ...overrides,
  };
}

beforeEach(() => {
  __resetDemoEventsForTests();
  vi.restoreAllMocks();
});

describe("events adapter", () => {
  it("normalizes the server occurrence contract without exposing attendee identities", () => {
    expect(normalizeEventOccurrence({
      occurrence_id: "occurrence-1",
      event_id: "event-1",
      scope_id: "scope-1",
      scope_type: "presbytery",
      scope_name: "서울노회",
      title: "노회 일정",
      host_name: "노회 개최자",
      starts_at: "2099-09-04T01:00:00.000Z",
      ends_at: "2099-09-04T02:00:00.000Z",
      recurrence_frequency: "weekly",
      recurrence_interval: 1,
      recurrence_weekdays: [6],
      reminder_offsets_minutes: [1440, 60],
      own_response: "waitlist",
      yes_count: 300,
      waitlist_count: 4,
      waitlist_position: 2,
      can_manage: false,
      can_manage_logistics: true,
    })).toEqual(expect.objectContaining({
      scopeType: "presbytery",
      hostName: "노회 개최자",
      canManageLogistics: true,
      ownResponse: "waitlist",
      yesCount: 300,
      waitlistPosition: 2,
    }));
  });

  it("uses the server clock when supplied and leaves temporal authority to the database otherwise", () => {
    const oldDraft = singleDraft({ startsAt: "2020-01-01T01:00:00.000Z", endsAt: "2020-01-01T02:00:00.000Z" });
    expect(validateEventDraft(oldDraft)).toBeNull();
    expect(validateEventDraft(oldDraft, new Date("2026-08-27T00:00:00.000Z"))).toContain("지난 일정");
  });

  it("rejects arbitrary or internally inconsistent recurrence input", () => {
    expect(validateEventDraft(singleDraft({
      recurrenceFrequency: "weekly",
      recurrenceInterval: 1,
      recurrenceWeekdays: [1, 1],
      recurrenceCount: 4,
    }))).toContain("반복 요일");
    expect(validateEventDraft(singleDraft({
      recurrenceFrequency: "monthly",
      recurrenceInterval: 1,
      recurrenceWeekdays: [],
      recurrenceMonthDay: 1,
      recurrenceCount: 30,
    }))).not.toBeNull();
  });

  it("applies capacity, idempotent retries, and FIFO waitlist promotion in demo QA", async () => {
    const draft = singleDraft();
    await saveEvent("demo", draft, new Date("2099-01-01T00:00:00.000Z"));
    const occurrenceId = `${draft.id}-occurrence-0`;
    expect((await respondToEvent("demo", "member-a", occurrenceId, "yes", "operation-a", demoContext)).response).toBe("yes");
    const firstWaiting = await respondToEvent("demo", "member-b", occurrenceId, "yes", "operation-b", demoContext);
    expect(firstWaiting).toEqual(expect.objectContaining({ response: "waitlist", waitlistPosition: 1 }));
    expect(await respondToEvent("demo", "member-b", occurrenceId, "yes", "operation-b", demoContext)).toEqual(firstWaiting);
    expect((await respondToEvent("demo", "member-c", occurrenceId, "yes", "operation-c", demoContext)).waitlistPosition).toBe(2);
    await respondToEvent("demo", "member-a", occurrenceId, "no", "operation-a-no", demoContext);
    expect((await getEventOccurrence("demo", "member-b", occurrenceId, demoContext)).ownResponse).toBe("yes");
    expect((await getEventOccurrence("demo", "member-c", occurrenceId, demoContext)).waitlistPosition).toBe(1);
  });

  it("requires an explicit host and persists its trimmed label", async () => {
    expect(validateEventDraft(singleDraft({ hostName: " " }))).toContain("개최자");
    await saveEvent("demo", singleDraft({ hostName: "  명시한 개최자  " }));
    expect((await getEventOccurrence("demo", "member-a", "event-capacity-test-occurrence-0", demoContext)).hostName).toBe("명시한 개최자");
  });

  it("keeps demo rosters minimal, scope-bound, and free of invented attendees", async () => {
    await saveEvent("demo", singleDraft());
    const occurrenceId = "event-capacity-test-occurrence-0";
    expect((await getEventLogistics("demo", "manager", occurrenceId, demoContext)).participants).toEqual([]);
    await respondToEvent("demo", "member-a", occurrenceId, "yes", "roster-yes", { ...demoContext, actorName: "실제 응답 이름" });
    expect((await getEventLogistics("demo", "manager", occurrenceId, demoContext)).participants).toEqual([
      expect.objectContaining({ userId: "member-a", displayName: "실제 응답 이름", response: "yes", groupId: null, vehicleId: null }),
    ]);
    await expect(getEventLogistics("demo", "member-a", occurrenceId, { ...demoContext, canManageLogistics: false })).rejects.toThrow("권한");
    await expect(getEventLogistics("demo", "manager", occurrenceId, { ...demoContext, scopeId: "other-church" })).rejects.toThrow("권한");
  });

  it("enforces seats, revision conflicts, and RSVP allocation cleanup in demo plans", async () => {
    await saveEvent("demo", singleDraft({ capacity: 2 }));
    const occurrenceId = "event-capacity-test-occurrence-0";
    await respondToEvent("demo", "member-a", occurrenceId, "yes", "plan-a", demoContext);
    await respondToEvent("demo", "member-b", occurrenceId, "yes", "plan-b", demoContext);
    const current = await getEventLogistics("demo", "manager", occurrenceId, demoContext);
    const draft = {
      revision: current.revision,
      groups: [{ id: "group-a", name: "1조" }],
      vehicles: [{ id: "vehicle-a", label: "1호차", seatCount: 2, driverUserId: "member-a" }],
      assignments: ["member-a", "member-b"].map((userId) => ({ userId, groupId: "group-a", vehicleId: "vehicle-a" })),
    };
    await expect(saveEventLogistics("demo", "manager", occurrenceId, { ...draft, vehicles: [{ ...draft.vehicles[0], seatCount: 1 }] }, demoContext)).rejects.toThrow("좌석");
    const saved = await saveEventLogistics("demo", "manager", occurrenceId, draft, demoContext);
    expect(saved.revision).toBe(1);
    await expect(saveEventLogistics("demo", "manager", occurrenceId, draft, demoContext)).rejects.toThrow("revision_conflict");
    await respondToEvent("demo", "member-a", occurrenceId, "no", "plan-a-no", demoContext);
    const cleaned = await getEventLogistics("demo", "manager", occurrenceId, demoContext);
    expect(cleaned.participants.find((participant) => participant.userId === "member-a")).toEqual(expect.objectContaining({ groupId: null, vehicleId: null }));
    expect(cleaned.vehicles[0].driverUserId).toBeNull();
    expect(cleaned.revision).toBeGreaterThan(saved.revision);
  });
});

describe("event pages", () => {
  it("filters events by the selected Seoul day and keeps empty months navigable", async () => {
    vi.spyOn(mockAppData, "getServerNow").mockReturnValue(Date.parse("2099-10-01T01:00:00Z"));
    await saveEvent("demo", singleDraft({ startsAt: "2099-10-01T01:00:00Z", endsAt: "2099-10-01T02:00:00Z" }));
    await saveEvent("demo", singleDraft({ id: "next-day", title: "다음 날 모임", startsAt: "2099-10-02T01:00:00Z", endsAt: "2099-10-02T02:00:00Z" }));
    render(<MemoryRouter><EventCalendarPage /></MemoryRouter>);
    expect(await screen.findByRole("link", { name: /정원 테스트/ })).toBeInTheDocument();
    expect(screen.queryByRole("link", { name: /다음 날 모임/ })).not.toBeInTheDocument();
    const calendarToggle = screen.getByRole("button", { name: /날짜 선택/ });
    expect(calendarToggle).toHaveAttribute("aria-expanded", "false");
    expect(screen.queryByRole("button", { name: "다음 달" })).not.toBeInTheDocument();
    fireEvent.click(calendarToggle);
    expect(calendarToggle).toHaveAttribute("aria-expanded", "true");
    fireEvent.click(screen.getByRole("button", { name: /2099-10-02, 일정/ }));
    expect(screen.getByRole("link", { name: /다음 날 모임/ })).toBeInTheDocument();
    expect(screen.queryByRole("link", { name: /정원 테스트/ })).not.toBeInTheDocument();
    expect(calendarToggle).toHaveAttribute("aria-expanded", "false");
    fireEvent.click(calendarToggle);
    fireEvent.click(screen.getByRole("button", { name: "다음 달" }));
    await waitFor(() => expect(screen.queryByRole("link", { name: /다음 날 모임/ })).not.toBeInTheDocument());
    expect(screen.getByRole("button", { name: "이전 달" })).toBeEnabled();
    fireEvent.click(screen.getByRole("button", { name: "오늘" }));
    expect(await screen.findByRole("link", { name: /정원 테스트/ })).toBeInTheDocument();
  });

  it("lets a member RSVP from the event detail without a page reload", async () => {
    render(
      <MemoryRouter initialEntries={["/app/events/demo-event-worship-occurrence-0"]}>
        <Routes><Route path="/app/events/:occurrenceId" element={<EventDetailPage />} /></Routes>
      </MemoryRouter>,
    );
    expect(await screen.findByRole("heading", { name: "공동체 연합 기도회" })).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "참석" }));
    expect(await screen.findByRole("status")).toHaveTextContent("참석으로 저장했어요");
    expect(screen.getByRole("button", { name: /참석/ })).toHaveAttribute("aria-pressed", "true");
  });

  it("shows exact-scope, Seoul-time fields in the manager editor", async () => {
    render(
      <MemoryRouter initialEntries={["/manage/events/new"]}>
        <Routes><Route path="/manage/events/new" element={<EventEditorPage />} /></Routes>
      </MemoryRouter>,
    );
    expect(await screen.findByRole("heading", { name: "일정 만들기" })).toBeInTheDocument();
    expect(screen.getByRole("combobox", { name: /공개 범위/ })).toHaveValue("demo-church-org-19");
    expect(screen.getByText(/상·하위 조직으로 이어지지 않습니다/)).toBeInTheDocument();
    expect(screen.getByText("시작 · 한국 시간")).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole("button", { name: "일정 공개" })).toBeEnabled());
  });
});
