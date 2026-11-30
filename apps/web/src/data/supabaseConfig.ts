export function normalizeSupabaseUrl(value: string | undefined) {
  const candidate = value?.trim();
  if (!candidate) return null;
  try {
    const parsed = new URL(candidate);
    const isLocalHttp = parsed.protocol === "http:"
      && (parsed.hostname === "localhost" || parsed.hostname === "127.0.0.1" || parsed.hostname === "[::1]");
    if ((parsed.protocol !== "https:" && !isLocalHttp) || parsed.href !== `${parsed.origin}/`) return null;
    return parsed.origin;
  } catch {
    return null;
  }
}

function decodeBase64UrlJson(value: string): Record<string, unknown> | null {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) return null;
  try {
    const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
    const padded = normalized + "=".repeat((4 - normalized.length % 4) % 4);
    const bytes = Uint8Array.from(atob(padded), (character) => character.charCodeAt(0));
    const decoded = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    return decoded && typeof decoded === "object" && !Array.isArray(decoded)
      ? decoded as Record<string, unknown>
      : null;
  } catch {
    return null;
  }
}

/** Client bundles may contain only publishable keys or legacy anon JWTs. */
export function normalizeSupabasePublicKey(value: string | undefined) {
  const candidate = value?.trim();
  if (!candidate || candidate.length > 8_192 || /\s/.test(candidate)) return null;
  if (/^sb_publishable_[A-Za-z0-9_-]{20,}$/.test(candidate)) return candidate;
  if (candidate.startsWith("sb_secret_")) return null;

  const parts = candidate.split(".");
  if (parts.length !== 3 || parts.some((part) => !part)) return null;
  const payload = decodeBase64UrlJson(parts[1]);
  return payload?.role === "anon" ? candidate : null;
}
