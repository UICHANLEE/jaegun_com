export const PURPOSES = ["sermon", "prayer", "theology", "meeting-minutes"] as const;
export type Purpose = typeof PURPOSES[number];
export type TransferNotice = { version: string; recipient: string; countries: string; purpose: string; items: string; retention: string; refusal: string; contact: string; termsUrl: string; billing: "paid" | "self-hosted"; model: string };
export type Limits = { rpm: number; userRpm: number; tpm: number; dailyRequests: number; dailyBudgetMicrousd: number; concurrency: number; maxInputTokens: number; maxOutputTokens: number; inputMicrousdPerMillion: number; outputMicrousdPerMillion: number };
export type Config = { provider: "gemini" | "selfhost"; endpoint?: string; processingRegion: "us-east-1" | "local-development"; key: string; model: string; limits: Limits; notice: TransferNotice; enabled: boolean };
export class AIError extends Error {
  public code: string;
  public status: number;
  constructor(code: string, status = 400) {
    super(code);
    this.code = code;
    this.status = status;
  }
}
export function parseConfig(get: (key: string) => string | undefined): Config {
  let notice: TransferNotice, limits: Limits;
  try { notice = JSON.parse(get("AI_TRANSFER_NOTICE_JSON") ?? "null"); limits = JSON.parse(get("AI_LIMITS_JSON") ?? "null"); } catch { throw new AIError("service_unavailable", 503); }
  const model = get("AI_MODEL") ?? "";
  const provider = get("AI_PROVIDER");
  if ((provider !== "gemini" && provider !== "selfhost") || !/^[a-zA-Z0-9._:/-]{1,100}$/.test(model) || (provider === "gemini" && !get("GEMINI_API_KEY")) || !notice || !limits) throw new AIError("service_unavailable", 503);
  for (const field of ["version", "recipient", "countries", "purpose", "items", "retention", "refusal", "contact", "termsUrl"] as const) {
    if (typeof notice[field] !== "string" || !notice[field].trim() || notice[field].length > 4000) throw new AIError("service_unavailable", 503);
  }
  if (notice.version.length > 80) throw new AIError("service_unavailable", 503);
  if (notice.model !== model || (provider === "gemini" && (notice.billing !== "paid" || notice.termsUrl !== "https://ai.google.dev/gemini-api/terms")) || (provider === "selfhost" && notice.billing !== "self-hosted")) throw new AIError("service_unavailable", 503);
  let endpoint: string | undefined;
  let processingRegion: Config["processingRegion"] = "us-east-1";
  if (provider === "selfhost") {
    let url: URL;
    try { url = new URL(get("AI_SELF_HOST_URL") ?? ""); } catch { throw new AIError("service_unavailable", 503); }
    const allowed = (get("AI_SELF_HOST_ALLOWED_HOSTS") ?? "").split(",").map(s => s.trim());
    const loopback = ["localhost", "127.0.0.1", "[::1]", "host.docker.internal"].includes(url.hostname);
    const local = get("AI_LOCAL_TRANSPORT") === "true" && loopback;
    if (!["http:", "https:"].includes(url.protocol) || (loopback && !local) || url.username || url.password || url.search || url.hash || url.pathname !== "/v1/chat/completions" || (!local && (url.protocol !== "https:" || !allowed.includes(url.hostname)))) throw new AIError("service_unavailable", 503);
    endpoint = url.href;
    if (local) processingRegion = "local-development";
  }
  for (const key of ["rpm", "userRpm", "tpm", "dailyRequests", "dailyBudgetMicrousd", "concurrency", "maxInputTokens", "maxOutputTokens", "inputMicrousdPerMillion", "outputMicrousdPerMillion"] as const) {
    if (!Number.isSafeInteger(limits[key]) || limits[key] <= 0) throw new AIError("service_unavailable", 503);
  }
  if (limits.maxInputTokens > 100000 || limits.maxOutputTokens > 16000 || limits.userRpm > 60 || limits.concurrency > 1000) throw new AIError("service_unavailable", 503);
  // An operator cannot silently treat the app's existing 14+ gate as Gemini's 18+ eligibility.
  // Enabling requires an actual provider agreement permitting this audience and paid data terms.
  const enabled = provider === "selfhost"
    ? get("AI_SELF_HOST_RIGHTS_CONFIRMED") === "true"
    : get("AI_PROVIDER_ELIGIBILITY_APPROVED") === "true" && Boolean(get("AI_PROVIDER_RIGHTS_REFERENCE")?.trim()) && get("AI_PAID_BILLING_CONFIRMED") === "true";
  return { provider, endpoint, processingRegion, key: provider === "gemini" ? get("GEMINI_API_KEY")! : get("AI_SELF_HOST_API_KEY") ?? "", model, limits, notice, enabled };
}
export async function noticeVersion(config: Config): Promise<string> {
  return `${config.notice.version}:${await sha256(JSON.stringify({ ...config.notice, processingRegion: config.processingRegion }))}`;
}
export async function sha256(value: string): Promise<string> {
  const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value)));
  return Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
}
export async function readPayload(request: Request): Promise<Record<string, unknown>> {
  if (!request.headers.get("content-type")?.startsWith("application/json") || !request.body) throw new AIError("invalid_request");
  const reader = request.body.getReader(); let size = 0; const chunks: Uint8Array[] = [];
  try { while (true) { const part = await reader.read(); if (part.done) break; size += part.value.byteLength; if (size > 26000) { await reader.cancel(); throw new AIError("input_too_large", 413); } chunks.push(part.value); } }
  finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size); let offset = 0; for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  try { const value = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes)); if (!value || Array.isArray(value) || typeof value !== "object") throw 0; return value; } catch { throw new AIError("invalid_request"); }
}
export type Actor = { userId: string; sessionId: string };
export type Gateway = {
 actor(): Promise<Actor>;
 reserve(actor: Actor, requestId: string, hash: string, version: string, tokens: number, cost: number): Promise<{ accepted: boolean; code?: string }>;
 transition(actor: Actor, requestId: string, state: string, tokens?: number, cost?: number): Promise<boolean>;
};
const SYSTEM = "You assist a Korean church with drafts only. Never claim authority or verified church facts. Never invent scripture quotations, meeting decisions, citations, money amounts or participant names. Mark unknown facts for human review. Distinguish theological traditions and advise pastoral review. Do not execute actions or request private data. Return only the requested editable draft in Korean.";
function cost(config: Config, input: number, output: number): number {
  return Math.max(1, Math.ceil(input * config.limits.inputMicrousdPerMillion / 1000000) + Math.ceil(output * config.limits.outputMicrousdPerMillion / 1000000));
}
export async function generate(payload: Record<string, unknown>, config: Config, gateway: Gateway, transport: typeof fetch = fetch, signal?: AbortSignal): Promise<Record<string, unknown>> {
  if (!config.enabled) throw new AIError("provider_eligibility_unavailable", 503);
  const keys = ["prompt", "purpose", "noticeVersion", "requestId"];
  if (Object.keys(payload).some(k => !keys.includes(k)) || keys.some(k => typeof payload[k] !== "string")) throw new AIError("invalid_request");
  const { prompt, purpose, requestId } = payload as { prompt: string; purpose: string; requestId: string };
  if (!prompt.trim() || Array.from(prompt).length > 6000 || !PURPOSES.includes(purpose as Purpose) || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(requestId)) throw new AIError("invalid_request");
  const version = await noticeVersion(config);
  if (payload.noticeVersion !== version) throw new AIError("notice_changed", 409);
  const actor = await gateway.actor();
  const userText = `Draft purpose: ${purpose}\n\n${prompt}`;
  // UTF-8 bytes are a conservative text-token ceiling, including instructions and framing.
  const inputCeiling = new TextEncoder().encode(SYSTEM + userText).length + 256;
  if (inputCeiling > config.limits.maxInputTokens) throw new AIError("input_token_limit", 413);
  const reservedTokens = inputCeiling + config.limits.maxOutputTokens;
  const reservedCost = cost(config, inputCeiling, config.limits.maxOutputTokens);
  const reservation = await gateway.reserve(actor, requestId, await sha256(JSON.stringify(payload)), version, reservedTokens, reservedCost);
  if (!reservation.accepted) throw new AIError(reservation.code ?? "quota_unavailable", reservation.code === "request_already_used" ? 409 : 429);
  let sent = false, settled = false;
  const transition = async (state: string, tokens = 0, charge = 0) => {
    if (!await gateway.transition(actor, requestId, state, tokens, charge)) throw new AIError("quota_unavailable", 503);
  };
  try {
    if (signal?.aborted) throw new AIError("cancelled", 499);
    await gateway.actor(); // live consent/session revalidation immediately before dispatch
    await transition("dispatched"); sent = true;
    const timeout = AbortSignal.timeout(40000);
    const combined = signal ? AbortSignal.any([signal, timeout]) : timeout;
    const gemini = config.provider === "gemini";
    const response = await transport(gemini ? `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(config.model)}:generateContent` : config.endpoint!, {
      method: "POST", redirect: "error", signal: combined,
      headers: { "Content-Type": "application/json", ...(gemini ? { "x-goog-api-key": config.key } : config.key ? { Authorization: `Bearer ${config.key}` } : {}) },
      body: JSON.stringify(gemini
        ? { systemInstruction: { parts: [{ text: SYSTEM }] }, contents: [{ role: "user", parts: [{ text: userText }] }], generationConfig: { candidateCount: 1, maxOutputTokens: config.limits.maxOutputTokens } }
        : { model: config.model, messages: [{ role: "system", content: SYSTEM }, { role: "user", content: userText }], stream: false, max_tokens: config.limits.maxOutputTokens }),
    });
    if (!response.ok) {
      // Definitive input/auth/rate-limit refusals did not generate content. Unknown 5xx/network outcomes remain charged conservatively.
      if ([400, 401, 403, 404, 429].includes(response.status)) { await transition("released"); settled = true; }
      await response.body?.cancel();
      throw new AIError(response.status === 429 ? "provider_rate_limit" : "provider_unavailable", 503);
    }
    const raw = await readProviderResponse(response);
    const candidate = raw.candidates?.[0];
    const answer = gemini
      ? candidate?.content?.parts?.filter((p: { text?: string; thought?: boolean }) => !p.thought && typeof p.text === "string").map((p: { text: string }) => p.text).join("\n").trim()
      : typeof raw.choices?.[0]?.message?.content === "string" ? raw.choices[0].message.content.trim() : "";
    const finish = gemini ? candidate?.finishReason : raw.choices?.[0]?.finish_reason === "stop" ? "STOP" : raw.choices?.[0]?.finish_reason === "length" ? "MAX_TOKENS" : "BLOCKED";
    const input = gemini ? raw.usageMetadata?.promptTokenCount : raw.usage?.prompt_tokens;
    const output = gemini ? (raw.usageMetadata?.candidatesTokenCount ?? 0) + (raw.usageMetadata?.thoughtsTokenCount ?? 0) : raw.usage?.completion_tokens;
    const validUsage = Number.isSafeInteger(input) && input >= 0 && Number.isSafeInteger(output) && output >= 0;
    // Never discount an unmetered success. Conservative reservation covers reasoning/output tokens.
    await transition("completed", validUsage ? input + output : reservedTokens, validUsage ? cost(config, input, output) : reservedCost); settled = true;
    if (!answer || finish !== "STOP") throw new AIError(finish === "MAX_TOKENS" ? "output_limit" : "content_blocked", 422);
    const current = await gateway.actor();
    if (current.userId !== actor.userId || current.sessionId !== actor.sessionId || signal?.aborted) throw new AIError("session_changed", 403);
    return { answer, requestId, createdAt: new Date().toISOString(), draftOnly: true, model: config.model };
  } catch (error) {
    if (!settled) { try { await transition(sent ? "uncertain" : "released"); } catch { /* lease reconciliation remains conservative, never call provider again */ } }
    if (error instanceof AIError) throw error;
    throw new AIError(signal?.aborted ? "cancelled" : "provider_outcome_unknown", signal?.aborted ? 499 : 503);
  }
}
// Bounded reads prevent malformed upstream payloads exhausting an Edge worker.
async function readProviderResponse(response: Response): Promise<any> {
  if (!response.body) throw new AIError("provider_unavailable", 503);
  const reader = response.body.getReader(); const parts: Uint8Array[] = []; let size = 0;
  try { while (true) { const item = await reader.read(); if (item.done) break; size += item.value.length; if (size > 256000) { await reader.cancel(); throw new AIError("provider_unavailable", 503); } parts.push(item.value); } }
  finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size); let offset = 0; for (const part of parts) { bytes.set(part, offset); offset += part.length; }
  return JSON.parse(new TextDecoder().decode(bytes));
}
