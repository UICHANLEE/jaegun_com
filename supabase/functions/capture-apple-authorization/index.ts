import { createClient } from "@supabase/supabase-js";

import { appleAuthorizationConfig, captureAppleAuthorization } from "../_shared/apple-authorization.ts";
import { parseBearerToken } from "../request-account-deletion/security.ts";

const noSession = { auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false } };
const maxBodyBytes = 4096;
const headers = { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" };

async function readCode(request: Request): Promise<string> {
  if (request.headers.get("content-type")?.split(";", 1)[0].trim().toLowerCase() !== "application/json" ||
    request.headers.has("content-encoding") || !request.body) throw new Error("invalid_request");
  const reader = request.body.getReader();
  const buffer = new Uint8Array(maxBodyBytes);
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (size + value.byteLength > buffer.length) {
        await reader.cancel().catch(() => undefined);
        throw new Error("invalid_request");
      }
      buffer.set(value, size);
      size += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
  const value: unknown = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(buffer.subarray(0, size)));
  if (typeof value !== "object" || value === null || Array.isArray(value) ||
    !("authorization_code" in value) || Object.keys(value).length !== 1 ||
    typeof value.authorization_code !== "string" || !/^[!-~]{1,2048}$/.test(value.authorization_code)) {
    throw new Error("invalid_request");
  }
  return value.authorization_code;
}

Deno.serve(async (request) => {
  if (request.headers.has("origin")) return new Response(null, { status: 403, headers });
  if (request.method !== "GET" && request.method !== "POST") {
    return new Response(null, { status: 405, headers: { ...headers, Allow: "GET, POST" } });
  }

  const url = Deno.env.get("SUPABASE_URL")?.trim();
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")?.trim();
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")?.trim();
  if (!url || !anonKey || !serviceKey || anonKey === serviceKey) {
    return Response.json({ ready: false }, { status: 503, headers });
  }
  const service = createClient(url, serviceKey, noSession);

  if (request.method === "GET") {
    try {
      await appleAuthorizationConfig();
      const { data, error } = await service.rpc("service_apple_authorization_ready");
      if (!error && data === true) return Response.json({ ready: true }, { headers });
    } catch {
      // Readiness is deliberately boolean; never report secrets or provider errors.
    }
    return Response.json({ ready: false }, { status: 503, headers });
  }

  let token: string;
  try {
    token = parseBearerToken(request.headers.get("authorization"));
  } catch {
    return new Response(null, { status: 401, headers });
  }
  let actorId: string;
  try {
    const { data, error } = await createClient(url, anonKey, noSession).auth.getUser(token);
    if (error || !data.user || data.user.is_anonymous || !data.user.identities?.some(({ provider }) => provider === "apple")) {
      return new Response(null, { status: 401, headers });
    }
    actorId = data.user.id;
  } catch {
    return new Response(null, { status: 401, headers });
  }

  let code: string;
  try {
    code = await readCode(request);
  } catch {
    return new Response(null, { status: 400, headers });
  }

  let captureId: string | undefined;
  try {
    const config = await appleAuthorizationConfig();
    const { data, error } = await service.rpc("service_begin_apple_authorization_capture", { p_user_id: actorId });
    if (error || typeof data !== "string") return new Response(null, { status: 503, headers });
    captureId = data;
    const { subject, encryptedToken } = await captureAppleAuthorization(code, actorId, config);
    const finished = await service.rpc("service_finish_apple_authorization_capture", {
      p_user_id: actorId,
      p_capture_id: captureId,
      p_apple_subject: subject,
      p_encrypted_refresh_token: encryptedToken,
    });
    if (finished.error || finished.data !== true) throw new Error("apple_authorization_not_stored");
    return new Response(null, { status: 204, headers });
  } catch {
    if (captureId) {
      try {
        await service.rpc("service_finish_apple_authorization_capture", {
          p_user_id: actorId,
          p_capture_id: captureId,
          p_apple_subject: null,
          p_encrypted_refresh_token: null,
        });
      } catch {
        // A failed release expires; never remove a previously stored token.
      }
    }
    return new Response(null, { status: 503, headers });
  }
});
