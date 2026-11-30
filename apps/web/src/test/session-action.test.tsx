import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { beforeEach, expect, it, vi } from 'vitest';
const state = vi.hoisted(() => ({ viewer: {} as object | undefined, signOut: vi.fn() }));
vi.mock('../data/AppDataProvider', () => ({ useAppData: () => state }));
import { SessionAction } from '../components/SessionAction';
beforeEach(() => { state.viewer = {}; state.signOut.mockReset().mockResolvedValue(undefined); });
function mount() {
  render(<MemoryRouter initialEntries={['/app/more']}><Routes>
    <Route path="/app/more" element={<SessionAction />} />
    <Route path="/auth" element={<h1>로그인 화면</h1>} />
  </Routes></MemoryRouter>);
}
it('offers login when signed out', () => {
  state.viewer = undefined;
  mount();
  expect(screen.getByRole('link', { name: '로그인' })).toHaveAttribute('href', '/auth');
});
it('ends the session and replaces the current route with login', async () => {
  mount();
  fireEvent.click(screen.getByRole('button', { name: '로그아웃' }));
  expect(await screen.findByRole('heading', { name: '로그인 화면' })).toBeVisible();
  expect(state.signOut).toHaveBeenCalledTimes(1);
});
it('prevents duplicate requests while waiting', async () => {
  let finish!: () => void;
  state.signOut.mockImplementation(() => new Promise<void>(resolve => { finish = resolve; }));
  mount();
  const button = screen.getByRole('button', { name: '로그아웃' });
  fireEvent.click(button); fireEvent.click(button);
  expect(button).toBeDisabled();
  expect(state.signOut).toHaveBeenCalledTimes(1);
  finish();
  expect(await screen.findByRole('heading', { name: '로그인 화면' })).toBeVisible();
});
it('shows failure and permits retry without navigating', async () => {
  state.signOut.mockRejectedValueOnce(new Error('offline'));
  mount();
  fireEvent.click(screen.getByRole('button', { name: '로그아웃' }));
  expect(await screen.findByRole('alert')).toHaveTextContent('다시 시도');
  await waitFor(() => expect(screen.getByRole('button', { name: '로그아웃' })).toBeEnabled());
  fireEvent.click(screen.getByRole('button', { name: '로그아웃' }));
  expect(await screen.findByRole('heading', { name: '로그인 화면' })).toBeVisible();
});
