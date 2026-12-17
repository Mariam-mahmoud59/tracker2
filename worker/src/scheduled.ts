import type { Env } from './types';
import { getDocument, runQuery, commitWrites } from './lib/firestore';
import { HttpError } from './lib/http';

function asDate(value: unknown): Date | null {
  if (typeof value === 'string') {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  return null;
}

function joinedBeforeSession(enrollment: Record<string, unknown>, startTime: Date): boolean {
  const joinedAt = asDate(enrollment.joinedAt);
  if (!joinedAt) return false;
  return joinedAt.getTime() <= startTime.getTime();
}

function docPathToName(env: Env, docPath: string): string {
  return `projects/${env.FIREBASE_PROJECT_ID}/databases/(default)/documents/${docPath}`;
}
function toFsLocal(value: unknown): any {
  if (value === null || value === undefined) return { nullValue: null };
  if (typeof value === 'boolean') return { booleanValue: value };
  if (typeof value === 'number') return Number.isInteger(value) ? { integerValue: String(value) } : { doubleValue: value };
  if (typeof value === 'string') return { stringValue: value };
  if (Array.isArray(value)) return { arrayValue: { values: value.map(toFsLocal) } };
  if (typeof value === 'object') {
    const fields: Record<string, any> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (v !== undefined) fields[k] = toFsLocal(v);
    }
    return { mapValue: { fields } };
  }
  return { stringValue: String(value) };
}
function encodeFieldsLocal(obj: Record<string, unknown>): Record<string, any> {
  const out: Record<string, any> = {};
  for (const [k, v] of Object.entries(obj)) out[k] = toFsLocal(v);
  return out;
}

export interface CloseExpiredResult {
  scanned: number;
  closed: number;
  absencesCreated: number;
  skipped: number;
}

export async function closeExpiredSessions(env: Env): Promise<CloseExpiredResult> {
  const now = new Date();
  const sessions = await runQuery(env, 'attendance_sessions', [
    { field: 'status', op: 'EQUAL', value: 'active' },
  ]);

  const result: CloseExpiredResult = { scanned: sessions.length, closed: 0, absencesCreated: 0, skipped: 0 };

  for (const session of sessions) {
    try {
      const sessionID = typeof session._id === 'string' ? session._id : '';
      const expiryTime = asDate(session.expiryTime);
      const startTime = asDate(session.startTime);
      const classID = typeof session.classID === 'string' ? session.classID : '';
      const mode = session.mode;
      if (!sessionID || !expiryTime || !startTime || !classID || (mode !== 'punch_in' && mode !== 'quiz')) {
        result.skipped++;
        continue;
      }
      if (expiryTime.getTime() > now.getTime()) continue; // not expired

      const enrollments = await runQuery(env, 'enrollments', [
        { field: 'classID', op: 'EQUAL', value: classID },
      ]);

      for (const enrollment of enrollments) {
        try {
          const studentID = typeof enrollment.studentID === 'string' ? enrollment.studentID : '';
          if (!studentID) continue;
          if (!joinedBeforeSession(enrollment, startTime)) continue;

          const recordPath = `attendance_records/${sessionID}_${studentID}`;
          const submissionPath = `quiz_submissions/${sessionID}_${studentID}`;
          const [record, submission, userDoc, sessionDoc] = await Promise.all([
            getDocument(env, recordPath),
            mode === 'quiz' ? getDocument(env, submissionPath) : Promise.resolve(null),
            getDocument(env, `users/${studentID}`),
            getDocument(env, `attendance_sessions/${sessionID}`),
          ]);

          if (record || submission) continue;
          if (!sessionDoc || sessionDoc.status !== 'active') continue;
          const currentExpiry = asDate(sessionDoc.expiryTime);
          if (!currentExpiry || currentExpiry.getTime() > Date.now()) continue;
          if (userDoc?.role !== 'student') continue;
          if (enrollment.classID !== classID) continue;

          try {
            await commitWrites(env, [{
              update: {
                name: docPathToName(env, recordPath),
                fields: encodeFieldsLocal({
                  sessionID,
                  studentID,
                  classID,
                  timestamp: currentExpiry.toISOString(),
                  latitude: null,
                  longitude: null,
                  distance: null,
                  status: 'absent',
                  quizScore: null,
                }),
              },
              currentDocument: { exists: false },
            }]);
            result.absencesCreated++;
          } catch {
            // already exists or race - ignore
          }
        } catch (err) {
          console.error('closeExpiredSessions: failed student processing', { sessionID, err });
        }
      }

      // Close session (idempotent patch). Only close if still active.
      try {
        await commitWrites(env, [{
          update: {
            name: docPathToName(env, `attendance_sessions/${sessionID}`),
            fields: encodeFieldsLocal({ status: 'closed' }),
          },
          updateMask: { fieldPaths: ['status'] },
          currentDocument: { exists: true },
        }]);
        result.closed++;
      } catch {
        // already closed/deleted
      }
    } catch (err) {
      result.skipped++;
      console.error('closeExpiredSessions: failed session', err);
    }
  }

  return result;
}

export async function handleCloseExpired(request: Request, env: Env): Promise<Response> {
  // Protected manual trigger. If CRON_SECRET is set, require it.
  const secret = (env as any).CRON_SECRET as string | undefined;
  if (secret) {
    const auth = request.headers.get('Authorization') ?? '';
    if (auth !== `Bearer ${secret}`) throw new HttpError(401, 'unauthenticated', 'Invalid cron secret.');
  } else {
    // No secret configured: do not expose an unauthenticated public trigger.
    throw new HttpError(403, 'permission-denied', 'Manual trigger is disabled. Configure CRON_SECRET or use the scheduled trigger.');
  }
  const result = await closeExpiredSessions(env);
  return Response.json({ ok: true, ...result });
}
