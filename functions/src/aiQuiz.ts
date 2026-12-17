import { logger } from 'firebase-functions';
import { defineSecret } from 'firebase-functions/params';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { FieldValue, getFirestore, Timestamp } from 'firebase-admin/firestore';

/**
 * The Gemini API key lives only in Google Secret Manager.
 * It is never shipped to the Flutter client and is never logged.
 */
export const geminiApiKey = defineSecret('GEMINI_API_KEY');

const GEMINI_MODEL = process.env.GEMINI_MODEL?.trim() || 'gemini-2.5-flash';
const GEMINI_ENDPOINT = 'https://generativelanguage.googleapis.com/v1beta/models';
const REQUEST_TIMEOUT_MS = 25_000;
const COOLDOWN_MS = 8_000;
const DAILY_LIMIT = 40;
const MAX_TOPIC_LENGTH = 400;
const MIN_TOPIC_LENGTH = 3;

type GeneratedQuestion = {
  question: string;
  options: string[];
  correctIndex: number;
};

type GeminiResponse = {
  candidates?: Array<{
    content?: {
      parts?: Array<{ text?: unknown }>;
    };
  }>;
};

/** Raised when the model replied, but the payload did not match our contract. */
class InvalidAiOutputError extends Error {}

const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    questions: {
      type: 'ARRAY',
      description: 'The generated multiple-choice questions.',
      items: {
        type: 'OBJECT',
        properties: {
          question: { type: 'STRING', description: 'The question text.' },
          options: {
            type: 'ARRAY',
            description: 'Exactly four distinct answer options.',
            items: { type: 'STRING' },
          },
          correctIndex: {
            type: 'INTEGER',
            description: 'Zero-based index (0-3) of the correct option.',
          },
        },
        required: ['question', 'options', 'correctIndex'],
      },
    },
  },
  required: ['questions'],
} as const;

function normalize(value: string): string {
  return value.trim().toLowerCase().replace(/\s+/g, ' ');
}

function buildPrompt(
  topic: string,
  expectedCount: number,
  excludedQuestions: string[],
): string {
  const lines = [
    `Create exactly ${expectedCount} multiple-choice questions for a class quiz.`,
    '',
    'Requirements:',
    '- Each question has exactly four distinct answer options.',
    '- Exactly one option is correct.',
    '- Return the correct option as a zero-based index (0-3) in "correctIndex".',
    '- Do not include explanations, answer hints, or any extra text.',
    '- Questions and options must be self-contained and unambiguous.',
    '- Write the questions in the same language as the topic.',
  ];
  if (excludedQuestions.length > 0) {
    lines.push(
      '- Do not reuse or paraphrase these existing questions:',
      ...excludedQuestions.map((question) => `  * ${question}`),
    );
  }
  lines.push('', 'Teacher topic / description:', topic);
  return lines.join('\n');
}

function parseAiQuestions(
  raw: unknown,
  expectedCount: number,
  excludedQuestions: string[],
): GeneratedQuestion[] {
  if (raw === null || typeof raw !== 'object') {
    throw new InvalidAiOutputError('The AI response is not an object.');
  }
  const questionsValue = (raw as { questions?: unknown }).questions;
  if (!Array.isArray(questionsValue) || questionsValue.length !== expectedCount) {
    throw new InvalidAiOutputError(
      `The AI response did not contain exactly ${expectedCount} questions.`,
    );
  }

  const seenQuestions = new Set<string>();
  const excluded = new Set(excludedQuestions.map(normalize));

  return questionsValue.map((entry) => {
    if (entry === null || typeof entry !== 'object') {
      throw new InvalidAiOutputError('A question is not an object.');
    }
    const candidate = entry as {
      question?: unknown;
      options?: unknown;
      correctIndex?: unknown;
    };

    if (typeof candidate.question !== 'string') {
      throw new InvalidAiOutputError('A question is missing its text.');
    }
    const question = candidate.question.trim();
    if (question.length < 5 || question.length > 300) {
      throw new InvalidAiOutputError('A question has an invalid length.');
    }
    const questionKey = normalize(question);
    if (seenQuestions.has(questionKey) || excluded.has(questionKey)) {
      throw new InvalidAiOutputError('The AI returned a duplicate question.');
    }
    seenQuestions.add(questionKey);

    if (!Array.isArray(candidate.options) || candidate.options.length !== 4) {
      throw new InvalidAiOutputError('A question does not have four options.');
    }
    const options = candidate.options.map((option) => {
      if (typeof option !== 'string') {
        throw new InvalidAiOutputError('An option is not text.');
      }
      const trimmed = option.trim();
      if (trimmed.length === 0 || trimmed.length > 200) {
        throw new InvalidAiOutputError('An option has an invalid length.');
      }
      return trimmed;
    });
    if (new Set(options.map(normalize)).size !== 4) {
      throw new InvalidAiOutputError('A question has duplicate options.');
    }

    if (
      typeof candidate.correctIndex !== 'number' ||
      !Number.isInteger(candidate.correctIndex) ||
      candidate.correctIndex < 0 ||
      candidate.correctIndex > 3
    ) {
      throw new InvalidAiOutputError('A correct answer index is invalid.');
    }

    return {
      question,
      options,
      correctIndex: candidate.correctIndex,
    };
  });
}

