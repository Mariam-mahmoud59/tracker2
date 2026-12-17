import type { ApiErrorBody, Env } from '../types';

export class HttpError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export function json(data: unknown, init: ResponseInit = {}): Response {
  const headers = new Headers(init.headers);
  if (!headers.has('Content-Type')) headers.set('Content-Type', 'application/json; charset=utf-8');
  return new Response(JSON.stringify(data), { ...init, headers });
}

export function errorResponse(err: unknown, corsOrigin?: string | null): Response {
  const headers = new Headers({ 'Content-Type': 'application/json; charset=utf-8' });
  if (corsOrigin) {
    headers.set('Access-Control-Allow-Origin', corsOrigin);
    headers.set('Vary', 'Origin');
  }
  if (err instanceof HttpError) {
    const body: ApiErrorBody = { error: { code: err.code, message: err.message } };
    return new Response(JSON.stringify(body), { status: err.status, headers });
  }
  console.error('Unhandled worker error', err);
  const body: ApiErrorBody = { error: { code: 'internal', message: 'Internal server error.' } };
  return new Response(JSON.stringify(body), { status: 500, headers });
}

export function withCors(response: Response, origin: string | null): Response {
  if (!origin) return response;
  const headers = new Headers(response.headers);
  headers.set('Access-Control-Allow-Origin', origin);
  headers.set('Vary', 'Origin');
  return new Response(response.body, { status: response.status, headers });
}

export function corsPreflight(request: Request, env: Env): Response {
  const origin = resolveCorsOrigin(request, env);
  const headers = new Headers();
  if (origin) {
    headers.set('Access-Control-Allow-Origin', origin);
    headers.set('Vary', 'Origin');
  }
  headers.set('Access-Control-Allow-Methods', 'GET,POST,OPTIONS');
  headers.set('Access-Control-Allow-Headers', 'Authorization,Content-Type');
  headers.set('Access-Control-Max-Age', '86400');
  return new Response(null, { status: 204, headers });
}

export function resolveCorsOrigin(request: Request, env: Env): string | null {
  const origin = request.headers.get('Origin');
  if (!origin) return null;
  const allowed = (env.ALLOWED_ORIGINS ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

  if (allowed.includes('*')) return origin;
  if (allowed.includes(origin)) return origin;
  for (const entry of allowed) {
    if (entry.endsWith(':*')) {
      const prefix = entry.slice(0, -1);
      if (origin.startsWith(prefix)) return origin;
    }
  }

  // Safe default: allow localhost for local dev only when ALLOWED_ORIGINS is unset.
  if (allowed.length === 0) {
    try {
      const url = new URL(origin);
      if (url.hostname === 'localhost' || url.hostname === '127.0.0.1') return origin;
    } catch {
      return null;
    }
    return null;
  }
  return null;
}

export async function readJson<T>(request: Request): Promise<T> {
  try {
    return (await request.json()) as T;
  } catch {
    throw new HttpError(400, 'invalid-argument', 'Request body must be valid JSON.');
  }
}

export function requireBearer(request: Request): string {
  const header = request.headers.get('Authorization') ?? '';
  const match = header.match(/^Bearer\s+(.+)$/i);
  if (!match) {
    throw new HttpError(401, 'unauthenticated', 'Missing Authorization: Bearer <Firebase ID token>.');
  }
  return match[1].trim();
}
