import { HttpError } from './http';

export function asString(value: unknown, field: string): string {
  if (typeof value !== 'string') throw new HttpError(400, 'invalid-argument', `${field} is required.`);
  return value;
}

export function asTrimmedString(value: unknown, field: string): string {
  return asString(value, field).trim();
}

export function isFiniteNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value);
}

export function parseDate(value: unknown): Date | null {
  if (typeof value === 'string') {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  // Firestore REST timestamp may come back as string; we normalize above.
  return null;
}

export function requireIsoDate(value: unknown, field: string): Date {
  const d = parseDate(value);
  if (!d) throw new HttpError(500, 'internal', `${field} is invalid.`);
  return d;
}

export function clampInt(value: unknown, min: number, max: number, field: string): number {
  if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) {
    throw new HttpError(400, 'invalid-argument', `${field} must be an integer between ${min} and ${max}.`);
  }
  return value;
}
