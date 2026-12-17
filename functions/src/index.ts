import { initializeApp } from 'firebase-admin/app';
import { FieldValue, getFirestore, Timestamp } from 'firebase-admin/firestore';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';
import { onSchedule } from 'firebase-functions/v2/scheduler';

initializeApp();

export { generateQuizQuestions } from './aiQuiz';

class PermanentQuizError extends Error {}

function joinedBeforeSession(
  enrollment: Record<string, unknown>,
  startTime: Timestamp,
): boolean {
  const joinedAt = enrollment.joinedAt;
  if (joinedAt instanceof Timestamp) {
    return joinedAt.toMillis() <= startTime.toMillis();
  }
  if (joinedAt instanceof Date) {
    return joinedAt.getTime() <= startTime.toMillis();
  }
  if (typeof joinedAt === 'string') {
    const parsed = Date.parse(joinedAt);
    return Number.isFinite(parsed) && parsed <= startTime.toMillis();
  }
  return false;
}

function isFiveValidAnswers(value: unknown): value is number[] {
  return (
    Array.isArray(value) &&
    value.length === 5 &&
    value.every(
      (answer) => Number.isInteger(answer) && answer >= 0 && answer <= 3,
    )
  );
}

function isValidQuestionSet(value: unknown): boolean {
  return (
    Array.isArray(value) &&
    value.length === 5 &&
    value.every((valueQuestion) => {
      if (valueQuestion === null || typeof valueQuestion !== 'object') return false;
      const question = valueQuestion as { question?: unknown; options?: unknown };
      return (
        typeof question.question === 'string' &&
        question.question.trim().length > 0 &&
        Array.isArray(question.options) &&
        question.options.length === 4 &&
        question.options.every(
          (option: unknown) =>
            typeof option === 'string' && option.trim().length > 0,
        )
      );
    })
  );
}

export const gradeQuizSubmission = onDocumentCreated(
  {
    document: 'quiz_submissions/{submissionID}',
    retry: true,
  },
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const db = getFirestore();
    const submissionRef = snapshot.ref;
    const initialSubmission = snapshot.data();
    const sessionID = initialSubmission.sessionID;
    const studentID = initialSubmission.studentID;

    if (
      typeof sessionID !== 'string' ||
      typeof studentID !== 'string' ||
      submissionRef.id !== `${sessionID}_${studentID}`
    ) {
      await submissionRef.update({
        gradingStatus: 'failed',
        gradingMessage: 'The quiz submission is invalid.',
      });
      return;
    }

    const sessionRef = db.collection('attendance_sessions').doc(sessionID);
    const answerKeyRef = db.collection('quiz_answer_keys').doc(sessionID);
    const questionsRef = db.collection('quiz_questions').doc(sessionID);
    const userRef = db.collection('users').doc(studentID);
    const enrollmentRef = db
      .collection('enrollments')
      .doc(`${initialSubmission.classID}_${studentID}`);
    const recordRef = db
      .collection('attendance_records')
      .doc(`${sessionID}_${studentID}`);

    try {
      await db.runTransaction(async (transaction) => {
        const currentSubmission = await transaction.get(submissionRef);
        const currentSession = await transaction.get(sessionRef);
        const answerKey = await transaction.get(answerKeyRef);
        const publicQuestions = await transaction.get(questionsRef);
        const student = await transaction.get(userRef);
        const enrollment = await transaction.get(enrollmentRef);
        const existingRecord = await transaction.get(recordRef);

        if (!currentSubmission.exists || !currentSession.exists ||
            !answerKey.exists || !publicQuestions.exists || !student.exists ||
            !enrollment.exists) {
          throw new PermanentQuizError('Required quiz data is missing.');
        }

        const submission = currentSubmission.data()!;
        const session = currentSession.data()!;
        const keyData = answerKey.data()!;
        const questionsData = publicQuestions.data()!;
        const submittedAt = submission.submittedAt;
        const expiryTime = session.expiryTime;

        if (submission.gradingStatus === 'graded') return;
        if (
          submission.studentID !== studentID ||
          submission.sessionID !== sessionID ||
          student.data()?.role !== 'student' ||
          enrollment.data()?.studentID !== studentID ||
          enrollment.data()?.classID !== session.classID ||
          submission.classID !== session.classID ||
          session.mode !== 'quiz' ||
          !['active', 'closed'].includes(session.status) ||
          !(submittedAt instanceof Timestamp) ||
          !(expiryTime instanceof Timestamp) ||
          !(session.startTime instanceof Timestamp) ||
          submittedAt.toMillis() < session.startTime.toMillis() ||
          submittedAt.toMillis() > expiryTime.toMillis() ||
          !isFiveValidAnswers(submission.answers) ||
          !isFiveValidAnswers(keyData.correctAnswers) ||
          !isValidQuestionSet(questionsData.questions)
        ) {
          throw new PermanentQuizError('Quiz submission validation failed.');
        }

        const answers = submission.answers;
        const correctAnswers = keyData.correctAnswers as number[];
        const score = answers.reduce(
          (total, answer, index) =>
            total + (answer === correctAnswers[index] ? 1 : 0),
          0,
        );

        if (existingRecord.exists) {
          const existingScore = existingRecord.data()?.quizScore;
          if (!Number.isInteger(existingScore) || existingScore < 0 || existingScore > 5) {
            throw new PermanentQuizError('An attendance record already exists.');
          }
          transaction.update(submissionRef, {
            gradingStatus: 'graded',
            gradedScore: existingScore,
            gradedAt: FieldValue.serverTimestamp(),
          });
          return;
        }

        transaction.create(recordRef, {
          sessionID,
          studentID,
          timestamp: submittedAt,
          latitude: null,
          longitude: null,
          distance: null,
          status: 'present',
          quizScore: score,
          classID: session.classID,
        });
        transaction.update(submissionRef, {
          gradingStatus: 'graded',
          gradedScore: score,
          gradedAt: FieldValue.serverTimestamp(),
        });
      });
    } catch (error) {
      if (error instanceof PermanentQuizError) {
        await submissionRef.update({
          gradingStatus: 'failed',
          gradingMessage: 'The quiz could not be graded.',
        });
        return;
      }
      console.error('Quiz grading failed and will be retried.', error);
      throw error;
    }
  },
);

