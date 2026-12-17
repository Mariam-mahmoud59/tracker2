import type { Env } from './types';
import { errorResponse, json, resolveCorsOrigin, withCors, corsPreflight } from './lib/http';
import { handleGenerateQuiz, handlePunchIn, handleSubmitQuiz } from './handlers';
import { closeExpiredSessions, handleCloseExpired } from './scheduled';

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const origin = resolveCorsOrigin(request, env);
    if (request.method === 'OPTIONS') return corsPreflight(request, env);

    try {
      const url = new URL(request.url);
      const path = url.pathname;

      if (request.method === 'GET' && path === '/health') {
        return withCors(json({ ok: true, service: 'classtrack-worker' }), origin);
      }

      if (request.method === 'POST' && path === '/api/quiz/generate') {
        return withCors(await handleGenerateQuiz(request, env), origin);
      }
      if (request.method === 'POST' && path === '/api/quiz/submit') {
        return withCors(await handleSubmitQuiz(request, env), origin);
      }
      if (request.method === 'POST' && path === '/api/attendance/punch-in') {
        return withCors(await handlePunchIn(request, env), origin);
      }
      if (request.method === 'POST' && path === '/api/attendance/close-expired') {
        return withCors(await handleCloseExpired(request, env), origin);
      }

      return withCors(json({ error: { code: 'not-found', message: 'Not found.' } }, { status: 404 }), origin);
    } catch (err) {
      return errorResponse(err, origin);
    }
  },

  async scheduled(_event: ScheduledEvent, env: Env, ctx: ExecutionContext): Promise<void> {
    ctx.waitUntil(
      closeExpiredSessions(env)
        .then((result) => console.log('closeExpiredSessions result', result))
        .catch((err) => console.error('closeExpiredSessions failed', err)),
    );
  },
};
