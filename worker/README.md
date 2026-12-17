# ClassTrack Cloudflare Worker (alternative backend)

This Worker replaces the Firebase Cloud Functions backend for sensitive operations:

- `POST /api/quiz/generate` â€” teacher-only Gemini question generation
- `POST /api/quiz/submit` â€” student quiz submission + server-side grading
- `POST /api/attendance/punch-in` â€” server-side punch-in validation/distance check
- `POST /api/attendance/close-expired` â€” manual protected trigger (optional)
- `scheduled` cron â€” closes expired sessions and creates absent records every minute

Firebase Auth and Firestore remain the source of truth. The Worker verifies
Firebase ID tokens and reads/writes Firestore through the Firestore REST API
using a service account stored in Cloudflare secrets.

## Secrets / variables (set later, do not commit)

```bash
wrangler secret put FIREBASE_PROJECT_ID
wrangler secret put FIREBASE_SERVICE_ACCOUNT_JSON
wrangler secret put GEMINI_API_KEY
# optional
wrangler secret put GEMINI_MODEL
wrangler secret put ALLOWED_ORIGINS
wrangler secret put CRON_SECRET
```

Required:
- `FIREBASE_PROJECT_ID` â€” Firebase project ID (used for token `aud/iss` checks and Firestore path).
- `FIREBASE_SERVICE_ACCOUNT_JSON` â€” full JSON of a Google service account with Firestore access.
- `GEMINI_API_KEY` â€” Gemini API key (server-side only).

Optional:
- `GEMINI_MODEL` â€” default `gemini-3.5-flash-lite` (override only if you intentionally use a different supported Gemini model).
- `ALLOWED_ORIGINS` â€” comma-separated browser origins for CORS (e.g. `https://app.example.com,https://admin.example.com`). Localhost (`localhost` / `127.0.0.1`) is allowed by default when unset.
- `CRON_SECRET` â€” protects manual `POST /api/attendance/close-expired` with `Authorization: Bearer <CRON_SECRET>`. If unset, manual endpoint is disabled (scheduled cron still runs).

`FIREBASE_SERVICE_ACCOUNT_JSON` must be the full JSON of a Google service
account with Firestore access (e.g. `roles/datastore.user`). Keep it in
Cloudflare secrets only.

## Local dev

```bash
cd worker
npm install
copy .dev.vars.example .dev.vars   # fill locally, never commit
npm run dev
```

## Notes

- No secrets in Flutter or git.
- The Worker verifies Firebase ID tokens (signature + issuer + audience + expiry).
- Role is checked from Firestore `users/{uid}.role`; client-provided role is ignored.
- Quiz answer keys are never returned to students.
- Punch-in distance is computed on the server from session coordinates/radius.
- GPS coordinates are still device-provided; see the main report for spoofing limits.
