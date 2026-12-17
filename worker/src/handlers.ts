import type { Env } from './types';
import { HttpError, readJson } from './lib/http';
import { requireAuthRole } from './lib/authz';
import { batchGet, beginTransaction, commitWrites, getDocument, rollback } from './lib/firestore';
import { generateValidatedQuestions } from './lib/gemini';

function asDate(value: unknown): Date | null {
  if (typeof value === 'string') {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  return null;
}

function isValidLatLng(lat: unknown, lng: unknown): lat is number {
  return typeof lat === 'number' && Number.isFinite(lat) && lat >= -90 && lat <= 90 &&
    typeof lng === 'number' && Number.isFinite(lng) && lng >= -180 && lng <= 180;
}

function haversineMeters(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const toRad = (v: number) => (v * Math.PI) / 180;
  const R = 6371000;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

function isFiveAnswers(value: unknown): value is number[] {
  return Array.isArray(value) && value.length === 5 && value.every((a) => Number.isInteger(a) && a >= 0 && a <= 3);
}

const COOLDOWN_MS = 8000;
const DAILY_LIMIT = 40;

export async function handleGenerateQuiz(request: Request, env: Env): Promise<Response> {
  const user = await requireAuthRole(request, env, 'teacher');
  const body = await readJson<{ topic?: unknown; count?: unknown; excludeQuestions?: unknown }>(request);
  const topic = typeof body.topic === 'string' ? body.topic.trim() : '';
  if (topic.length < 3 || topic.length > 400) {
    throw new HttpError(400, 'invalid-argument', 'Describe the quiz topic in 3-400 characters.');
  }
  const count = body.count === undefined ? 5 : body.count;
  if (typeof count !== 'number' || !Number.isInteger(count) || count < 1 || count > 5) {
    throw new HttpError(400, 'invalid-argument', 'The number of questions must be between 1 and 5.');
  }
  const excluded = Array.isArray(body.excludeQuestions)
    ? body.excludeQuestions.filter((v): v is string => typeof v === 'string').map((v) => v.trim()).filter(Boolean).slice(0, 10)
    : [];
  if (excluded.some((v) => v.length > 300)) {
    throw new HttpError(400, 'invalid-argument', 'One of the excluded questions is too long.');
  }

  await enforceUsageLimit(env, user.uid);

  const questions = await generateValidatedQuestions(env, topic, count, excluded);
  // Return only the draft shape the Flutter app expects. No secrets, no answer key leakage beyond the draft
  // (teacher needs correctIndex to review/edit before approval; this is the same as current function).
  return Response.json({ questions });
}

async function enforceUsageLimit(env: Env, uid: string): Promise<void> {
  const docPath = `quiz_ai_usage/${uid}`;
  const existing = await getDocument(env, docPath);
  const now = new Date();
  const dayKey = now.toISOString().slice(0, 10);
  const last = asDate(existing?.lastRequestAt);
  if (last && now.getTime() - last.getTime() < COOLDOWN_MS) {
    throw new HttpError(429, 'resource-exhausted', 'Please wait a few seconds before generating again.');
  }
  const usedToday = existing?.dayKey === dayKey && typeof existing?.requestCount === 'number' ? (existing.requestCount as number) : 0;
  if (usedToday >= DAILY_LIMIT) {
    throw new HttpError(429, 'resource-exhausted', "You reached today's AI generation limit. Try again tomorrow.");
  }
  // Best-effort write (not strictly transactional across distributed workers, but good enough for quota throttling).
  const data = { lastRequestAt: now.toISOString(), dayKey, requestCount: usedToday + 1, updatedAt: now.toISOString() };
  // Use commit upsert-like patch by create-or-patch behavior: try patch, else create.
  try {
    await commitWrites(env, [{
      update: {
        name: docPathToName(env, docPath),
        fields: encodeFieldsLocal(data),
      },
      updateMask: { fieldPaths: ['lastRequestAt', 'dayKey', 'requestCount', 'updatedAt'] },
      currentDocument: { exists: true },
    }]);
  } catch {
    try {
      await commitWrites(env, [{
        update: { name: docPathToName(env, docPath), fields: encodeFieldsLocal(data) },
        currentDocument: { exists: false },
      }]);
    } catch {
      // If create raced, patch.
      await commitWrites(env, [{
        update: { name: docPathToName(env, docPath), fields: encodeFieldsLocal(data) },
        updateMask: { fieldPaths: ['lastRequestAt', 'dayKey', 'requestCount', 'updatedAt'] },
      }]);
    }
  }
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

export async function handlePunchIn(request: Request, env: Env): Promise<Response> {
  const user = await requireAuthRole(request, env, 'student');
  const body = await readJson<{ sessionID?: unknown; latitude?: unknown; longitude?: unknown }>(request);
  const sessionID = typeof body.sessionID === 'string' ? body.sessionID.trim() : '';
  if (!sessionID) throw new HttpError(400, 'invalid-argument', 'sessionID is required.');
  if (!isValidLatLng(body.latitude, body.longitude)) {
    throw new HttpError(400, 'invalid-argument', 'A valid GPS location is required.');
  }
  const latitude = body.latitude as number;
  const longitude = body.longitude as number;

  const recordPath = `attendance_records/${sessionID}_${user.uid}`;
  // Read session first to know classID for enrollment path, then transactional check.
  const session = await getDocument(env, `attendance_sessions/${sessionID}`);
  if (!session) throw new HttpError(404, 'not-found', 'Attendance session was not found.');
  const classID = typeof session.classID === 'string' ? session.classID : '';
  if (!classID) throw new HttpError(500, 'internal', 'Session data is invalid.');

  const tx = await beginTransaction(env);
  try {
    const docs = await batchGet(env, [
      `attendance_sessions/${sessionID}`,
      `enrollments/${classID}_${user.uid}`,
      recordPath,
    ], tx);
    const txSession = docs.get(`attendance_sessions/${sessionID}`);
    const enrollment = docs.get(`enrollments/${classID}_${user.uid}`);
    const existing = docs.get(recordPath);

    if (!txSession) throw new HttpError(404, 'not-found', 'Attendance session was not found.');
    if (txSession.mode !== 'punch_in' || txSession.status !== 'active') {
      throw new HttpError(400, 'failed-precondition', 'This session is not an active Punch In session.');
    }
    const startTime = asDate(txSession.startTime);
    const expiryTime = asDate(txSession.expiryTime);
    const now = new Date();
    if (startTime && startTime.getTime() > now.getTime()) {
      throw new HttpError(400, 'failed-precondition', 'This attendance session has not started yet.');
    }
    if (!expiryTime || expiryTime.getTime() <= now.getTime()) {
      throw new HttpError(400, 'failed-precondition', 'This attendance session has expired.');
    }
    if (!enrollment || enrollment.studentID !== user.uid || enrollment.classID !== classID) {
      throw new HttpError(403, 'permission-denied', 'You are not enrolled in this class.');
    }
    if (existing) {
      await rollback(env, tx);
      return Response.json({
        status: existing.status ?? 'present',
        alreadyRecorded: true,
        distanceMeters: existing.distance ?? null,
      });
    }

    const sessionLat = txSession.latitude;
    const sessionLng = txSession.longitude;
    const radius = txSession.radius;
    if (!isValidLatLng(sessionLat, sessionLng) || typeof radius !== 'number' || !Number.isFinite(radius) || radius <= 0) {
      throw new HttpError(500, 'internal', 'Session location data is invalid.');
    }
    const distance = haversineMeters(sessionLat as number, sessionLng as number, latitude, longitude);
    const status = distance <= radius ? 'present' : 'rejected';

    await commitWrites(env, [{
      update: {
        name: docPathToName(env, recordPath),
        fields: encodeFieldsLocal({
          sessionID,
          studentID: user.uid,
          timestamp: now.toISOString(),
          latitude,
          longitude,
          distance,
          status,
          quizScore: null,
          classID,
        }),
      },
      currentDocument: { exists: false },
    }], tx);

    return Response.json({ status, alreadyRecorded: false, distanceMeters: distance });
  } catch (err) {
    // Ensure transaction is not left hanging on non-commit errors.
    if (!(err instanceof HttpError)) {
      try { await rollback(env, tx); } catch { /* ignore */ }
    } else {
      // rollback best-effort for validation errors after beginTransaction
      try { await rollback(env, tx); } catch { /* ignore */ }
    }
    if (err instanceof HttpError) throw err;
    // Commit conflict/race: return existing record if present.
    const after = await getDocument(env, recordPath);
    if (after) {
      return Response.json({ status: after.status ?? 'present', alreadyRecorded: true, distanceMeters: after.distance ?? null });
    }
    throw err;
  }
}

export async function handleSubmitQuiz(request: Request, env: Env): Promise<Response> {
  const user = await requireAuthRole(request, env, 'student');
  const body = await readJson<{ sessionID?: unknown; answers?: unknown }>(request);
  const sessionID = typeof body.sessionID === 'string' ? body.sessionID.trim() : '';
  if (!sessionID) throw new HttpError(400, 'invalid-argument', 'sessionID is required.');
  if (!isFiveAnswers(body.answers)) {
    throw new HttpError(400, 'invalid-argument', 'Exactly 5 answers (0-3) are required.');
  }
  const answers = body.answers as number[];

  const submissionPath = `quiz_submissions/${sessionID}_${user.uid}`;
  const recordPath = `attendance_records/${sessionID}_${user.uid}`;

  // Read static session/class data first to determine enrollment path.
  const sessionDoc = await getDocument(env, `attendance_sessions/${sessionID}`);
  const answerKeyDoc = await getDocument(env, `quiz_answer_keys/${sessionID}`);
  const questionsDoc = await getDocument(env, `quiz_questions/${sessionID}`);
  if (!sessionDoc || !answerKeyDoc || !questionsDoc) {
    throw new HttpError(404, 'not-found', 'Quiz session was not found.');
  }
  const classID = typeof sessionDoc.classID === 'string' ? sessionDoc.classID : '';
  if (!classID) throw new HttpError(500, 'internal', 'Session data is invalid.');

  const correctAnswers = answerKeyDoc.correctAnswers;
  if (!isFiveAnswers(correctAnswers)) throw new HttpError(500, 'internal', 'Quiz answer key is invalid.');
  const qList = questionsDoc.questions;
  if (!Array.isArray(qList) || qList.length !== 5) throw new HttpError(500, 'internal', 'Quiz questions are invalid.');

  const tx = await beginTransaction(env);
  try {
    const docs = await batchGet(env, [
      `attendance_sessions/${sessionID}`,
      `enrollments/${classID}_${user.uid}`,
      submissionPath,
      recordPath,
    ], tx);

    const session = docs.get(`attendance_sessions/${sessionID}`);
    const enrollment = docs.get(`enrollments/${classID}_${user.uid}`);
    const existingSubmission = docs.get(submissionPath);
    const existingRecord = docs.get(recordPath);

    if (!session) throw new HttpError(404, 'not-found', 'Quiz session was not found.');
    if (session.mode !== 'quiz' || session.status !== 'active') {
      throw new HttpError(400, 'failed-precondition', 'This quiz session is not active.');
    }
    const startTime = asDate(session.startTime);
    const expiryTime = asDate(session.expiryTime);
    const now = new Date();
    if (startTime && startTime.getTime() > now.getTime()) {
      throw new HttpError(400, 'failed-precondition', 'This quiz session has not started yet.');
    }
    if (!expiryTime || expiryTime.getTime() <= now.getTime()) {
      throw new HttpError(400, 'failed-precondition', 'This quiz session has expired.');
    }
    if (!enrollment || enrollment.studentID !== user.uid || enrollment.classID !== classID) {
      throw new HttpError(403, 'permission-denied', 'You are not enrolled in this class.');
    }

    if (existingSubmission) {
      // Heal missing attendance record from the already-graded submission (idempotent recovery).
      const existingScore = typeof existingSubmission.gradedScore === 'number' ? existingSubmission.gradedScore : null;
      if (!existingRecord && existingScore !== null) {
        await commitWrites(env, [{
          update: {
            name: docPathToName(env, recordPath),
            fields: encodeFieldsLocal({
              sessionID,
              studentID: user.uid,
              timestamp: (typeof existingSubmission.submittedAt === 'string' ? existingSubmission.submittedAt : now.toISOString()),
              latitude: null,
              longitude: null,
              distance: null,
              status: 'present',
              quizScore: existingScore,
              classID,
            }),
          },
          currentDocument: { exists: false },
        }], tx);
      } else {
        await rollback(env, tx);
      }
      return Response.json({
        alreadySubmitted: true,
        score: existingScore,
        status: existingSubmission.gradingStatus ?? 'graded',
      });
    }

    const score = answers.reduce((total, answer, index) => total + (answer === (correctAnswers as number[])[index] ? 1 : 0), 0);
    const submissionData = {
      sessionID,
      studentID: user.uid,
      classID,
      answers,
      submittedAt: now.toISOString(),
      gradingStatus: 'graded',
      gradedScore: score,
      gradedAt: now.toISOString(),
    };
    const recordData = {
      sessionID,
      studentID: user.uid,
      timestamp: now.toISOString(),
      latitude: null,
      longitude: null,
      distance: null,
      status: 'present',
      quizScore: score,
      classID,
    };

    const writes: any[] = [{
      update: { name: docPathToName(env, submissionPath), fields: encodeFieldsLocal(submissionData) },
      currentDocument: { exists: false },
    }];
    // Only create attendance record if missing. Never overwrite an existing record.
    if (!existingRecord) {
      writes.push({
        update: { name: docPathToName(env, recordPath), fields: encodeFieldsLocal(recordData) },
        currentDocument: { exists: false },
      });
    }

    await commitWrites(env, writes, tx);
    return Response.json({ alreadySubmitted: false, score, status: 'graded' });
  } catch (err) {
    try { await rollback(env, tx); } catch { /* ignore */ }
    if (err instanceof HttpError) throw err;

    // Transaction conflict/race: re-read and return idempotent result.
    const [afterSubmission, afterRecord] = await Promise.all([
      getDocument(env, submissionPath),
      getDocument(env, recordPath),
    ]);
    if (afterSubmission) {
      const existingScore = typeof afterSubmission.gradedScore === 'number' ? afterSubmission.gradedScore : null;
      // Heal missing record if possible.
      if (!afterRecord && existingScore !== null) {
        try {
          await commitWrites(env, [{
            update: {
              name: docPathToName(env, recordPath),
              fields: encodeFieldsLocal({
                sessionID,
                studentID: user.uid,
                timestamp: (typeof afterSubmission.submittedAt === 'string' ? afterSubmission.submittedAt : new Date().toISOString()),
                latitude: null,
                longitude: null,
                distance: null,
                status: 'present',
                quizScore: existingScore,
                classID,
              }),
            },
            currentDocument: { exists: false },
          }]);
        } catch { /* record may already exist */ }
      }
      return Response.json({
        alreadySubmitted: true,
        score: existingScore,
        status: afterSubmission.gradingStatus ?? 'graded',
      });
    }
    throw err;
  }
}
