# Cloudflare Worker Proxy Setup (`proxy/`)

Using the Cloudflare Worker proxy removes `GEMINI_API_KEY` and `ELEVENLABS_API_KEY` from the Android APK completely. Only your Worker URL and a revocable random app token ship inside `app/env.json`.

---

## 1. Prerequisites
- A free [Cloudflare Workers](https://workers.cloudflare.com/) account
- Node.js 18+

---

## 2. Generate Your Proxy App Token

Run from the repository root:

```powershell
.\scripts\make_proxy_token.ps1
```

This generates a random 256-bit `PROXY_APP_TOKEN` and saves it cleanly into gitignored `.env`, `proxy/.dev.vars`, and `app/env.json` (never printed to console logs).

---

## 3. Deploy to Cloudflare (Free Plan)

```powershell
cd proxy
npm install
npx wrangler login

# Set upstream vendor keys + app token as encrypted Worker secrets
npx wrangler secret put GEMINI_API_KEY
npx wrangler secret put ELEVENLABS_API_KEY
npx wrangler secret put PROXY_APP_TOKEN

# Deploy the Worker
npx wrangler deploy
```

Note the printed URL (for example, `https://iky-proxy.<your-subdomain>.workers.dev`).

---

## 4. Build the Proxy Release APK (Zero Vendor Keys in APK)

1. Add `PROXY_URL=https://iky-proxy.<your-subdomain>.workers.dev` into your gitignored root `.env` (alongside `PROXY_APP_TOKEN`).
2. Regenerate `app/env.json`:
   ```powershell
   .\scripts\make_env_json.ps1
   ```
   When both `PROXY_URL` and `PROXY_APP_TOKEN` are set, `make_env_json.ps1` automatically strips `GEMINI_API_KEY` and `ELEVENLABS_API_KEY` (`""`) so zero vendor keys are compiled into the APK.
3. Build a developer release APK:
   ```powershell
   .\scripts\release.ps1 -Version 2.0.4 -BuildNumber 205 -Dev -SkipUpload
   ```

---

## 5. Local Testing (`wrangler dev`)

```powershell
cd proxy
npm install
npx wrangler dev
```
The Worker starts locally using `proxy/.dev.vars` so you can verify `GET /health`, `POST /gemini` (including SSE streaming), `POST /tts`, rate limits, model/voice allow-lists, and token authentication before deploying.

---

## 6. Rotating or Revoking Your App Token

- **Zero-downtime rotation**: Set `PROXY_APP_TOKEN` on Cloudflare to comma-separated `<new_token>,<old_token>` during rollout (`npx wrangler secret put PROXY_APP_TOKEN`), rebuild & distribute the updated APK with `.\scripts\make_proxy_token.ps1` + `.\scripts\release.ps1`, then update Cloudflare `PROXY_APP_TOKEN` to only `<new_token>` to revoke the old APK token.
- **Immediate revocation**: Run `npx wrangler secret put PROXY_APP_TOKEN` with a newly generated token to invalidate all prior APKs instantly.
