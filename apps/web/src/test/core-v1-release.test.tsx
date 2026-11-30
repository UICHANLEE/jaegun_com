import { fireEvent, render, screen, within } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../App';
import { AppDataProvider } from '../data/AppDataProvider';
import { createDemoState } from '../data/seed';
import { CORE_V1, isDeferredV1Path } from '../releaseScope';

const forbidden = vi.hoisted(() => ({ faith: vi.fn(), records: vi.fn(), game: vi.fn(), live: vi.fn() }));
vi.mock('../pages/FaithPages', () => ({ FaithPage: forbidden.faith, FaithHomeWidget: forbidden.faith }));
vi.mock('../pages/LiveHomeBanner', () => ({ LiveHomeBanner: forbidden.live }));
vi.mock('../pages/GameWhisperPages', () => ({ GameWhisperLobbyPage: forbidden.game, GameWhisperRoomPage: forbidden.game }));
vi.mock('../data/scopedRecords', async importOriginal => ({ ...await importOriginal<object>(), scopesForRecordsActor: forbidden.records }));

function member(admin = false) {
  const seed = createDemoState();
  const viewer = {
    profile: { id: 'core-member', displayName: '핵심 회원', email: 'member@example.test', globalRole: admin ? 'platform_admin' : 'user' },
    membership: { id: 'core-membership', organizationId: 'org-19', userId: 'core-member', status: 'active', role: 'member', executiveOfficeCodes: [] },
  };
  window.localStorage.setItem('jaegun-community-demo-v4', JSON.stringify({ ...seed, viewer, consentGateOpen: true }));
}
function open(path: string) {
  return render(<MemoryRouter initialEntries={[path]}><AppDataProvider><App /></AppDataProvider></MemoryRouter>);
}
beforeEach(() => { localStorage.clear(); vi.clearAllMocks(); });

describe('shipping v1 scope (no feature override)', () => {
  it('keeps the core, legal and minimal self-service paths open with exact root matching', () => {
    expect(CORE_V1).toBe(true);
    for (const path of ['/app/home','/app/posts','/app/chats','/app/chats/channels/one','/app/events','/app/account','/app/privacy','/app/reports','/app/faith/withdraw','/legal/faith/2026-10-14','/manage/approvals','/manage/moderation','/manage/operations','/app/faithful']) expect(isDeferredV1Path(path)).toBe(false);
    for (const path of ['/bible','/app/ai','/app/faith','/app/faith/bible','/app/records/minutes','/app/records/finance','/app/meetings','/app/live','/app/organizations','/manage/organization','/manage/departments','/manage/minutes','/manage/ledger','/manage/whispers/one/two']) expect(isDeferredV1Path(path)).toBe(true);
  });
  it.each(['/app/ai','/app/faith','/app/records/minutes','/app/records/finance','/app/chats/whispers','/manage/whispers/game/room','/manage/organization'])('does not mount a deferred screen or its data hooks through %s', async path => {
    member(true); open(path);
    expect(await screen.findByRole('heading', { name: '다음 버전에서 만나요' })).toBeVisible();
    Object.values(forbidden).forEach(spy => expect(spy).not.toHaveBeenCalled());
    expect(screen.queryByRole('textbox')).not.toBeInTheDocument();
  });
  it('starts even administrators at the shared home, with exactly five destinations', async () => {
    member(true); const { container } = open('/');
    expect(await screen.findByRole('heading', { name: /^재건부평교회$/ })).toBeVisible();
    const nav = within(container.querySelector('.community-bottom-nav') as HTMLElement);
    expect(nav.getAllByRole('link').map(link => link.textContent?.trim())).toEqual(['홈','모임','게시판','채팅','내 정보']);
    expect(nav.getByRole('link', { name: '홈' })).toHaveAttribute('aria-current', 'page');
    expect(screen.queryByRole('heading', { name: '다음 버전에서 만나요' })).not.toBeInTheDocument();
    Object.values(forbidden).forEach(spy => expect(spy).not.toHaveBeenCalled());
  });
  it('does not overwrite old faith-only preferences or leave an empty home', async () => {
    member();
    const key = 'jaegun-home-widgets-v1:' + encodeURIComponent('demo:core-member:org-19');
    const saved = JSON.stringify({ version: 2, layout: ['faith'] }); localStorage.setItem(key, saved);
    open('/app/home');
    expect(await screen.findByRole('heading', { name: '교회 공지' })).toBeVisible();
    expect(screen.getByRole('heading', { name: '예배·일정' })).toBeVisible();
    expect(localStorage.getItem(key)).toBe(saved);
    expect(forbidden.faith).not.toHaveBeenCalled(); expect(forbidden.live).not.toHaveBeenCalled();
  });
  it('keeps the bulletin editable and restores focus when the editor closes', async () => {
    member();
    open('/app/home');
    const edit = await screen.findByRole('button', { name: '홈 편집' });
    fireEvent.click(edit);
    const editor = screen.getByRole('region', { name: '홈 구성' });
    fireEvent.click(within(editor).getByRole('button', { name: '교회 공지 숨기기' }));
    expect(screen.queryByRole('region', { name: '교회 공지' })).not.toBeInTheDocument();
    fireEvent.click(within(editor).getByRole('button', { name: '취소' }));
    expect(screen.getByRole('region', { name: '교회 공지' })).toBeVisible();
    expect(edit).toHaveFocus();
  });
  it('does not show advanced links in profile while retaining safety and deletion', async () => {
    member(true); open('/app/profile'); await screen.findByRole('heading', { name: '내 정보' });
    for (const link of screen.getAllByRole('link')) expect(isDeferredV1Path(link.getAttribute('href')?.split('?')[0] ?? '')).toBe(false);
    expect(screen.getByRole('link', { name: /계정 삭제/ })).toBeVisible();
    expect(screen.getByRole('link', { name: /내 신고·조치·이의신청/ })).toBeVisible();
    expect(forbidden.records).not.toHaveBeenCalled();
  });
  it('does not turn release simplification into manager access for ordinary members', async () => {
    member(); open('/manage/home');
    expect(await screen.findByRole('heading', { name: '내 정보' })).toBeVisible();
    expect(screen.queryByRole('link', { name: /가입 승인/ })).not.toBeInTheDocument();
  });
});
