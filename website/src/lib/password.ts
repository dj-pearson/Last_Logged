/** The sign-up rules in both apps. Source: AuthViewModel.swift and AuthViewModel.kt. */
export const passwordRules = [
  { id: 'length', label: 'At least 8 characters', test: (p: string) => p.length >= 8 },
  { id: 'upper', label: 'An uppercase letter (A to Z)', test: (p: string) => /[A-Z]/.test(p) },
  { id: 'lower', label: 'A lowercase letter (a to z)', test: (p: string) => /[a-z]/.test(p) },
  { id: 'number', label: 'A number', test: (p: string) => /[0-9]/.test(p) },
];

/** Supabase Auth refuses anything longer, because bcrypt ignores the rest. */
export const PASSWORD_MAX_BYTES = 72;
