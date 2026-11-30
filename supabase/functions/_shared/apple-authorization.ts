import type { SupabaseClient } from "@supabase/supabase-js";

const APPLE_ISSUER = "https://appleid.apple.com";
const APPLE_NATIVE_CLIENT_ID = "com.uichanlee.jaegun";
const PROVIDER_TIMEOUT_MS = 8_000;
const MAX_REFRESH_TOKEN_BYTES = 4_096;
const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder("utf-8", { fatal: true });

function decodeBase64Url(value: string) {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) throw new Error("invalid_base64url");
  const raw = atob(value.replaceAll("-", "+").replaceAll("_", "/"));
  return Uint8Array.from(raw, (character) => character.charCodeAt(0));
}

type AppleAuthorizationConfig = {
  clientSecret: string;
  key: CryptoKey;
};

function record(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function splitJwt(jwt: string) {
  const segments = jwt.split(".");
  if (segments.length !== 3) throw new Error("invalid_apple_jwt");
  const header: unknown = JSON.parse(textDecoder.decode(decodeBase64Url(segments[0])));
  const claims: unknown = JSON.parse(textDecoder.decode(decodeBase64Url(segments[1])));
  if (!record(header) || !record(claims)) throw new Error("invalid_apple_jwt");
  return {
    header,
    claims,
    signature: decodeBase64Url(segments[2]),
    signed: textEncoder.encode(`${segments[0]}.${segments[1]}`),
  };
}

function appleClientSecret(): string {
  const secret = Deno.env.get("APPLE_NATIVE_CLIENT_SECRET")?.trim() ?? "";
  const { header, claims, signature } = splitJwt(secret);
  const now = Math.floor(Date.now() / 1000);
  if (
    header.alg !== "ES256" || typeof header.kid !== "string" || !/^[A-Z0-9]{10}$/.test(header.kid) ||
    signature.length !== 64 || typeof claims.iss !== "string" || !/^[A-Z0-9]{10}$/.test(claims.iss) ||
    claims.aud !== APPLE_ISSUER || claims.sub !== APPLE_NATIVE_CLIENT_ID ||
    typeof claims.iat !== "number" || !Number.isSafeInteger(claims.iat) || claims.iat > now ||
    typeof claims.exp !== "number" || !Number.isSafeInteger(claims.exp) || claims.exp <= now ||
    claims.exp > now + 15_777_000
  ) throw new Error("invalid_apple_client_secret");
  return secret;
}

async function encryptionKey(): Promise<CryptoKey> {
  const key = decodeBase64Url(Deno.env.get("APPLE_REFRESH_TOKEN_ENCRYPTION_KEY")?.trim() ?? "");
  if (key.length !== 32) throw new Error("invalid_apple_token_encryption_key");
  return await crypto.subtle.importKey("raw", key, "AES-GCM", false, ["encrypt", "decrypt"]);
}

export async function appleAuthorizationConfig() {
  return { clientSecret: appleClientSecret(), key: await encryptionKey() };
}

function providerRequest(
  endpoint: "/auth/token" | "/auth/revoke",
  clientSecret: string,
  params: Record<string, string>,
): Promise<Response> {
  return fetch(`${APPLE_ISSUER}${endpoint}`, {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(PROVIDER_TIMEOUT_MS),
    body: new URLSearchParams({ ...params, client_id: APPLE_NATIVE_CLIENT_ID, client_secret: clientSecret }),
  });
}

async function verifyAppleSubject(identityToken: string): Promise<string> {
  const { header, claims, signature, signed } = splitJwt(identityToken);
  if (header.alg !== "RS256" || typeof header.kid !== "string") throw new Error("invalid_apple_id_token");

  const response = await fetch(`${APPLE_ISSUER}/auth/keys`, {
    redirect: "error",
    signal: AbortSignal.timeout(PROVIDER_TIMEOUT_MS),
  });
  if (!response.ok) throw new Error("apple_public_keys_unavailable");
  const jwks: unknown = await response.json();
  const match = record(jwks) && Array.isArray(jwks.keys) && jwks.keys.find((key: unknown) =>
    record(key) && key.kty === "RSA" && key.kid === header.kid && key.alg === "RS256" && key.use === "sig"
  );
  if (!record(match)) throw new Error("apple_public_key_not_found");
  const key = await crypto.subtle.importKey(
    "jwk", match as JsonWebKey, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"],
  );
  if (!await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, signature, signed)) {
    throw new Error("invalid_apple_id_token_signature");
  }

  const now = Math.floor(Date.now() / 1000);
  if (
    claims.iss !== APPLE_ISSUER || claims.aud !== APPLE_NATIVE_CLIENT_ID ||
    typeof claims.exp !== "number" || !Number.isSafeInteger(claims.exp) || claims.exp <= now ||
    typeof claims.iat !== "number" || !Number.isSafeInteger(claims.iat) || claims.iat > now ||
    typeof claims.sub !== "string" || !claims.sub || claims.sub.length > 256
  ) throw new Error("invalid_apple_id_token_claims");
  return claims.sub;
}

