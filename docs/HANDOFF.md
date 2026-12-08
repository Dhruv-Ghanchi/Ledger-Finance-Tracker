# Handoff - 2026-12-09 (session 8)
**Branch:** v2, pushed to origin. Session 7: 25fdf43 (backend), 4e12972 (web), 5ae5258 (mobile), ea01327 (chore). Session 8: db10cac (backend), f8f0453 (web), acb223e (mobile), plus this chore commit. `app/backend/test_motor.py` and `info.txt` are not ours: leave them untracked.
**Status:** code-complete for go-live. Everything left is in the go-live checklist below and needs the owner's accounts or keys first (AWS next, then Razorpay test/live keys, Firebase template, Play Store).
**Tests:** backend `pytest -m "not live"` 114 passed · sandbox API E2E 136/136 · web jest 35/35 · web E2E 32/32 · flutter test 34/34 · mobile on emulator: sign-up → verify (automatic) → subscribe → premium all pass.

## Session 8: sandbox E2E of sign-up → verify email → subscribe → premium
- **Razorpay stub:** `tools/sandbox/fake_razorpay.py` stands in for the Razorpay API, because no Razorpay test keys exist yet. It covers customers and subscriptions (create, fetch, cancel), plus a simulated checkout that returns a correctly signed payment. `run_api.py` points the real razorpay client at it through `SBX_RZP_BASE` (set in env.sh).
- **API phase P11, 16 checks.** It covers the whole purchase journey:
  - unverified users are blocked, and the real emulator verify link opens access;
  - an expired trial blocks premium features;
  - subscribe and verify work, and forged or replayed checkouts are refused;
  - a second subscribe gets 409, and late webhooks never shorten paid time;
  - cancel keeps paid time, and a resubscribe starts billing at the current expiry.
- **Web E2E:** W3 now covers the verify screen. W15-W19 pay through the real Subscription page, with Razorpay's checkout.js swapped for the stub.
- **Mobile (Pixel_7 AVD).** These steps passed on the device:
  - sign-up shows the Verify screen;
  - the verify screen waits until the link is opened, then lands on home (see the next section);
  - an expired trial shows "Trial ended";
  - Monthly opens the native Razorpay checkout with the server key and a real subscription id;
  - closing checkout resets the sheet;
  - after payment and verify, home shows "Active, renews …" and KOIN opens.
  The native success callback needs real Razorpay test keys.
- **Fixed:** an abandoned (unpaid, `created`) checkout counted as the user's latest subscription, so the paid subscription's cancel and halt webhooks were ignored. `_is_latest_subscription` now skips `created` rows. Test added.
- **Fixed (harness):** `api_results.json` was never written because the write came after `return`.
- **Not changed (product call):** web hides the upgrade buttons while the trial is active (mobile shows them).

### Automatic email verification (owner request: no "I've verified" button)
- **No button anymore.** The verify screen (web and mobile) checks every 3 s, and again when the tab or app comes back into view. Once the email link has been opened on any device, the app continues by itself with "Email verified. Welcome to Ledger!". A poll only reloads the Firebase user; the token refresh and re-render happen only once the address is verified.
- **New web page `/auth/action`** (`app/frontend/src/pages/Auth/AuthAction.jsx`) handles every Firebase email link:
  - `verifyEmail`: verifies, then goes straight to the dashboard if signed in in that browser; otherwise it says "Email verified" and tells app users to go back to the app;
  - `resetPassword`: an in-app new-password form;
  - `recoverEmail`: undoes an email change;
  - expired or reused links get a plain explanation.
- **Until the template action URL is set** (go-live item 3), web verification emails carry a continue URL to `/dashboard`, so Firebase's hosted page offers "Continue" back into Ledger.
- **Tests:** web jest adds VerifyEmail polling and AuthAction tests. Flutter adds `test/verify_email_test.dart`, which caught and fixed an overflow on the waiting row. Web E2E W3.1–W3.6 cover no button; link in a second tab → dashboard; the waiting tab advancing by itself; a reused link; password reset via `/auth/action`. On the device, after the link was opened from the host, the app went from Verify to home with no taps.

