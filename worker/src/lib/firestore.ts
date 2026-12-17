import type { Env } from '../types';
import { HttpError } from './http';

type FirestoreValue =
  | { nullValue: null }
  | { booleanValue: boolean }
  | { integerValue: string }
  | { doubleValue: number }
  | { stringValue: string }
  | { timestampValue: string }
  | { arrayValue: { values?: FirestoreValue[] } }
  | { mapValue: { fields?: Record<string, FirestoreValue> } };

type FirestoreFields = Record<string, FirestoreValue>;

interface ServiceAccount {
  client_email: string;
  private_key: string;
  token_uri?: string;
  project_id?: string;
}

let accessTokenCache: { token: string; expiresAt: number } | null = null;
let serviceAccountCache: ServiceAccount | null = null;

function getServiceAccount(env: Env): ServiceAccount {
  if (serviceAccountCache) return serviceAccountCache;
  const raw = env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (!raw) throw new HttpError(500, 'internal', 'Server Firestore credentials are not configured.');
  try {
    const parsed = JSON.parse(raw) as ServiceAccount;
    if (!parsed.client_email || !parsed.private_key) throw new Error('missing fields');
    serviceAccountCache = parsed;
    return parsed;
  } catch {
    throw new HttpError(500, 'internal', 'Server Firestore credentials are invalid.');
  }
}

function base64UrlEncode(bytes: Uint8Array): string {
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const normalized = pem.replace(/\\n/g, '\n');
  const b64 = normalized
    .replace('-----BEGIN PRIVATE KEY-----', '')
    .replace('-----END PRIVATE KEY-----', '')
    .replace(/\s+/g, '');
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  // Copy into a plain ArrayBuffer to satisfy TS BufferSource typing across DOM/Workers libs.
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return copy.buffer;
}

async function getAccessToken(env: Env): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (accessTokenCache && accessTokenCache.expiresAt - 60 > now) return accessTokenCache.token;
  const sa = getServiceAccount(env);
  const tokenUri = sa.token_uri || 'https://oauth2.googleapis.com/token';
  const header = { alg: 'RS256', typ: 'JWT' };
  const payload = {
    iss: sa.client_email,
    sub: sa.client_email,
    aud: tokenUri,
    iat: now,
    exp: now + 3600,
    scope: 'https://www.googleapis.com/auth/datastore',
  };
  const enc = (obj: unknown) => base64UrlEncode(new TextEncoder().encode(JSON.stringify(obj)));
  const unsigned = `${enc(header)}.${enc(payload)}`;
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemToArrayBuffer(sa.private_key),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sigBuf = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(unsigned));
  const jwt = `${unsigned}.${base64UrlEncode(new Uint8Array(sigBuf))}`;

  const form = new URLSearchParams();
  form.set('grant_type', 'urn:ietf:params:oauth:grant-type:jwt-bearer');
  form.set('assertion', jwt);
  const res = await fetch(tokenUri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: form,
  });
  if (!res.ok) {
    console.error('Token exchange failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Server could not authenticate to Firestore.');
  }
  const data = (await res.json()) as { access_token?: string; expires_in?: number };
  if (!data.access_token) throw new HttpError(500, 'internal', 'Server could not authenticate to Firestore.');
  accessTokenCache = { token: data.access_token, expiresAt: now + (data.expires_in ?? 3600) };
  return accessTokenCache.token;
}

function projectPath(env: Env): string {
  const projectId = env.FIREBASE_PROJECT_ID;
  if (!projectId) throw new HttpError(500, 'internal', 'FIREBASE_PROJECT_ID is not configured.');
  return `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents`;
}

export function toFs(value: unknown): FirestoreValue {
  if (value === null || value === undefined) return { nullValue: null };
  if (typeof value === 'boolean') return { booleanValue: value };
  if (typeof value === 'number') {
    if (Number.isInteger(value)) return { integerValue: String(value) };
    return { doubleValue: value };
  }
  if (typeof value === 'string') return { stringValue: value };
  if (value instanceof Date) return { timestampValue: value.toISOString() };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(toFs) } };
  if (typeof value === 'object') {
    const fields: FirestoreFields = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (v === undefined) continue;
      fields[k] = toFs(v);
    }
    return { mapValue: { fields } };
  }
  return { stringValue: String(value) };
}

