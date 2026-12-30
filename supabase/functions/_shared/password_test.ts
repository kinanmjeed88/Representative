// Run with: deno test --allow-read supabase/functions/_shared/password_test.ts
// Checks the shared policy and fails if either deployed Edge Function drifts
// from it. Each function is a single file so it can be deployed as one body.
import {
  isPasswordLongEnough,
  MIN_PASSWORD_LENGTH,
  PASSWORD_TOO_SHORT_MESSAGE,
} from "./password.ts";

const functionFiles = [
  "supabase/functions/account-manager/index.ts",
  "supabase/functions/main-account-settings/index.ts",
];

function assertEquals(actual: unknown, expected: unknown, label: string) {
  if (actual !== expected) {
    throw new Error(`${label}: expected ${String(expected)}, got ${String(actual)}`);
  }
}

Deno.test("minimum password length is 6", () => {
  assertEquals(MIN_PASSWORD_LENGTH, 6, "MIN_PASSWORD_LENGTH");
  assertEquals(
    PASSWORD_TOO_SHORT_MESSAGE,
    "Password must contain at least 6 characters",
    "message",
  );
});

Deno.test("5 characters are rejected", () => {
  assertEquals(isPasswordLongEnough("abcde"), false, "5 chars");
  assertEquals(isPasswordLongEnough(""), false, "empty");
});

Deno.test("exactly 6 characters are accepted", () => {
  assertEquals(isPasswordLongEnough("abcdef"), true, "6 chars");
});

Deno.test("longer passwords are accepted", () => {
  assertEquals(isPasswordLongEnough("abcdefgh"), true, "8 chars");
  assertEquals(isPasswordLongEnough("كلمة-مرور-طويلة-123"), true, "long arabic");
});

Deno.test("both Edge Functions enforce the same minimum (no drift)", async () => {
  for (const file of functionFiles) {
    const source = await Deno.readTextFile(file);
    if (!source.includes("const MIN_PASSWORD_LENGTH = 6;")) {
      throw new Error(`${file} does not enforce MIN_PASSWORD_LENGTH = 6`);
    }
    if (!source.includes("password.length >= MIN_PASSWORD_LENGTH")) {
      throw new Error(`${file} does not use the >= minimum check`);
    }
    if (/password\.length\s*<\s*8|at least 8 characters/.test(source)) {
      throw new Error(`${file} still contains the old 8-character rule`);
    }
  }
});
