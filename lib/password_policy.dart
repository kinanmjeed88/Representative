/// Minimum password length, unified across the app and both Edge Functions
/// (`supabase/functions/_shared/password.ts`). Must stay at 6.
const int kMinPasswordLength = 6;

/// True when [password] satisfies the minimum length. Length is counted in
/// UTF-16 code units, which matches JavaScript's `String.length` used by the
/// Edge Functions, so the app and the server accept exactly the same inputs.
bool isPasswordLongEnough(String password) =>
    password.length >= kMinPasswordLength;

/// Arabic message shown for a password that is too short.
const String passwordTooShortMessage =
    'كلمة المرور $kMinPasswordLength أحرف على الأقل.';
