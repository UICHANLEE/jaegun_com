import assert from "node:assert/strict";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  appleAuthorizationConfig,
  captureAppleAuthorization,
  revokeStoredAppleAuthorization,
} from "../_shared/apple-authorization.ts";

Deno.test("Apple code exchange verifies the signed native subject; revocation is bound to the same actor", async () => {
  const appId = "com.uichanlee.jaegun";
  const issuer = "https://appleid.apple.com";
  const now = Math.floor(Date.now() / 1000);
  const actor = "11111111-1111-4111-8111-111111111111";
  const token = "test-apple-refresh-token";
  const keyPair = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const jwk = await crypto.subtle.exportKey("jwk", keyPair.publicKey);
  const jwks = { keys: [{ ...jwk, kid: "test-key", alg: "RS256", use: "sig" }] };
  let signatureValid = true;
  let revokeStatus = 200;
  let revokeCount = 0;
  const fetchBefore = globalThis.fetch;
  const secretNames = ["APPLE_NATIVE_CLIENT_SECRET", "APPLE_REFRESH_TOKEN_ENCRYPTION_KEY"];
  const secretsBefore = secretNames.map((name) => Deno.env.get(name));
  const clientSecret = `${base64Url(JSON.stringify({ alg: "ES256", kid: "TESTKEY123" }))}.${
    base64Url(JSON.stringify({ iss: "TESTTEAM12", sub: appId, aud: issuer, iat: now, exp: now + 3600 }))
  }.${base64Url("0".repeat(64))}`;
  Deno.env.set(secretNames[0], clientSecret);
  Deno.env.set(secretNames[1], base64Url("0".repeat(32)));

  globalThis.fetch = async (input, init) => {
    const url = String(input);
    if (url === `${issuer}/auth/keys`) return Response.json(jwks);
    assert.ok(init?.body instanceof URLSearchParams);
    assert.equal(init.body.get("client_secret"), clientSecret);
    assert.equal(init.body.get("client_id"), appId);
    if (url === `${issuer}/auth/revoke`) {
      revokeCount++;
      assert.equal(init.body.get("token"), token);
      assert.equal(init.body.get("token_type_hint"), "refresh_token");
      return new Response(null, { status: revokeStatus });
    }
    assert.equal(url, `${issuer}/auth/token`);
    assert.equal(init.body.get("grant_type"), "authorization_code");
    assert.equal(init.body.get("code"), "one-time-code");
    const content = `${base64Url(JSON.stringify({ alg: "RS256", kid: "test-key" }))}.${
      base64Url(JSON.stringify({ iss: issuer, aud: appId, sub: "apple-identity", iat: now, exp: now + 3600 }))
    }`;
    const signature = new Uint8Array(await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5", keyPair.privateKey, new TextEncoder().encode(content),
    ));
    if (!signatureValid) signature[0] ^= 1;
    return Response.json({
      id_token: `${content}.${base64Url(String.fromCharCode(...signature))}`,
      refresh_token: token,
    });
  };
  try {
    const config = await appleAuthorizationConfig();
    const result = await captureAppleAuthorization("one-time-code", actor, config);
    assert.equal(result.subject, "apple-identity");
    assert.ok(!result.encryptedToken.includes(token));
    signatureValid = false;
    await assert.rejects(captureAppleAuthorization("one-time-code", actor, config), /invalid_apple_id_token_signature/);

    const worker = {
      rpc(name: string) {
        assert.equal(name, "service_read_apple_authorization_for_deletion");
        return Promise.resolve({ data: result.encryptedToken, error: null });
      },
    } as unknown as SupabaseClient;
    await assert.rejects(revokeStoredAppleAuthorization(worker, "other-actor"));
    assert.equal(revokeCount, 0);
    revokeStatus = 503;
    await assert.rejects(revokeStoredAppleAuthorization(worker, actor), /apple_token_revocation_failed/);
    revokeStatus = 200;
    await revokeStoredAppleAuthorization(worker, actor);
    assert.equal(revokeCount, 2);
    await revokeStoredAppleAuthorization({
      rpc: () => Promise.resolve({ data: null, error: null }),
    } as unknown as SupabaseClient, actor);
    assert.equal(revokeCount, 2);
  } finally {
    globalThis.fetch = fetchBefore;
    for (const [index, name] of secretNames.entries()) {
      const previous = secretsBefore[index];
      if (previous === undefined) Deno.env.delete(name);
      else Deno.env.set(name, previous);
    }
  }
});

function base64Url(input: string): string {
  return btoa(input).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}