## Done this session
- **Payments (Razorpay) hardening.** Access is granted only from Razorpay's own data: a signed webhook, or the new `POST /api/payments/verify`, which checks the signature, checks the subscription belongs to the caller, then fetches it from Razorpay. Other changes:
  - `/subscribe` returns `key_id`, so clients never ship their own key.
  - `/subscribe` returns 409 while a previous payment is still confirming, which prevents double billing.
  - A resubscribe during a paid period starts at the current expiry.
  - Finite `total_count`.
  - Late, stale or other-subscription webhooks can't shorten or cut off access. Halted subscriptions lose access.
  - Production logs an error if Razorpay is missing or still on test keys.
- **Email verification.** Email/password accounts get 403 `email_not_verified` on feature routes until verified. Sync and delete-account stay open, and Google accounts count as verified. Web and mobile send the email at sign-up and show a "Verify your email" screen (resend with a 60s cooldown, an "I've verified" button, and an automatic re-check on focus/resume).
- **Inactive accounts.** `deactivate_inactive_users.py`:
  - Sends a warning email at 76 days inactive and deletes at 90 days, and only after the warning had at least 14 days.
  - Never deletes paid, lifetime or still-paid-up users, or anyone who has ever paid.
  - `users.last_active` is touched on API calls at most every 6h.
  - Dry run by default.
- **KOIN partner card.** The mobile card is tappable (call, email, website, map), carries a "LEDGER PARTNER" badge, and the Android manifest has `<queries>` for these intents.
- **Mobile app feel.**
  - Tabs stay alive: lazy IndexedStack keeps scroll position and search state.
  - Long-press `+` opens Add Entry directly.
  - Activity search has a screen-reader label.
  - Profile asks before you leave with unsaved changes and has a 48dp camera button.
  - Snackbars now use the shared root toasts, so they show above sheets.
  - The splash, single router, Android Back and pull-to-refresh were already done.
- **Design review P2/P3.** All of them are applied; see the status line in docs/design-review-agy-2026-12.md.
- **Sandbox.** Emulator sign-ups are marked verified through the emulator admin API, so the E2E runs pass the new gate.

## Go-live checklist (Claude executes at go-live; owner only supplies accounts, KYC and keys)
1. Run `alembic upgrade head` (new migration `b7d2e41c9f10`, `users.inactivity_warned_at`).
2. Razorpay dashboard webhook URL: `https://<api>/api/payments/webhook`. Enable the events listed in `app/backend/.env.example`, and switch to `rzp_live_` keys with live plans.
3. Firebase console: Authentication > Templates. Set the sender name, then under any template choose "Customize action URL" and set it to `https://<web domain>/auth/action`. It applies to all templates (verify, password reset, email change), and `/auth/action` handles them all. Also add the web domain under Authentication > Settings > Authorized domains, because the verification continue URL needs it. Then send myself a real verification and reset email and click through both.
4. Schedule `python deactivate_inactive_users.py --confirm` daily (cron or scheduled task). It needs SMTP configured, because no email means no deletion.
5. Mobile release builds: `--dart-define=RAZORPAY_KEY_ID=...` is optional, since the server key is used. The test-key default was removed.
6. Price labels: web and mobile hard-code ₹11/month and ₹51/year. Make them match the live Razorpay plan amounts, or show the plan amount from the API.
7. Before live keys, run one real Razorpay **test-mode** pass. The owner creates test keys and two test plans; I put them in a local `.env` and run checkout end to end on web and on the device, including the native success callback and the webhook through a tunnel.
8. iOS (later): `firebase_options.dart` already holds the iOS config, so Firebase starts without `GoogleService-Info.plist`. Before an iOS release, download that plist from the Firebase console into `ios/Runner/` and add its `REVERSED_CLIENT_ID` as a URL scheme in `Info.plist` for Google sign-in.

## Deferred by the owner (not pending)
- AWS deploy and the Play Store listing resume when the products are market-ready.
- The v2 to main PR is the owner's call.