export function fromFs(value: FirestoreValue | undefined): unknown {
  if (!value) return null;
  if ('nullValue' in value) return null;
  if ('booleanValue' in value) return value.booleanValue;
  if ('integerValue' in value) return Number(value.integerValue);
  if ('doubleValue' in value) return value.doubleValue;
  if ('stringValue' in value) return value.stringValue;
  if ('timestampValue' in value) return value.timestampValue;
  if ('arrayValue' in value) return (value.arrayValue.values ?? []).map(fromFs);
  if ('mapValue' in value) {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value.mapValue.fields ?? {})) out[k] = fromFs(v);
    return out;
  }
  return null;
}

export function encodeFields(obj: Record<string, unknown>): FirestoreFields {
  const fields: FirestoreFields = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v === undefined) continue;
    fields[k] = toFs(v);
  }
  return fields;
}

export function decodeDocument(doc: { name?: string; fields?: FirestoreFields }): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(doc.fields ?? {})) out[k] = fromFs(v);
  if (doc.name) out._id = doc.name.split('/').pop();
  return out;
}

async function fsFetch(env: Env, path: string, init: RequestInit = {}): Promise<Response> {
  const token = await getAccessToken(env);
  const headers = new Headers(init.headers);
  headers.set('Authorization', `Bearer ${token}`);
  if (!headers.has('Content-Type') && init.body) headers.set('Content-Type', 'application/json');
  return fetch(`${projectPath(env)}${path}`, { ...init, headers });
}

export async function getDocument(env: Env, docPath: string): Promise<Record<string, unknown> | null> {
  const res = await fsFetch(env, `/${docPath}`);
  if (res.status === 404) return null;
  if (!res.ok) {
    console.error('Firestore get failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database read failed.');
  }
  return decodeDocument((await res.json()) as any);
}

export async function batchGet(
  env: Env,
  docPaths: string[],
  transaction?: string,
): Promise<Map<string, Record<string, unknown> | null>> {
  const projectId = env.FIREBASE_PROJECT_ID;
  const prefix = `projects/${projectId}/databases/(default)/documents/`;
  const body: any = { documents: docPaths.map((p) => prefix + p) };
  if (transaction) body.transaction = transaction;
  const res = await fsFetch(env, `:batchGet`, { method: 'POST', body: JSON.stringify(body) });
  if (!res.ok) {
    console.error('Firestore batchGet failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database read failed.');
  }
  const rows = (await res.json()) as Array<{ found?: any; missing?: string }>;
  const out = new Map<string, Record<string, unknown> | null>();
  for (const row of rows) {
    if (row.found?.name) {
      const path = String(row.found.name).replace(prefix, '');
      out.set(path, decodeDocument(row.found));
    } else if (row.missing) {
      const path = String(row.missing).replace(prefix, '');
      out.set(path, null);
    }
  }
  // Ensure all requested paths are present
  for (const p of docPaths) if (!out.has(p)) out.set(p, null);
  return out;
}

export async function createDocument(
  env: Env,
  collectionPath: string,
  docId: string,
  data: Record<string, unknown>,
): Promise<void> {
  const res = await fsFetch(env, `/${collectionPath}?documentId=${encodeURIComponent(docId)}`, {
    method: 'POST',
    body: JSON.stringify({ fields: encodeFields(data) }),
  });
  if (res.status === 409) throw new HttpError(409, 'already-exists', 'Document already exists.');
  if (!res.ok) {
    console.error('Firestore create failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database write failed.');
  }
}

export async function patchDocument(
  env: Env,
  docPath: string,
  data: Record<string, unknown>,
  updateMask: string[],
): Promise<void> {
  const params = updateMask.map((f) => `updateMask.fieldPaths=${encodeURIComponent(f)}`).join('&');
  const res = await fsFetch(env, `/${docPath}?${params}`, {
    method: 'PATCH',
    body: JSON.stringify({ fields: encodeFields(data) }),
  });
  if (!res.ok) {
    console.error('Firestore patch failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database update failed.');
  }
}

export async function deleteDocument(env: Env, docPath: string): Promise<void> {
  const res = await fsFetch(env, `/${docPath}`, { method: 'DELETE' });
  if (!res.ok && res.status !== 404) {
    console.error('Firestore delete failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database delete failed.');
  }
}

