import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { expect, it, vi } from 'vitest';
import type { AppDataContextValue } from '../data/AppDataProvider';
const state = vi.hoisted(() => ({ value: {} as AppDataContextValue }));
vi.mock('../data/AppDataProvider', () => ({ useAppData: () => state.value }));
// Selecting no advanced office must never initiate its option discovery.
const discovery = vi.hoisted(() => vi.fn());
vi.mock('../pages/SignupScopedOfficePicker', () => ({ SignupScopedOfficePicker: discovery }));
import { OnboardingPage } from '../pages/AuthPages';
it('allows a live-mode ordinary membership request without deferred office discovery', async () => {
  const requestMembership = vi.fn().mockResolvedValue(undefined);
  state.value = {
    viewer: { profile: { id: 'actor', displayName: '가입 회원', email: 'member@example.test', globalRole: 'user' }, signupOrganizationId: 'church-a' },
    organizations: [{ id: 'church-a', name: '재건교회', presbytery: '서울노회', status: 'active' }],
    mode: 'supabase', serviceYear: 2026, requestMembership,
    updateOwnDisplayName: vi.fn(), signOut: vi.fn(),
  } as unknown as AppDataContextValue;
  render(<MemoryRouter><OnboardingPage /></MemoryRouter>);
  const submit = screen.getByRole('button', { name: /가입 승인 요청/ });
  expect(submit).toBeEnabled(); expect(discovery).not.toHaveBeenCalled();
  fireEvent.click(submit);
  await waitFor(() => expect(requestMembership).toHaveBeenCalledOnce());
  expect(requestMembership.mock.calls[0][0]).toMatchObject({ organizationId: 'church-a', requestedRole: 'member', officeRequests: [] });
  expect(requestMembership.mock.calls[0][0].clientRequestId).toMatch(/^[0-9a-f-]{36}$/);
});
