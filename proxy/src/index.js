/**
 * Iky Cloudflare Worker Proxy
 * Holds GEMINI_API_KEY, ELEVENLABS_API_KEY, and PROXY_APP_TOKEN as Worker secrets.
 * - Strict Bearer app-token auth (supports comma-separated tokens for rotation)
 * - Model & ElevenLabs voice allow-lists
 * - Request size limits, per-minute rate limit, and daily quota cap
 * - Closed CORS (mobile clients only) and zero request-body logging
 */

const ALLOWED_GEMINI_MODELS = new Set([
  'gemini-3.5-flash-lite',
  'gemini-3.5-flash',
  'gemini-3.1-flash-lite-preview',
  'gemini-3.1-flash-lite',
  'gemini-3.8-flash',
  'gemini-3.7-flash',
  'gemini-3.6-flash',
  'gemini-3-flash-preview',
  'gemini-2.5-flash-lite',
  'gemini-2.5-flash',
  'gemini-flash-lite-latest',
  'gemini-flash-latest',
]);

const ALLOWED_ELEVEN_VOICES = new Set([
  'Xb7hH8MSUJpSbSDYk0k2', // Alice
  'pFZP5JQG7iQjIQuC4Bku', // Lily
  'EXAVITQu4vr4xnSDxMaL', // Sarah
]);

const ALLOWED_ELEVEN_MODELS = new Set([
  'eleven_turbo_v2_5',
  'eleven_flash_v2_5',
]);

// Per-isolate fallback counters when RATE_LIMIT_KV is not bound
const memoryRateWindows = new Map();
const memoryDailyQuotas = new Map();

