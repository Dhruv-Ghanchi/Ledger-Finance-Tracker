# Handoff - 2026-12-07 (session 4: sandbox E2E)

**Task:** 3-persona sandbox E2E (web user, mobile user, hybrid user), fix everything found · **OneFlow:** none (no matching project)
**Repo / branch:** d:\expense tracker @ v2 · **Uncommitted:** all work from sessions 2-4 (no commit/push without explicit OK)

## Sandbox (how it was run)

- Postgres 16 in Docker (`ledger-sbx-pg`), Firebase Auth emulator :9099, local SMTP sink :2525, fake Razorpay key, API :8765, web dev server :3100, Android AVD `Pixel_7` (SDK at D:\Android\Sdk). No real SMTP/Firebase/Razorpay/Gemini credentials used.
- Mobile sandbox build: `flutter build apk --debug --dart-define=BACKEND_URL=http://10.0.2.2:8765/api --dart-define=FIREBASE_AUTH_EMULATOR=10.0.2.2:9099`
- Harness scripts (e2e.py 120 API checks, web_e2e.js 21 Playwright checks, adb helpers) lived in the session scratchpad, not the repo.
- Git Bash + adb/python: set `MSYS_NO_PATHCONV=1` and `PYTHONIOENCODING=utf-8`.

## Results (final)

- Sandbox API E2E 120/120 · web Playwright 21/21 · backend pytest 83 (`-m "not live"`) · web jest 20/20 (`npm test`, not react-scripts: needs craco `@/` alias) · flutter test 19/19, analyze clean.
- Device-verified: sign-up (+promo), sign-in/out, entries add/edit/swipe-delete, IOUs, categories, profile, back navigation, account switching.

## Most serious bugs found and fixed

- Every new sign-up returned 500 on Postgres (preset categories flushed before the user row: FK). SQLite tests missed it because SQLite does not enforce FKs by default.
- Mobile showed the previous account's balances/entries after switching users (cached Riverpod providers). Data, tab and workspace providers now depend on the signed-in uid.
- Promo sign-up race on mobile could show "trial" instead of the redeemed plan.
- Emailed exports were double base64 (unopenable); Razorpay `subscription.charged` read the wrong payload and `payment.captured` could blank the plan.
- Oversize/invalid input returned 500 instead of 422 (profile, entries, categories, debts, export email header injection).
- Full list: tests/test_sandbox_regressions.py (backend) and app/mobile/test/widget_test.dart.

## Next

1. Branch decision + commit/push only with explicit OK (suggested: one v2 branch, separate commits backend/web/mobile, tags web-vX / mobile-vX)
2. Pick staging domain -> mobile release BACKEND_URL, CORS regex in main.py, Caddyfile
3. DONE (session 5): mobile sign-up has first/last name, confirm-password, terms checkbox; scrim tap / back on a half-filled entry or IOU sheet asks "Discard changes?". Still open: drag-down on a sheet still discards (Flutter's drag close skips PopScope); terms text is not tappable (no url_launcher); web's optional phone field not on mobile
4. DONE (session 5): Groq default is now `openai/gpt-oss-120b` (DEFAULT_GROQ_MODEL in chat/routes.py); live Groq test passes
5. Consider moving the sandbox harness into the repo (e.g. tools/sandbox/) so it is repeatable in CI

## Watch out

- Gemini "not used for training" only holds on the paid tier; the privacy page claim depends on billing being enabled
- Live chat tests hit real Gemini/Groq with backend/.env keys: always run pytest with `-m "not live"` unless you mean it
- aws-mcp failed to connect: run `aws login`
