import type { Env } from '../types';
import { HttpError } from './http';

interface JwtHeader { alg?: string; kid?: string; typ?: string }
interface FirebaseClaims {
  iss?: string;
  aud?: string;
  auth_time?: number;
  user_id?: string;
  sub?: string;
  iat?: number;
  exp?: number;
  email?: string;
  firebase?: { sign_in_provider?: string };
}

const JWKS_URL = 'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
let jwksCache: { keys: JsonWebKey[]; expiresAt: number } | null = null;

function base64UrlDecode(input: string): Uint8Array {
  const padded = input.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(input.length / 4) * 4, '=');
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function decodePart<T>(part: string): T {
  try {
    return JSON.parse(new TextDecoder().decode(base64UrlDecode(part))) as T;
  } catch {
    throw new HttpError(401, 'unauthenticated', 'Malformed Firebase ID token.');
  }
}

async function getJwks(): Promise<JsonWebKey[]> {
  const now = Date.now();
  if (jwksCache && jwksCache.expiresAt > now) return jwksCache.keys;
  const res = await fetch(JWKS_URL, { cf: { cacheTtl: 3600, cacheEverything: true } as any });
  if (!res.ok) throw new HttpError(503, 'unavailable', 'Could not verify Firebase token (JWKS unavailable).');
  const body = (await res.json()) as { keys?: JsonWebKey[] };
  const keys = body.keys ?? [];
  const cacheControl = res.headers.get('Cache-Control') ?? '';
  const maxAgeMatch = cacheControl.match(/max-age=(\d+)/);
  const maxAgeMs = maxAgeMatch ? Number(maxAgeMatch[1]) * 1000 : 3600_000;
  jwksCache = { keys, expiresAt: now + Math.min(maxAgeMs, 3600_000) };
  return keys;
}

async function verifySignature(token: string, header: JwtHeader): Promise<boolean> {
  if (header.alg !== 'RS256' || !header.kid) return false;
  const keys = await getJwks();
  const jwk = keys.find((k: any) => k.kid === header.kid);
  if (!jwk) {
    // key rotation: refresh once
    jwksCache = null;
    const refreshed = await getJwks();
    const retry = refreshed.find((k: any) => k.kid === header.kid);
    if (!retry) return false;
    return verifyWithKey(token, retry);
  }
  return verifyWithKey(token, jwk);
}

async function verifyWithKey(token: string, jwk: JsonWebKey): Promise<boolean> {
  const [h, p, s] = token.split('.');
  if (!h || !p || !s) return false;
  const key = await crypto.subtle.importKey(
    'jwk',
    jwk,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['verify'],
  );
  const data = new TextEncoder().encode(`${h}.${p}`);
  const sig = base64UrlDecode(s);
  // TS lib.dom typing differs from Workers runtime for BufferSource; runtime accepts Uint8Array.
  return crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, sig as unknown as BufferSource, data as unknown as BufferSource);
}

export async function verifyFirebaseIdToken(token: string, env: Env): Promise<FirebaseClaims> {
  const parts = token.split('.');
  if (parts.length !== 3) throw new HttpError(401, 'unauthenticated', 'Malformed Firebase ID token.');
  const header = decodePart<JwtHeader>(parts[0]);
  const claims = decodePart<FirebaseClaims>(parts[1]);

  const projectId = env.FIREBASE_PROJECT_ID;
  if (!projectId) throw new HttpError(500, 'internal', 'Server auth is not configured.');

  const now = Math.floor(Date.now() / 1000);
  if (claims.aud !== projectId) throw new HttpError(401, 'unauthenticated', 'Invalid Firebase token audience.');
  if (claims.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new HttpError(401, 'unauthenticated', 'Invalid Firebase token issuer.');
  }
  if (!claims.sub || typeof claims.sub !== 'string' || claims.sub.length === 0 || claims.sub.length > 128) {
    throw new HttpError(401, 'unauthenticated', 'Invalid Firebase token subject.');
  }
  if (!claims.exp || claims.exp <= now) throw new HttpError(401, 'unauthenticated', 'Firebase token has expired.');
  if (!claims.iat || claims.iat > now + 300) throw new HttpError(401, 'unauthenticated', 'Invalid Firebase token issue time.');
  if (claims.auth_time && claims.auth_time > now + 300) {
    throw new HttpError(401, 'unauthenticated', 'Invalid Firebase token auth time.');
  }

  const ok = await verifySignature(token, header);
  if (!ok) throw new HttpError(401, 'unauthenticated', 'Firebase token signature is invalid.');

  return claims;
}
