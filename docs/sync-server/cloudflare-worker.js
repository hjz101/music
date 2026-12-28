/**
 * Xinran Music — Self-Hosted CRDT Incremental Cloud Sync & Live Playback Handoff Server
 * Deploy free on Cloudflare Workers in 2 minutes:
 *   1. wrangler kv namespace create XINRAN_SYNC_KV
 *   2. Bind KV namespace as `XINRAN_SYNC_KV` in wrangler.toml / Dashboard
 *   3. wrangler secret put SYNC_TOKEN   (generate a random 32+ char token)
 *   4. wrangler deploy
 *
 * Endpoints (all require `Authorization: Bearer <SYNC_TOKEN>`):
 *   GET/PUT /v1/sync/state     — CRDT state snapshot (JSON or AES-256-GCM binary, max 4 MB)
 *   GET/PUT /v1/sync/playback  — Live playback handoff state (JSON or AES-256-GCM binary, max 64 KB)
 *   GET     /v1/health         — Unauthenticated health probe
 */

const ROUTES = {
  "/v1/sync/state": { kvKey: "xinran:crdt:state:v1", maxBytes: 4 * 1024 * 1024 },
  "/v1/sync/playback": { kvKey: "xinran:crdt:playback:v1", maxBytes: 64 * 1024 },
};

function corsHeaders(request, env) {
  const configured = typeof env.ALLOWED_ORIGIN === "string" ? env.ALLOWED_ORIGIN.trim() : "";
  const origin = configured || "*";
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Methods": "GET, PUT, OPTIONS",
    "Access-Control-Allow-Headers": "Authorization, Content-Type, Accept",
    "Access-Control-Max-Age": "86400",
    ...(configured ? { "Vary": "Origin" } : {}),
  };
}

function jsonResponse(body, status, headers) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", ...headers },
  });
}

function timingSafeEqual(a, b) {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.byteLength !== bb.byteLength) return false;
  let diff = 0;
  for (let i = 0; i < ab.byteLength; i++) diff |= ab[i] ^ bb[i];
  return diff === 0;
}

function isAuthorized(request, env) {
  const expected = typeof env.SYNC_TOKEN === "string" ? env.SYNC_TOKEN.trim() : "";
  if (!expected) return false;
  const auth = request.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return false;
  return timingSafeEqual(auth.slice(7).trim(), expected);
}

export default {
  async fetch(request, env) {
    const cors = corsHeaders(request, env);
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: cors });
    }

    const { pathname } = new URL(request.url);
    if (pathname === "/v1/health" && request.method === "GET") {
      return jsonResponse({ ok: true, service: "xinran-crdt-sync", version: 1 }, 200, cors);
    }

    const route = ROUTES[pathname];
    if (!route) {
      return jsonResponse({ error: "not_found" }, 404, cors);
    }
    if (!env.XINRAN_SYNC_KV || !env.SYNC_TOKEN) {
      return jsonResponse({ error: "server_misconfigured" }, 503, cors);
    }
    if (!isAuthorized(request, env)) {
      return jsonResponse({ error: "unauthorized" }, 401, cors);
    }

    if (request.method === "GET") {
      const { value, metadata } = await env.XINRAN_SYNC_KV.getWithMetadata(route.kvKey, {
        type: "arrayBuffer",
      });
      if (!value) {
        return jsonResponse({ error: "not_found" }, 404, cors);
      }
      const contentType = metadata?.contentType || "application/json; charset=utf-8";
      return new Response(value, {
        status: 200,
        headers: {
          ...cors,
          "Content-Type": contentType,
          "Cache-Control": "no-store",
          ...(metadata?.updatedAt ? { "X-Xinran-Updated-At": metadata.updatedAt } : {}),
        },
      });
    }

    if (request.method === "PUT") {
      const declaredLen = Number(request.headers.get("Content-Length") || "0");
      if (Number.isFinite(declaredLen) && declaredLen > route.maxBytes) {
        return jsonResponse({ error: "payload_too_large", maxBytes: route.maxBytes }, 413, cors);
      }
      const payload = await request.arrayBuffer();
      if (payload.byteLength === 0) {
        return jsonResponse({ error: "empty_payload" }, 400, cors);
      }
      if (payload.byteLength > route.maxBytes) {
        return jsonResponse({ error: "payload_too_large", maxBytes: route.maxBytes }, 413, cors);
      }
      const rawCT = request.headers.get("Content-Type") || "application/json; charset=utf-8";
      const contentType = rawCT.includes("octet-stream")
        ? "application/octet-stream"
        : "application/json; charset=utf-8";
      const updatedAt = new Date().toISOString();

      await env.XINRAN_SYNC_KV.put(route.kvKey, payload, {
        metadata: { contentType, updatedAt, bytes: payload.byteLength },
      });
      return jsonResponse({ ok: true, bytes: payload.byteLength, updatedAt }, 200, cors);
    }

    return jsonResponse({ error: "method_not_allowed" }, 405, cors);
  },
};
