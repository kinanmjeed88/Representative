// Minimum password length, unified with the Flutter app (lib/password_policy.dart).
export const MIN_PASSWORD_LENGTH = 6;

export const PASSWORD_TOO_SHORT_MESSAGE =
  `Password must contain at least ${MIN_PASSWORD_LENGTH} characters`;

export function isPasswordLongEnough(password: string): boolean {
  return password.length >= MIN_PASSWORD_LENGTH;
}