export const closeExpiredAttendanceSessions = onSchedule(
  'every 1 minutes',
  async () => {
    const db = getFirestore();
    const now = Timestamp.now();
    const activeSessions = await db
      .collection('attendance_sessions')
      .where('status', '==', 'active')
      .get();

    for (const sessionDocument of activeSessions.docs) {
      const session = sessionDocument.data();
      if (
        !(session.expiryTime instanceof Timestamp) ||
        !(session.startTime instanceof Timestamp) ||
        session.expiryTime.toMillis() > now.toMillis()
      ) {
        continue;
      }

      const sessionID = sessionDocument.id;
      const classID = session.classID;
      if (typeof classID !== 'string' || !['punch_in', 'quiz'].includes(session.mode)) {
        console.error(`Skipping invalid expired attendance session ${sessionID}.`);
        continue;
      }

      const enrollments = await db
        .collection('enrollments')
        .where('classID', '==', classID)
        .get();

      for (const enrollmentDocument of enrollments.docs) {
        const enrollmentData = enrollmentDocument.data();
        if (!joinedBeforeSession(enrollmentData, session.startTime)) continue;
        const studentID = enrollmentData.studentID;
        if (typeof studentID !== 'string') continue;

        const recordRef = db
          .collection('attendance_records')
          .doc(`${sessionID}_${studentID}`);
        const submissionRef = db
          .collection('quiz_submissions')
          .doc(`${sessionID}_${studentID}`);
        const userRef = db.collection('users').doc(studentID);

        await db.runTransaction(async (transaction) => {
          const currentSession = await transaction.get(sessionDocument.ref);
          const currentEnrollment = await transaction.get(enrollmentDocument.ref);
          const currentUser = await transaction.get(userRef);
          const attendanceRecord = await transaction.get(recordRef);
          const quizSubmission = session.mode === 'quiz'
            ? await transaction.get(submissionRef)
            : null;

          if (
            !currentSession.exists ||
            !currentEnrollment.exists ||
            currentUser.data()?.role !== 'student' ||
            currentEnrollment.data()?.studentID !== studentID ||
            currentEnrollment.data()?.classID !== classID ||
            !joinedBeforeSession(currentEnrollment.data()!, session.startTime) ||
            currentSession.data()?.status !== 'active' ||
            !(currentSession.data()?.expiryTime instanceof Timestamp) ||
            currentSession.data()!.expiryTime.toMillis() > Timestamp.now().toMillis() ||
            attendanceRecord.exists ||
            (quizSubmission?.exists ?? false)
          ) {
            return;
          }

          transaction.create(recordRef, {
            sessionID,
            studentID,
            classID,
            timestamp: currentSession.data()!.expiryTime,
            latitude: null,
            longitude: null,
            distance: null,
            status: 'absent',
            quizScore: null,
          });
        });
      }

      await sessionDocument.ref.update({ status: 'closed' });
    }
  },
);
