import { createClient } from "@supabase/supabase-js";
import { corsHeaders, isOriginAllowed, parseAllowedOrigins } from "../request-account-deletion/security.ts";

const encoder = new TextEncoder();
function base64url(data: Uint8Array) { return btoa(String.fromCharCode(...data)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_"); }
const encode = (value: unknown) => base64url(encoder.encode(JSON.stringify(value)));

Deno.serve(async (request) => {
  const origins = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
  const headers = corsHeaders(request.headers.get("origin"), origins);
  headers.set("Cache-Control", "no-store");
  headers.set("Access-Control-Allow-Headers", "authorization, x-client-info, apikey, content-type, x-region");
  headers.set("Content-Type", "application/json");
  const reply = (value: unknown, status = 200) => new Response(JSON.stringify(value), { status, headers });
  if (!isOriginAllowed(request.headers.get("origin"), origins)) return reply({ error: "origin_not_allowed" }, 403);
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.method !== "POST") return reply({ error: "method_not_allowed" }, 405);
  try {
    if (Number(request.headers.get("content-length") ?? 0) > 4096) return reply({ error: "invalid_request" }, 400);
    const raw = await request.text();
    if (raw.length > 4096) return reply({ error: "invalid_request" }, 400);
    const payload = JSON.parse(raw);
    const url = Deno.env.get("SUPABASE_URL")!;
    const auth = request.headers.get("authorization") ?? "";
    const options = { auth: { persistSession: false, autoRefreshToken: false }, global: { headers: { Authorization: auth } } };
    // The host module uses a distinct secret, never an end-user bearer or service key.
    if (payload.action === "host-check") {
      const secret = Deno.env.get("JITSI_HOST_CHECK_SECRET") ?? "";
      if (secret.length < 32 || auth !== `Bearer ${secret}`) return reply({ allowed: false }, 403);
      if (!/^jg-[a-f0-9]{64}$/.test(payload.room ?? "") || !/^[a-f0-9-]{36}$/i.test(payload.actorId ?? "")) return reply({ allowed: false }, 400);
      const service = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });
      const { data, error } = await service.rpc("service_meeting_host_check", { p_room: payload.room, p_actor: payload.actorId });
      return reply({ allowed: !error && data?.allowed === true, moderator: !error && data?.allowed === true && data?.moderator === true });
    }
    const client = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, options);
    const { data: user, error: authError } = await client.auth.getUser();
    if (authError || !user.user || user.user.is_anonymous) return reply({ error: "authentication_required" }, 401);
    if (payload.expectedActorId !== user.user.id) return reply({ error: "actor_changed" }, 403);
    const host = Deno.env.get("JITSI_PRIVATE_HOST") ?? "";
    const app = Deno.env.get("JITSI_APP_ID") ?? "";
    const secret = Deno.env.get("JITSI_APP_SECRET") ?? "";
    // Approval means the shipped guard is installed, JWT required for EVERY attendee,
    // no anonymous VirtualHost, token moderation, recording disabled, and policy approved.
    if (!/^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$/.test(host) || ["meet.jit.si", "8x8.vc"].includes(host) || !app || secret.length < 32 ||
      (Deno.env.get("JITSI_HOST_CHECK_SECRET") ?? "").length < 32 || Deno.env.get("JITSI_HOST_POLICY_APPROVED") !== "strict-membership-v2") {
      return reply({ error: "private_meeting_host_unavailable", message: "인증·권한 회수 정책이 승인된 전용 Jitsi 호스트가 아직 연결되지 않았습니다." }, 503);
    }
    const { data: grant, error } = await client.rpc("meeting_entry", { p_meeting_id: payload.meetingId, p_expected_actor_id: user.user.id });
    if (error || !grant || grant.actorId !== user.user.id) return reply({ error: "meeting_entry_denied" }, 403);
    const now = Math.floor(Date.now() / 1000);
    const expiry = Math.min(now + 60, Math.floor(Date.parse(grant.expiresAt) / 1000));
    const signing = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    const body = `${encode({ alg: "HS256", typ: "JWT" })}.${encode({ aud: app, iss: app, sub: host, room: grant.room,
      nbf: now - 5, iat: now, exp: expiry, context: { user: { id: user.user.id, name: user.user.user_metadata?.display_name ?? "회원", moderator: grant.moderator },
        features: { recording: false, livestreaming: false, transcription: false } } })}`;
    const jwt = `${body}.${base64url(new Uint8Array(await crypto.subtle.sign("HMAC", signing, encoder.encode(body))))}`;
    return reply({ host, room: grant.room, jwt, expiresAt: new Date(expiry * 1000).toISOString(), meetingExpiresAt: grant.expiresAt, moderator: grant.moderator });
  } catch { return reply({ error: "meeting_service_unavailable" }, 503); }
});