export async function runQuery(
  env: Env,
  collectionId: string,
  filters: Array<{ field: string; op: string; value: unknown }>,
  limit?: number,
): Promise<Array<Record<string, unknown>>> {
  const structuredFilters = filters.map((f) => ({
    fieldFilter: {
      field: { fieldPath: f.field },
      op: f.op,
      value: toFs(f.value),
    },
  }));
  const where = structuredFilters.length === 1
    ? structuredFilters[0]
    : { compositeFilter: { op: 'AND', filters: structuredFilters } };
  const body: any = {
    structuredQuery: {
      from: [{ collectionId }],
      where,
    },
  };
  if (limit) body.structuredQuery.limit = limit;
  const res = await fsFetch(env, `:runQuery`, { method: 'POST', body: JSON.stringify(body) });
  if (!res.ok) {
    console.error('Firestore query failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database query failed.');
  }
  const rows = (await res.json()) as Array<{ document?: any }>;
  return rows.filter((r) => r.document).map((r) => decodeDocument(r.document));
}

export async function commit(env: Env, writes: unknown[], transaction?: string): Promise<any> {
  const body: any = { writes };
  if (transaction) body.transaction = transaction;
  const res = await fsFetch(env, `:commit`, { method: 'POST', body: JSON.stringify(body) });
  if (!res.ok) {
    console.error('Firestore commit failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database commit failed.');
  }
  return res.json();
}

export async function beginTransaction(env: Env): Promise<string> {
  const res = await fsFetch(env, `:beginTransaction`, {
    method: 'POST',
    body: JSON.stringify({ options: { readWrite: {} } }),
  });
  if (!res.ok) {
    console.error('Firestore beginTransaction failed', res.status, await res.text());
    throw new HttpError(500, 'internal', 'Database transaction failed.');
  }
  const data = (await res.json()) as { transaction?: string };
  if (!data.transaction) throw new HttpError(500, 'internal', 'Database transaction failed.');
  return data.transaction;
}

export async function rollback(env: Env, transaction: string): Promise<void> {
  await fsFetch(env, `:rollback`, { method: 'POST', body: JSON.stringify({ transaction }) });
}

export function docName(env: Env, docPath: string): string {
  const projectId = env.FIREBASE_PROJECT_ID;
  return `projects/${projectId}/databases/(default)/documents/${docPath}`;
}

export function writeUpdate(docPath: string, data: Record<string, unknown>, updateMask?: string[]) {
  return {
    update: {
      name: docNameFromPath(docPath),
      fields: encodeFields(data),
    },
    ...(updateMask ? { updateMask: { fieldPaths: updateMask } } : {}),
    currentDocument: { exists: true },
  };
}

export function writePatch(docPath: string, data: Record<string, unknown>, updateMask: string[]) {
  return {
    update: {
      name: docNameFromPath(docPath),
      fields: encodeFields(data),
    },
    updateMask: { fieldPaths: updateMask },
    currentDocument: { exists: true },
  };
}

export function writeCreate(docPath: string, data: Record<string, unknown>) {
  return {
    update: {
      name: docNameFromPath(docPath),
      fields: encodeFields(data),
    },
    currentDocument: { exists: false },
  };
}

export function writeTransformCreate(docPath: string, data: Record<string, unknown>, serverTimestampFields: string[]) {
  const fields = encodeFields(data);
  // remove server timestamp placeholders; they are set by transform
  for (const f of serverTimestampFields) delete fields[f];
  return {
    update: { name: docNameFromPath(docPath), fields },
    currentDocument: { exists: false },
    updateTransforms: serverTimestampFields.map((fieldPath) => ({
      fieldPath,
      setToServerValue: 'REQUEST_TIME',
    })),
  };
}

function docNameFromPath(docPath: string): string {
  // docPath is "collection/doc" but commit expects full name; we patch in commit wrapper
  return docPath;
}

export async function commitWrites(env: Env, writes: any[], transaction?: string): Promise<any> {
  const projectId = env.FIREBASE_PROJECT_ID;
  const prefix = `projects/${projectId}/databases/(default)/documents/`;
  const normalized = writes.map((w) => {
    const copy = JSON.parse(JSON.stringify(w));
    if (copy.update?.name && !copy.update.name.startsWith('projects/')) {
      copy.update.name = prefix + copy.update.name;
    }
    if (copy.delete && !copy.delete.startsWith('projects/')) {
      copy.delete = prefix + copy.delete;
    }
    return copy;
  });
  return commit(env, normalized, transaction);
}
