# Ledger sandbox E2E

Runs the whole stack locally with **no real credentials**: Postgres 16 in Docker, the
Firebase Auth emulator, a local SMTP sink and a fake Razorpay key. Three personas:
Asha (web only), Ravi (mobile only) and Meera (same account on web and phone).

| Suite | What it checks |
|---|---|
| `api_e2e.py` | ~120 API checks; every claim re-checked with SQL (auth, entries, summaries, categories, IOUs, exports + email, import, payments/webhooks, chat, profile, account deletion) |
| `web_e2e.js` | 21 Playwright checks on the real React app (register, add entry, tabs, categories, phone/tablet overflow, session) |
| `adb/` | helpers for driving the Android emulator by on-screen text (`ui`, `tapt`, `typ`, `shot`) |

Outputs (results JSON, captured mail, screenshots) go to `out/` (gitignored; override with `SBX_OUT`).

## Setup (once)

```bash
cd tools/sandbox
pip install -r requirements.txt      # plus the backend's own requirements
npm install && npx playwright install chromium
```

## Run

Each long-running service in its own terminal, from `tools/sandbox/`:

```bash
docker run -d --name ledger-sbx-pg -p 55432:5432 -e POSTGRES_USER=ledger -e POSTGRES_PASSWORD=sbxpass -e POSTGRES_DB=ledger postgres:16
npm run emulator                                   # Firebase Auth emulator on :9099
python smtp_sink.py out/mail 2525                  # SMTP sink
(source env.sh && cd ../../app/backend && python -m alembic upgrade head)  # schema; required on a fresh DB
source env.sh && python run_api.py ../../app/backend   # API on :8765

# web app on :3100 pointed at the sandbox
cd ../../app/frontend && PORT=3100 REACT_APP_BACKEND_URL=http://127.0.0.1:8765 REACT_APP_FIREBASE_AUTH_EMULATOR=127.0.0.1:9099 npm start
```

Then:

```bash
source env.sh && python api_e2e.py    # exit code 1 if any check fails
npm run web
```

Mobile sandbox build (Android emulator reaches the host via 10.0.2.2):

```bash
flutter build apk --debug --dart-define=BACKEND_URL=http://10.0.2.2:8765/api --dart-define=FIREBASE_AUTH_EMULATOR=10.0.2.2:9099
```

On Windows Git Bash set `MSYS_NO_PATHCONV=1` (adb) and `PYTHONIOENCODING=utf-8`.
`api_e2e.py` is not idempotent across database resets of seeded plans; drop the container to start clean.
