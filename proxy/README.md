# Iky Cloudflare Worker Proxy

Holds `GEMINI_API_KEY` and `ELEVENLABS_API_KEY` server-side as Cloudflare Worker secrets so release APKs contain zero vendor API keys.

## Endpoints

- `GET /health` — unauthenticated health probe (`{ "ok": true }`)
- `GET /gemini/models` — proxies Gemini `ListModels` (requires `Authorization: Bearer <PROXY_APP_TOKEN>`)
- `POST /gemini` — proxies `generateContent` and `streamGenerateContent?alt=sse` for allow-listed Flash models
- `POST /tts` — proxies ElevenLabs TTS for allow-listed curated voices (`Alice`, `Lily`, `Sarah`)

## Security Controls

- Constant-time Bearer token validation (`PROXY_APP_TOKEN`, supports comma-separated active tokens for rotation)
- Per-minute rate limit (`RATE_LIMIT_PER_MINUTE`, default 30) and daily quota cap (`DAILY_QUOTA_LIMIT`, default 500)
- 256 KB request payload limit, 800-char TTS text limit, closed CORS (`403` on browser `Origin`/`OPTIONS`), and zero request-body logging

## Quick Commands

```powershell
cd proxy
npm install
npx wrangler login
npx wrangler secret put GEMINI_API_KEY
npx wrangler secret put ELEVENLABS_API_KEY
npx wrangler secret put PROXY_APP_TOKEN
npx wrangler deploy
```

See [../docs/proxy-setup.md](../docs/proxy-setup.md) for local dev testing, APK build integration, and token rotation.
