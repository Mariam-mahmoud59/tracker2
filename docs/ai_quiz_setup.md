# AI Quiz Generator — Server Setup

The AI quiz generator calls Google Gemini **only from the `generateQuizQuestions`
callable Cloud Function**. The Flutter app never sees an API key.

## 1. Choose the AI service

- **Service:** Google Gemini API (`generativelanguage.googleapis.com`)
- **Model:** `gemini-2.5-flash` (override with the optional `GEMINI_MODEL` env var)
- **Why:** structured JSON output support (`responseSchema`), a usable free tier, and a
  simple REST API that works from Node 22 without extra SDKs.

## 2. Billing / plan

`defineSecret` and outbound network calls from Cloud Functions require the
**Blaze (pay-as-you-go) plan** on the Firebase project. A Google Cloud Billing
account must be linked.

Gemini has a free tier for low volume, but billing may still be required by the
project. Check the current pricing and quotas in Google AI Studio / Google Cloud
before enabling it for a class.

## 3. Create the API key (do not commit it)

1. Open <https://aistudio.google.com/app/apikey>.
2. Create an API key for the same Google Cloud project (or a project with the
   Gemini API enabled).
3. Enable the **Generative Language API**:
   `https://console.cloud.google.com/apis/library/generativelanguage.googleapis.com`

Never place the key in Flutter, `firebase_options.dart`, `google-services.json`,
or any file under `lib/`.

## 4. Store the key in Secret Manager

```bash
firebase functions:secrets:set GEMINI_API_KEY
```

Paste the key when prompted. The function declares
`secrets: [geminiApiKey]`, so Cloud Functions injects it at runtime.

Verify:

```bash
firebase functions:secrets:access GEMINI_API_KEY
```

## 5. Optional configuration

```bash
# Change the model without editing code
firebase functions:config:set  # (legacy, not used here)
```

Set `GEMINI_MODEL` as an environment variable for the function if a different
model is required. The default is `gemini-2.5-flash`.

## 6. Deploy (not done automatically by this project)

```bash
cd functions
npm install
npm run build
cd ..
firebase deploy --only functions:generateQuizQuestions
```

The callable is created in the default region (`us-central1`) unless a region is
added. If you change the region, also change it in the client when creating the
`FirebaseFunctions` instance.

## 7. Firestore

No rule changes are required. The function writes usage/rate-limit documents to
`quiz_ai_usage/{uid}` with the Admin SDK, which bypasses security rules. Clients
have no rule granting access, so `quiz_ai_usage` stays server-only.

## 8. Runtime behaviour

- Only signed-in users whose `users/{uid}.role == 'teacher'` can generate.
- Requests are validated: topic length, question count (1–5), excluded questions.
- Generated JSON is validated on the server (count, 4 distinct options, one
  correct index) and again in the app repository.
- Limits: 8-second cooldown and 40 generations/day per teacher.
- Timeouts, quota errors, offline errors and invalid model output return clear
  error messages; the function retries once on invalid output.
- Generated questions are **never published automatically**. The teacher must
  review and press “Approve & Use Questions”, then start the session separately.
