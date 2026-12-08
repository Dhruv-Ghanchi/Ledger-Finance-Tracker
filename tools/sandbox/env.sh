# Sandbox backend environment: fake credentials only. Source before run_api.py.
# Override SBX_PG_HOST if Postgres is not on localhost (e.g. Docker inside WSL).
export ENVIRONMENT=development DATABASE_URL=postgresql+asyncpg://ledger:sbxpass@${SBX_PG_HOST:-127.0.0.1}:55432/ledger
export FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 GCLOUD_PROJECT=ledger-finance-app-49bdc FIREBASE_CREDENTIALS=
export CORS_ORIGINS=http://localhost:3100 ATLAS_MONGO_URL= GEMINI_API_KEY= GOOGLE_API_KEY= GROQ_API_KEY=
export RAZORPAY_KEY_ID=rzp_test_sandboxfake RAZORPAY_KEY_SECRET=sbx_fake_secret RAZORPAY_WEBHOOK_SECRET=sbx_whsec
export RAZORPAY_PLAN_MONTHLY=plan_sbx_m RAZORPAY_PLAN_YEARLY=plan_sbx_y
export SMTP_HOST=127.0.0.1 SMTP_PORT=2525 SMTP_USER=ledger@sandbox.test SMTP_PASSWORD=x CONTACT_EMAIL_TO=owner@sandbox.test
export SBX_PG_URL=postgresql://ledger:sbxpass@${SBX_PG_HOST:-127.0.0.1}:55432/ledger
export SBX_RZP_BASE=http://127.0.0.1:8766
