import { authErrorMessage } from "./authErrors";

test("maps known Firebase codes to plain language", () => {
  expect(authErrorMessage({ code: "auth/invalid-credential" })).toBe("Email or password is incorrect.");
  expect(authErrorMessage({ code: "auth/email-already-in-use" })).toMatch(/already exists/);
});

test("falls back without leaking the raw Firebase message", () => {
  const msg = authErrorMessage({ code: "auth/internal-error", message: "Firebase: Error (auth/internal-error)." });
  expect(msg).toBe("Sign-in failed. Please try again.");
  expect(msg).not.toMatch(/Firebase/);
});

test("stays silent when the user closes the Google popup", () => {
  expect(authErrorMessage({ code: "auth/popup-closed-by-user" })).toBeNull();
});