function tokenCipher(userId: string, iv: Uint8Array<ArrayBuffer>): AesGcmParams {
  return {
    name: "AES-GCM",
    iv,
    additionalData: textEncoder.encode(`jaegun:apple-refresh:${APPLE_NATIVE_CLIENT_ID}:${userId}`),
  };
}

export async function captureAppleAuthorization(
  code: string,
  userId: string,
  config: AppleAuthorizationConfig,
): Promise<{ subject: string; encryptedToken: string }> {
  const response = await providerRequest("/auth/token", config.clientSecret, {
    grant_type: "authorization_code", code,
  });
  if (!response.ok) throw new Error("apple_token_exchange_failed");
  const tokens: unknown = await response.json();
  if (!record(tokens) || typeof tokens.id_token !== "string" || tokens.id_token.length > 8192 ||
    typeof tokens.refresh_token !== "string" || !tokens.refresh_token ||
    tokens.refresh_token.length > MAX_REFRESH_TOKEN_BYTES || !/^[!-~]+$/.test(tokens.refresh_token)) {
    throw new Error("invalid_apple_token_response");
  }
  const subject = await verifyAppleSubject(tokens.id_token);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = new Uint8Array(await crypto.subtle.encrypt(
    tokenCipher(userId, iv), config.key, textEncoder.encode(tokens.refresh_token),
  ));
  const envelope = new Uint8Array(iv.length + encrypted.length);
  envelope.set(iv);
  envelope.set(encrypted, iv.length);
  const encryptedToken = btoa(String.fromCharCode(...envelope)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
  return { subject, encryptedToken };
}

export async function revokeStoredAppleAuthorization(client: SupabaseClient, userId: string): Promise<void> {
  const { data, error } = await client.rpc("service_read_apple_authorization_for_deletion", { p_user_id: userId });
  if (error) throw new Error("apple_authorization_unavailable");
  // Non-Apple users and accounts with no prior successful Apple capture do not
  // have a provider token we can revoke. This must not prevent their deletion.
  if (data === null) return;
  if (typeof data !== "string") throw new Error("invalid_apple_token_envelope");
  const envelope = decodeBase64Url(data);
  if (envelope.length < 29 || envelope.length > MAX_REFRESH_TOKEN_BYTES + 28) {
    throw new Error("invalid_apple_token_envelope");
  }
  const { clientSecret, key } = await appleAuthorizationConfig();
  const token = textDecoder.decode(await crypto.subtle.decrypt(
    tokenCipher(userId, envelope.subarray(0, 12)), key, envelope.subarray(12),
  ));
  const response = await providerRequest("/auth/revoke", clientSecret, { token, token_type_hint: "refresh_token" });
  // Apple returns HTTP 200 for both newly revoked and already invalid tokens.
  if (response.status !== 200) throw new Error("apple_token_revocation_failed");
}
