import { AIError, generate, noticeVersion, parseConfig, readPayload, type Actor, type Gateway } from "./core.ts";
import { corsHeaders, isOriginAllowed, parseAllowedOrigins, parseBearerToken } from "../request-account-deletion/security.ts";

Deno.serve(async (request: Request): Promise<Response> => {
  const allowed = parseAllowedOrigins(Deno.env.get("ALLOWED_ORIGINS"));
  const origin = request.headers.get("origin");
  const headers = corsHeaders(origin, allowed);
  headers.set("Content-Type", "application/json; charset=utf-8");
  headers.set("Cache-Control", "no-store");
  headers.set("Access-Control-Allow-Headers", "authorization, x-client-info, apikey, content-type, x-region");
  const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), { status, headers });
  if (!isOriginAllowed(origin, allowed)) return json({ error: "origin_not_allowed" }, 403);
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    let token: string;
    try { token = parseBearerToken(request.headers.get("authorization")); } catch { throw new AIError("authentication_required", 401); }
    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const anon = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!url || !anon || !service || anon === service) throw new AIError("service_unavailable", 503);
    const rpc = async (name: string, body: Record<string, unknown>, privileged = false): Promise<any> => {
      const response = await fetch(`${url}/rest/v1/rpc/${name}`, { method: "POST", headers: { apikey: privileged ? service : anon, Authorization: `Bearer ${privileged ? service : token}`, "Content-Type": "application/json" }, body: JSON.stringify(body), signal: AbortSignal.timeout(10000) });
      if (!response.ok) { await response.body?.cancel(); throw new AIError(privileged ? "quota_unavailable" : "actor_or_consent_required", privileged ? 503 : 403); }
      return await response.json();
    };
    const config = parseConfig(key => Deno.env.get(key));
    const gateway: Gateway = {
      async actor() {
        const user = await fetch(`${url}/auth/v1/user`, { headers: { apikey: anon, Authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(10000) });
        if (!user.ok) { await user.body?.cancel(); throw new AIError("authentication_required", 401); }
        const identity = await user.json();
        if (!identity.id || identity.is_anonymous) throw new AIError("authentication_required", 401);
        const actor = await rpc("get_ai_actor", {});
        if (actor.userId !== identity.id || !actor.sessionId) throw new AIError("authentication_required", 401);
        return actor as Actor;
      },
      async reserve(actor, requestId, hash, version, tokens, cost) {
        return await rpc("service_reserve_ai", { p_user: actor.userId, p_session: actor.sessionId, p_request: requestId, p_hash: hash, p_notice: version, p_model: config.model, p_tokens: tokens, p_cost: cost, p_limits: config.limits, p_provider: config.provider }, true);
      },
      async transition(actor, requestId, state, tokens = 0, cost = 0) {
        return await rpc("service_transition_ai", { p_user: actor.userId, p_session: actor.sessionId, p_request: requestId, p_state: state, p_tokens: tokens, p_cost: cost }, true);
      },
    };
    const payload = await readPayload(request);
    if (payload.action === "notice" && Object.keys(payload).length === 1) {
      await gateway.actor();
      return json({ ...config.notice, version: await noticeVersion(config), enabled: config.enabled, provider: config.provider, processingRegion: config.processingRegion, dailyUserLimit: 10 });
    }
    return json(await generate(payload, config, gateway, fetch, request.signal));
  } catch (error) {
    // Do not log prompts, provider bodies, credentials, tokens, or responses.
    return json({ error: error instanceof AIError ? error.code : "service_unavailable" }, error instanceof AIError ? error.status : 503);
  }
});