function jsonError(status, message) {
  return new Response(JSON.stringify({ error: message }), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

function timingSafeEqual(a, b) {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

function verifyBearerToken(authHeader, configuredTokens) {
  if (!authHeader || !configuredTokens) return null;
  const match = /^Bearer\s+(.+)$/i.exec(authHeader.trim());
  if (!match) return null;
  const provided = match[1].trim();
  if (!provided) return null;

  const candidates = configuredTokens
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

  for (const cand of candidates) {
    if (timingSafeEqual(provided, cand)) {
      return provided;
    }
  }
  return null;
}

async function hashToken(token) {
  const data = new TextEncoder().encode(token);
  const digest = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(digest))
    .slice(0, 8)
    .map((b) => b.toString(16).padLeft ? b : b.toString(16).padStart(2, '0'))
    .join('');
}

async function enforceLimits(tokenHash, env) {
  const perMinLimit = parseInt(env.RATE_LIMIT_PER_MINUTE || '30', 10);
  const dailyLimit = parseInt(env.DAILY_QUOTA_LIMIT || '500', 10);
  const now = Date.now();
  const minuteBucket = Math.floor(now / 60000);
  const dayBucket = new Date(now).toISOString().slice(0, 10);

  if (env.RATE_LIMIT_KV) {
    const minKey = `rl:${tokenHash}:${minuteBucket}`;
    const dayKey = `dq:${tokenHash}:${dayBucket}`;
    const minCount = parseInt((await env.RATE_LIMIT_KV.get(minKey)) || '0', 10) + 1;
    if (minCount > perMinLimit) {
      return { ok: false, status: 429, message: 'Rate limit exceeded' };
    }
    const dayCount = parseInt((await env.RATE_LIMIT_KV.get(dayKey)) || '0', 10) + 1;
    if (dayCount > dailyLimit) {
      return { ok: false, status: 429, message: 'Daily quota exceeded' };
    }
    await Promise.all([
      env.RATE_LIMIT_KV.put(minKey, String(minCount), { expirationTtl: 120 }),
      env.RATE_LIMIT_KV.put(dayKey, String(dayCount), { expirationTtl: 172800 }),
    ]);
    return { ok: true };
  }

  const minKey = `${tokenHash}:${minuteBucket}`;
  const minCount = (memoryRateWindows.get(minKey) || 0) + 1;
  memoryRateWindows.set(minKey, minCount);
  if (memoryRateWindows.size > 500) {
    const oldestKey = memoryRateWindows.keys().next().value;
    memoryRateWindows.delete(oldestKey);
  }
  if (minCount > perMinLimit) {
    return { ok: false, status: 429, message: 'Rate limit exceeded' };
  }

  const dayKey = `${tokenHash}:${dayBucket}`;
  const dayCount = (memoryDailyQuotas.get(dayKey) || 0) + 1;
  memoryDailyQuotas.set(dayKey, dayCount);
  if (dayCount > dailyLimit) {
    return { ok: false, status: 429, message: 'Daily quota exceeded' };
  }

  return { ok: true };
}

async function readBoundedJson(request, maxBytes) {
  const contentLength = parseInt(request.headers.get('Content-Length') || '0', 10);
  if (contentLength > maxBytes) {
    return { errorStatus: 413, error: 'Payload too large' };
  }
  const buf = await request.arrayBuffer();
  if (buf.byteLength > maxBytes) {
    return { errorStatus: 413, error: 'Payload too large' };
  }
  try {
    const text = new TextDecoder().decode(buf);
    return { data: JSON.parse(text) };
  } catch {
    return { errorStatus: 400, error: 'Malformed JSON body' };
  }
}

export default {
  async fetch(request, env) {
    // Reject browser CORS preflight explicitly (closed CORS policy)
    if (request.method === 'OPTIONS' || request.headers.has('Origin')) {
      return jsonError(403, 'Cross-origin requests are disabled');
    }

    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, '') || '/';

    if (request.method === 'GET' && path === '/health') {
      return new Response(JSON.stringify({ ok: true }), {
        status: 200,
        headers: { 'Content-Type': 'application/json; charset=utf-8' },
      });
    }

    const matchedToken = verifyBearerToken(
      request.headers.get('Authorization'),
      env.PROXY_APP_TOKEN || '',
    );
    if (!matchedToken) {
      return jsonError(401, 'Unauthorized');
    }

    const tokenHash = await hashToken(matchedToken);
    const limitRes = await enforceLimits(tokenHash, env);
    if (!limitRes.ok) {
      return jsonError(limitRes.status, limitRes.message);
    }

    const maxBytes = parseInt(env.MAX_BODY_BYTES || '262144', 10);

    // 1. Model list endpoint
    if (request.method === 'GET' && (path === '/gemini/models' || path === '/models')) {
      if (!env.GEMINI_API_KEY) {
        return jsonError(500, 'Gemini key not configured on proxy');
      }
      const upstream = await fetch(
        'https://generativelanguage.googleapis.com/v1beta/models',
        { headers: { 'x-goog-api-key': env.GEMINI_API_KEY } },
      );
      const body = await upstream.arrayBuffer();
      return new Response(body, {
        status: upstream.status,
        headers: {
          'Content-Type': upstream.headers.get('Content-Type') || 'application/json',
        },
      });
    }

    // 2. Gemini chat / streaming endpoint
    if (request.method === 'POST' && path === '/gemini') {
      if (!env.GEMINI_API_KEY) {
        return jsonError(500, 'Gemini key not configured on proxy');
      }
      const parsed = await readBoundedJson(request, maxBytes);
      if (parsed.errorStatus) {
        return jsonError(parsed.errorStatus, parsed.error);
      }

      const body = parsed.data || {};
      const model = String(body.model || url.searchParams.get('model') || '').trim();
      if (!ALLOWED_GEMINI_MODELS.has(model)) {
        return jsonError(400, 'Unsupported model');
      }
      const stream = body.stream === true || url.searchParams.get('stream') === 'true';
      const geminiPayload = body.payload && typeof body.payload === 'object' ? body.payload : body;

      const endpoint = stream
        ? `https://generativelanguage.googleapis.com/v1beta/models/${model}:streamGenerateContent?alt=sse`
        : `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`;

      const upstream = await fetch(endpoint, {
        method: 'POST',
        headers: {
          'x-goog-api-key': env.GEMINI_API_KEY,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(geminiPayload),
      });

      return new Response(upstream.body, {
        status: upstream.status,
        headers: {
          'Content-Type':
            upstream.headers.get('Content-Type') ||
            (stream ? 'text/event-stream; charset=utf-8' : 'application/json'),
          'Cache-Control': 'no-store',
        },
      });
    }

    // 3. ElevenLabs TTS endpoint
    if (request.method === 'POST' && path === '/tts') {
      if (!env.ELEVENLABS_API_KEY) {
        return jsonError(500, 'TTS key not configured on proxy');
      }
      const parsed = await readBoundedJson(request, maxBytes);
      if (parsed.errorStatus) {
        return jsonError(parsed.errorStatus, parsed.error);
      }

      const body = parsed.data || {};
      const voiceId = String(body.voiceId || body.voice_id || '').trim();
      const text = String(body.text || '').trim();
      const modelId = String(body.model_id || 'eleven_turbo_v2_5').trim();
      const outputFormat = String(body.output_format || 'mp3_44100_128').trim();

      if (!ALLOWED_ELEVEN_VOICES.has(voiceId)) {
        return jsonError(400, 'Voice not in allow-list');
      }
      if (!ALLOWED_ELEVEN_MODELS.has(modelId)) {
        return jsonError(400, 'TTS model not in allow-list');
      }
      if (!text || text.length > 800) {
        return jsonError(400, 'Text must be between 1 and 800 characters');
      }

      const upstream = await fetch(
        `https://api.elevenlabs.io/v1/text-to-speech/${voiceId}?output_format=${encodeURIComponent(outputFormat)}`,
        {
          method: 'POST',
          headers: {
            'xi-api-key': env.ELEVENLABS_API_KEY,
            Accept: 'audio/mpeg',
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            text,
            model_id: modelId,
            voice_settings: body.voice_settings || {
              stability: 0.45,
              similarity_boost: 0.8,
              style: 0.12,
              use_speaker_boost: true,
            },
          }),
        },
      );

      return new Response(upstream.body, {
        status: upstream.status,
        headers: {
          'Content-Type': upstream.headers.get('Content-Type') || 'audio/mpeg',
          'Cache-Control': 'no-store',
        },
      });
    }

    return jsonError(404, 'Not found');
  },
};
