// Product scope only; backend authorization remains authoritative.
export const CORE_V1 = true;
const DEFERRED_ROOTS = [
  '/bible', '/app/ai', '/app/faith', '/app/organizations', '/app/records',
  '/app/meetings', '/app/live', '/app/chats/whispers',
  '/manage/organization', '/manage/departments', '/manage/minutes',
  '/manage/ledger', '/manage/whispers',
] as const;
export function isDeferredV1Path(path: string): boolean {
  // Withdrawal remains available even when membership or core consent expires.
  if (path === '/app/faith/withdraw') return false;
  return CORE_V1 && DEFERRED_ROOTS.some(root => path === root || path.startsWith(`${root}/`));
}
