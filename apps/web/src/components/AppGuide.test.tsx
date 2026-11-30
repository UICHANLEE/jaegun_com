import { fireEvent, render, screen } from "@testing-library/react";
import { Link, MemoryRouter, useLocation } from "react-router-dom";
import { describe, expect, it } from "vitest";
import { AppGuide } from "./AppGuide";

describe("app guide", () => {
  function Path() { return <span data-testid="path">{useLocation().pathname}</span>; }
  it("starts, moves through the guide, and closes without an AI service", () => {
    render(<MemoryRouter initialEntries={["/app/home"]}><AppGuide showNotice /><Path /></MemoryRouter>);
    fireEvent.click(screen.getByRole("button", { name: "안내 시작" }));
    expect(screen.getByText("교회 공지")).toBeVisible();
    fireEvent.click(screen.getByRole("button", { name: "다음" }));
    expect(screen.getByText("달력의 화살표")).toBeVisible();
    expect(screen.getByTestId("path")).toHaveTextContent("/app/events");
    fireEvent.click(screen.getByRole("button", { name: "다음" }));
    fireEvent.click(screen.getByRole("button", { name: "다음" }));
    fireEvent.change(screen.getByLabelText("검색어 연습"), { target: { value: "모임" } });
    fireEvent.click(screen.getByRole("button", { name: "연습하기" }));
    expect(screen.getByRole("status")).toHaveTextContent("저장되거나 전송되지");
    fireEvent.click(screen.getByRole("button", { name: "안내 종료" }));
    expect(screen.queryByRole("region", { name: "앱 이용 안내 에이전트" })).not.toBeInTheDocument();
  });

  it("leaves the selected destination open when the user follows a link during the guide", () => {
    render(<MemoryRouter initialEntries={["/app/home"]}>
      <AppGuide showNotice />
      <Link to="/app/events/example-occurrence">모임 상세 열기</Link>
      <Path />
    </MemoryRouter>);
    fireEvent.click(screen.getByRole("button", { name: "안내 시작" }));
    fireEvent.click(screen.getByRole("button", { name: "다음" }));
    expect(screen.getByText("달력의 화살표")).toBeVisible();
    fireEvent.click(screen.getByRole("link", { name: "모임 상세 열기" }));
    expect(screen.getByTestId("path")).toHaveTextContent("/app/events/example-occurrence");
    expect(screen.queryByRole("region", { name: "앱 이용 안내 에이전트" })).not.toBeInTheDocument();
  });
});