async function requestFromGemini(
  apiKey: string,
  prompt: string,
): Promise<unknown> {
  const url =
    `${GEMINI_ENDPOINT}/${encodeURIComponent(GEMINI_MODEL)}` +
    `:generateContent?key=${encodeURIComponent(apiKey)}`;

  let response: Response;
  try {
    response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        systemInstruction: {
          parts: [
            {
              text:
                'You are an exam author who only writes clear multiple-choice ' +
                'questions. You always follow the requested output format.',
            },
          ],
        },
        contents: [
          {
            role: 'user',
            parts: [{ text: prompt }],
          },
        ],
        generationConfig: {
          temperature: 0.7,
          responseMimeType: 'application/json',
          responseSchema: RESPONSE_SCHEMA,
        },
      }),
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    });
  } catch (error) {
    if (error instanceof Error && error.name === 'TimeoutError') {
      throw new HttpsError(
        'deadline-exceeded',
        'The AI service took too long to respond. Please try again.',
      );
    }
    logger.error('AI generation request failed before a response arrived.', error);
    throw new HttpsError(
      'unavailable',
      'Could not reach the AI service. Check the internet connection and try again.',
    );
  }

  if (!response.ok) {
    const details = (await response.text()).slice(0, 500);
    logger.error(`AI service returned HTTP ${response.status}.`, details);
    if (response.status === 429) {
      throw new HttpsError(
        'resource-exhausted',
        'The AI service is busy or its quota was reached. Please try again later.',
      );
    }
    if (response.status >= 500) {
      throw new HttpsError(
        'unavailable',
        'The AI service is temporarily unavailable. Please try again.',
      );
    }
    throw new HttpsError(
      'internal',
      'The AI service rejected the request. Check the server configuration.',
    );
  }

  const payload = (await response.json()) as GeminiResponse;
  const text = (payload.candidates?.[0]?.content?.parts ?? [])
    .map((part) => (typeof part.text === 'string' ? part.text : ''))
    .join('')
    .trim();
  if (text.length === 0) {
    throw new InvalidAiOutputError('The AI response was empty.');
  }

  const withoutFences = text
    .replace(/^```(?:json)?\s*/i, '')
    .replace(/\s*```$/, '')
    .trim();
  try {
    return JSON.parse(withoutFences);
  } catch {
    throw new InvalidAiOutputError('The AI response was not valid JSON.');
  }
}

async function generateValidatedQuestions(
  apiKey: string,
  topic: string,
  expectedCount: number,
  excludedQuestions: string[],
): Promise<GeneratedQuestion[]> {
  const prompt = buildPrompt(topic, expectedCount, excludedQuestions);
  for (let attempt = 1; attempt <= 2; attempt += 1) {
    try {
      const raw = await requestFromGemini(apiKey, prompt);
      return parseAiQuestions(raw, expectedCount, excludedQuestions);
    } catch (error) {
      if (!(error instanceof InvalidAiOutputError)) throw error;
      logger.warn(`Attempt ${attempt} produced an invalid AI payload.`, error.message);
      if (attempt === 2) {
        throw new HttpsError(
          'internal',
          'The AI service returned invalid questions. Please try again.',
        );
      }
    }
  }
  throw new HttpsError(
    'internal',
    'The AI service returned invalid questions. Please try again.',
  );
}

