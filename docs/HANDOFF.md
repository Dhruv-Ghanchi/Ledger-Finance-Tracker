# Handoff - 2026-12-09 (session 7)
**Branch:** v2 · **Uncommitted:** all session-7 work below (awaiting the owner's OK to commit as split commits). `app/backend/test_motor.py` and `info.txt` are not ours: leave them untracked.
**Tests:** backend `pytest -m "not live"` 113 passed · web jest 30/30 · `flutter analyze` clean · `flutter test` 33/33.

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
3. Firebase console: Authentication > Templates > Email address verification. Set the sender name and action URL.
4. Schedule `python deactivate_inactive_users.py --confirm` daily (cron or scheduled task). It needs SMTP configured, because no email means no deletion.
5. Mobile release builds: `--dart-define=RAZORPAY_KEY_ID=...` is optional, since the server key is used. The test-key default was removed.
6. iOS (later): `firebase_options.dart` already holds the iOS config, so Firebase starts without `GoogleService-Info.plist`. Before an iOS release, download that plist from the Firebase console into `ios/Runner/` and add its `REVERSED_CLIENT_ID` as a URL scheme in `Info.plist` for Google sign-in.

## Deferred by the owner (not pending)
- AWS deploy and the Play Store listing resume when the products are market-ready.
- The v2 to main PR is the owner's call.
