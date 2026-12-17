import type { Env } from '../types';
import { HttpError } from './http';

const GEMINI_ENDPOINT = 'https://generativelanguage.googleapis.com/v1beta/models';
const DEFAULT_GEMINI_MODEL = 'gemini-3.5-flash-lite';
const REQUEST_TIMEOUT_MS = 25_000;

type GeneratedQuestion = {
  question: string;
  options: string[];
  correctIndex: number;
};

type GeminiResponse = {
  candidates?: Array<{ content?: { parts?: Array<{ text?: unknown }> } }>;
};

class InvalidAiOutputError extends Error {}

const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    questions: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          question: { type: 'STRING' },
          options: { type: 'ARRAY', items: { type: 'STRING' } },
          correctIndex: { type: 'INTEGER' },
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

function buildPrompt(topic: string, expectedCount: number, excludedQuestions: string[]): string {
  const lines = [
    `Create exactly ${expectedCount} multiple-choice questions for a class quiz.`,
    '',
    'Requirements:',
    '- Each question has exactly four distinct answer options.',
    '- Exactly one option is correct.',
    '- Return the correct option as a zero-based index (0-3) in "correctIndex".',
    '- Do not include explanations, hints, or extra text.',
    '- Questions and options must be self-contained and unambiguous.',
    '- Write the questions in the same language as the topic.',
  ];
  if (excludedQuestions.length > 0) {
    lines.push('- Do not reuse or paraphrase these existing questions:', ...excludedQuestions.map((q) => `  * ${q}`));
  }
  lines.push('', 'Teacher topic / description:', topic);
  return lines.join('\n');
}

function parseAiQuestions(raw: unknown, expectedCount: number, excludedQuestions: string[]): GeneratedQuestion[] {
  if (raw === null || typeof raw !== 'object') throw new InvalidAiOutputError('The AI response is not an object.');
  const questionsValue = (raw as { questions?: unknown }).questions;
  if (!Array.isArray(questionsValue) || questionsValue.length !== expectedCount) {
    throw new InvalidAiOutputError(`The AI response did not contain exactly ${expectedCount} questions.`);
  }
  const seenQuestions = new Set<string>();
  const excluded = new Set(excludedQuestions.map(normalize));
  return questionsValue.map((entry) => {
    if (entry === null || typeof entry !== 'object') throw new InvalidAiOutputError('A question is not an object.');
    const candidate = entry as { question?: unknown; options?: unknown; correctIndex?: unknown };
    if (typeof candidate.question !== 'string') throw new InvalidAiOutputError('A question is missing its text.');
    const question = candidate.question.trim();
    if (question.length < 5 || question.length > 300) throw new InvalidAiOutputError('A question has an invalid length.');
    const questionKey = normalize(question);
    if (seenQuestions.has(questionKey) || excluded.has(questionKey)) {
      throw new InvalidAiOutputError('The AI returned a duplicate question.');
    }
    seenQuestions.add(questionKey);

    if (!Array.isArray(candidate.options) || candidate.options.length !== 4) {
      throw new InvalidAiOutputError('A question does not have four options.');
    }
    const options = candidate.options.map((option) => {
      if (typeof option !== 'string') throw new InvalidAiOutputError('An option is not text.');
      const trimmed = option.trim();
      if (trimmed.length === 0 || trimmed.length > 200) throw new InvalidAiOutputError('An option has an invalid length.');
      return trimmed;
    });
    if (new Set(options.map(normalize)).size !== 4) throw new InvalidAiOutputError('A question has duplicate options.');

    if (typeof candidate.correctIndex !== 'number' || !Number.isInteger(candidate.correctIndex) || candidate.correctIndex < 0 || candidate.correctIndex > 3) {
      throw new InvalidAiOutputError('A correct answer index is invalid.');
    }
    return { question, options, correctIndex: candidate.correctIndex };
  });
}

function normalizeModelName(value: string | undefined): string {
  const trimmed = value?.trim();
  if (!trimmed) return DEFAULT_GEMINI_MODEL;
  // Accept either "gemini-..." or "models/gemini-..." without double-prefixing.
  return trimmed.startsWith('models/') ? trimmed.slice('models/'.length) : trimmed;
}

async function requestFromGemini(env: Env, prompt: string): Promise<unknown> {
  const apiKey = env.GEMINI_API_KEY;
  if (!apiKey) throw new HttpError(503, 'failed-precondition', 'AI generation is not configured on the server.');
  const model = normalizeModelName(env.GEMINI_MODEL);
  const url = `${GEMINI_ENDPOINT}/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(apiKey)}`;

  let response: Response;
  try {
    response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        systemInstruction: {
          parts: [{ text: 'You are an exam author who only writes clear multiple-choice questions. You always follow the requested output format.' }],
        },
        contents: [{ role: 'user', parts: [{ text: prompt }] }],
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
      throw new HttpError(504, 'deadline-exceeded', 'The AI service took too long to respond. Please try again.');
    }
    console.error('AI generation request failed', error);
    throw new HttpError(503, 'unavailable', 'Could not reach the AI service. Please try again.');
  }

  if (!response.ok) {
    const details = (await response.text()).slice(0, 500);
    console.error(`AI service returned HTTP ${response.status}.`, details);
    if (response.status === 429) {
      throw new HttpError(429, 'resource-exhausted', 'The AI service is busy or its quota was reached. Please try again later.');
    }
    if (response.status >= 500) throw new HttpError(503, 'unavailable', 'The AI service is temporarily unavailable. Please try again.');
    throw new HttpError(500, 'internal', 'The AI service rejected the request. Check server configuration.');
  }

  const payload = (await response.json()) as GeminiResponse;
  const text = (payload.candidates?.[0]?.content?.parts ?? [])
    .map((part) => (typeof part.text === 'string' ? part.text : ''))
    .join('')
    .trim();
  if (!text.length) throw new InvalidAiOutputError('The AI response was empty.');
  const withoutFences = text.replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '').trim();
  try {
    return JSON.parse(withoutFences);
  } catch {
    throw new InvalidAiOutputError('The AI response was not valid JSON.');
  }
}

export async function generateValidatedQuestions(
  env: Env,
  topic: string,
  expectedCount: number,
  excludedQuestions: string[],
): Promise<GeneratedQuestion[]> {
  const prompt = buildPrompt(topic, expectedCount, excludedQuestions);
  for (let attempt = 1; attempt <= 2; attempt++) {
    try {
      const raw = await requestFromGemini(env, prompt);
      return parseAiQuestions(raw, expectedCount, excludedQuestions);
    } catch (error) {
      if (!(error instanceof InvalidAiOutputError)) throw error;
      console.warn(`Attempt ${attempt} produced invalid AI payload`, error.message);
      if (attempt === 2) throw new HttpError(502, 'internal', 'The AI service returned invalid questions. Please try again.');
    }
  }
  throw new HttpError(502, 'internal', 'The AI service returned invalid questions. Please try again.');
}

export type { GeneratedQuestion };