/**
 * Limits repeated calls per teacher so a compromised account cannot drain the
 * AI quota. Usage documents are written with the Admin SDK only; clients have
 * no Firestore access to them.
 */
async function enforceUsageLimits(uid: string): Promise<void> {
  const db = getFirestore();
  const usageReference = db.collection('quiz_ai_usage').doc(uid);
  const now = Timestamp.now();
  const dayKey = new Date(now.toMillis()).toISOString().slice(0, 10);

  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(usageReference);
    const data = snapshot.data() ?? {};

    const lastRequestAt =
      data.lastRequestAt instanceof Timestamp ? data.lastRequestAt.toMillis() : 0;
    if (lastRequestAt > 0 && now.toMillis() - lastRequestAt < COOLDOWN_MS) {
      throw new HttpsError(
        'resource-exhausted',
        'Please wait a few seconds before generating again.',
      );
    }

    const usedToday =
      data.dayKey === dayKey && typeof data.requestCount === 'number'
        ? data.requestCount
        : 0;
    if (usedToday >= DAILY_LIMIT) {
      throw new HttpsError(
        'resource-exhausted',
        "You reached today's AI generation limit. Try again tomorrow.",
      );
    }

    transaction.set(
      usageReference,
      {
        lastRequestAt: now,
        dayKey,
        requestCount: usedToday + 1,
        updatedAt: FieldValue.serverTimestamp(),
      },
      { merge: true },
    );
  });
}

export const generateQuizQuestions = onCall(
  {
    secrets: [geminiApiKey],
    timeoutSeconds: 90,
    memory: '256MiB',
    maxInstances: 10,
    cors: true,
  },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError(
        'unauthenticated',
        'Sign in to generate quiz questions.',
      );
    }

    const db = getFirestore();
    const userSnapshot = await db.collection('users').doc(uid).get();
    if (userSnapshot.data()?.role !== 'teacher') {
      throw new HttpsError(
        'permission-denied',
        'Only teachers can generate quiz questions.',
      );
    }

    const data = request.data as Record<string, unknown> | null;
    const rawTopic = data?.topic;
    const topic = typeof rawTopic === 'string' ? rawTopic.trim() : '';
    if (topic.length < MIN_TOPIC_LENGTH || topic.length > MAX_TOPIC_LENGTH) {
      throw new HttpsError(
        'invalid-argument',
        `Describe the quiz topic in ${MIN_TOPIC_LENGTH}-${MAX_TOPIC_LENGTH} characters.`,
      );
    }

    const rawCount = data?.count;
    const expectedCount = rawCount === undefined ? 5 : rawCount;
    if (
      typeof expectedCount !== 'number' ||
      !Number.isInteger(expectedCount) ||
      expectedCount < 1 ||
      expectedCount > 5
    ) {
      throw new HttpsError(
        'invalid-argument',
        'The number of questions must be between 1 and 5.',
      );
    }

    const rawExcluded = data?.excludeQuestions;
    const excludedQuestions = Array.isArray(rawExcluded)
      ? rawExcluded
          .filter((value): value is string => typeof value === 'string')
          .map((value) => value.trim())
          .filter((value) => value.length > 0)
          .slice(0, 10)
      : [];
    if (excludedQuestions.some((value) => value.length > 300)) {
      throw new HttpsError(
        'invalid-argument',
        'One of the excluded questions is too long.',
      );
    }

    let apiKey: string;
    try {
      apiKey = geminiApiKey.value();
    } catch {
      throw new HttpsError(
        'failed-precondition',
        'AI generation is not configured on the server.',
      );
    }
    if (!apiKey) {
      throw new HttpsError(
        'failed-precondition',
        'AI generation is not configured on the server.',
      );
    }

    await enforceUsageLimits(uid);
    const questions = await generateValidatedQuestions(
      apiKey,
      topic,
      expectedCount,
      excludedQuestions,
    );

    logger.info('AI quiz questions generated.', {
      uid,
      count: questions.length,
      model: GEMINI_MODEL,
    });

    return { questions };
  },
);
