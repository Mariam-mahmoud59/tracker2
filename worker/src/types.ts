export interface Env {
  FIREBASE_PROJECT_ID: string;
  FIREBASE_SERVICE_ACCOUNT_JSON: string;
  GEMINI_API_KEY: string;
  GEMINI_MODEL?: string;
  ALLOWED_ORIGINS?: string;
  CRON_SECRET?: string;
}

export type Role = 'teacher' | 'student';

export interface AuthUser {
  uid: string;
  email?: string;
  role: Role;
}

export interface ApiErrorBody {
  error: {
    code: string;
    message: string;
  };
}
