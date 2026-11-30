import { createClient } from "@supabase/supabase-js";
import { Capacitor } from "@capacitor/core";
import { parseNativeAuthCallbackUrl } from "../native/runtime";
import { normalizeSupabasePublicKey, normalizeSupabaseUrl } from "./supabaseConfig";

export interface SecureAuthStorageAdapter {
  getItem: (key: string) => string | null | Promise<string | null>;
  setItem: (key: string, value: string) => void | Promise<void>;
  removeItem: (key: string) => void | Promise<void>;
}

type NativeRuntimeGlobal = typeof globalThis & {
  Capacitor?: { isNativePlatform?: () => boolean };
  __JAEGUN_SECURE_AUTH_STORAGE__?: SecureAuthStorageAdapter;
};

const defaultNativeRuntimeDetector: Pick<NativeRuntimeGlobal, "Capacitor"> = {
  Capacitor: { isNativePlatform: () => Capacitor.isNativePlatform() },
};

export function isNativeAppRuntime(
  runtime: Pick<NativeRuntimeGlobal, "Capacitor"> = defaultNativeRuntimeDetector,
) {
  try {
    return runtime.Capacitor?.isNativePlatform?.() === true;
  } catch {
    // An indeterminate Capacitor bridge is not a trustworthy browser. Treat it
    // as native so sensitive client state stays memory-only and Supabase Auth
    // requires the Keychain-backed adapter before initialization.
    return true;
  }
}

/**
 * Native WebViews must not persist post drafts, chat reconciliation metadata,
 * governance drafts, or recovery markers in ordinary local/session storage.
 * The native shell can recover server-side operations after a restart; keeping
 * these values memory-only is safer than placing church/community data in an
 * unencrypted WebView store or device backup.
 */
export function canPersistSensitiveClientState(
  runtime: Pick<NativeRuntimeGlobal, "Capacitor"> = globalThis as NativeRuntimeGlobal,
) {
  return !isNativeAppRuntime(runtime);
}

export function isSecureAuthStorageAdapter(value: unknown): value is SecureAuthStorageAdapter {
  if (!value || typeof value !== "object") return false;
  const candidate = value as Partial<SecureAuthStorageAdapter>;
  return typeof candidate.getItem === "function"
    && typeof candidate.setItem === "function"
    && typeof candidate.removeItem === "function";
}

type BrowserAuthLocation = Pick<Location, "href">;
type BrowserAuthHistory = Pick<History, "state" | "replaceState">;

/**
 * Auth never exchanges callbacks during initialization. The application first
 * validates callback purpose (and social intent) before explicit exchange.
 * Preserve only exact email/social PKCE callbacks until that boundary runs; scrub
 * every other URL's auth/error material before the client initializes.
 */
export function sanitizeUntrustedBrowserAuthUrl(
  locationObject: BrowserAuthLocation,
  historyObject: BrowserAuthHistory,
) {
  let parsed: URL;
  try {
    parsed = new URL(locationObject.href);
  } catch {
    return false;
  }

  const trustedPkceCallback = parseNativeAuthCallbackUrl(locationObject.href) !== null;
  let changed = false;
  if (!trustedPkceCallback) {
    for (const parameter of [
      "code", "sb_flow_id", "social_intent", "access_token", "refresh_token", "id_token",
      "provider_token", "provider_refresh_token", "token", "token_hash",
      "error", "error_code", "error_description", "error_uri",
    ] as const) {
      if (parsed.searchParams.has(parameter)) {
        parsed.searchParams.delete(parameter);
        changed = true;
      }
    }
  }

  if (parsed.hash) {
    const fragment = new URLSearchParams(parsed.hash.slice(1));
    const carriesAuthMaterial = [
      "access_token",
      "refresh_token",
      "id_token",
      "provider_token",
      "provider_refresh_token",
      "error",
      "error_code",
      "error_uri",
      "code",
      "sb_flow_id",
      "social_intent",
      "token",
      "token_hash",
      "error_description",
    ].some((parameter) => fragment.has(parameter));
    if (carriesAuthMaterial) {
      parsed.hash = "";
      changed = true;
    }
  }

  if (changed) historyObject.replaceState(historyObject.state, "", parsed.href);
  return changed;
}

export const supabaseUrl = normalizeSupabaseUrl(import.meta.env.VITE_SUPABASE_URL);
export const supabasePublicKey = normalizeSupabasePublicKey(import.meta.env.VITE_SUPABASE_ANON_KEY);
const runtime = globalThis as NativeRuntimeGlobal;
const nativeRuntime = isNativeAppRuntime(runtime);
const nativeAuthStorage = isSecureAuthStorageAdapter(runtime.__JAEGUN_SECURE_AUTH_STORAGE__)
  ? runtime.__JAEGUN_SECURE_AUTH_STORAGE__
  : null;

if (!nativeRuntime && typeof window !== "undefined") {
  sanitizeUntrustedBrowserAuthUrl(window.location, window.history);
}

// A native shell must inject a Keychain/Keystore-backed adapter before Auth is
// initialized. Falling back to WebView localStorage would expose refresh tokens
// to device backups and other WebView attack surfaces, so native builds fail closed.
export const isSupabaseConfigured = Boolean(
  supabaseUrl
  && supabasePublicKey
  && (!nativeRuntime || nativeAuthStorage),
);

export const supabase = isSupabaseConfigured
  ? createClient(supabaseUrl!, supabasePublicKey!, {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        // Callback exchange belongs to the intent-bound application handler,
        // never to automatic session detection (including browser PKCE).
        detectSessionInUrl: false,
        // PKCE keeps the one-time verifier on the initiating device and avoids
        // placing a reusable access token in social OAuth callback URLs.
        // Native shells must replace the browser storage adapter with
        // Keychain/Keystore-backed storage before enabling persistent sessions.
        flowType: "pkce",
        // Social login and identity linking may overlap. The returned flow id
        // selects the exact Keychain-backed verifier slot for each callback.
        experimental: {
          appendPkceFlowIdToRedirects: true,
        },
        ...(nativeAuthStorage ? { storage: nativeAuthStorage } : {}),
      },
      realtime: {
        params: {
          eventsPerSecond: 10,
        },
      },
    })
  : null;
