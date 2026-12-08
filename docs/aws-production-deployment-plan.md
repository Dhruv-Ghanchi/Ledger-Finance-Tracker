> **Superseded** by [aws-staging-deployment-plan.md](aws-staging-deployment-plan.md) (single-EC2 + Docker Compose, minimum-cost). Kept for reference.

# Ledger AWS Production Deployment Plan

**Status:** Prepared for DevOps review; no AWS resources have been created  
**Date:** 2026-12-05  
**Application:** Ledger Finance Tracker (React web, Flutter Android, FastAPI API, Firebase Auth, PostgreSQL migration, Razorpay)

## 1. Decisions and boundaries

- The application code is being moved from MongoDB Atlas to PostgreSQL. That engine decision is already made; the AWS database product is not yet approved.
- **Provisional database recommendation:** Aurora PostgreSQL Serverless for the PostgreSQL refactor. Compare Amazon RDS for PostgreSQL as the cost-conscious alternative before implementation. This is a proposal, not a resource selection or cost estimate.
- Proposed AWS hosting for review: static React site behind CloudFront, FastAPI container service on ECS Fargate behind an HTTPS load balancer, and a private managed PostgreSQL database. Firebase Auth and Razorpay remain external application services.
- No SMTP/mail server is part of this deployment. The existing contact form optionally sends outbound messages through configured SMTP credentials.
- AWS account access, region, account plan, budget limit, domain, and database service remain DevOps/owner decisions. Do not copy secrets into Git or this document.
- The AWS CLI is installed, but this session has no authenticated AWS identity. Do not bootstrap or deploy until the account and role are available and the DevOps reviewer approves the plan.

## 2. Important six-month Free Plan constraint

Do not treat “six months free” as a six-month production hosting guarantee. As checked on 2026-12-05, AWS's [Free Tier page](https://aws.amazon.com/free/) says a Free Plan account closes after six months or when its credits run out, whichever comes first. The [RDS Free Tier page](https://aws.amazon.com/rds/free/) describes Aurora PostgreSQL Serverless Free Plan limits of up to 4 ACUs and 1 GiB storage per cluster; standard RDS PostgreSQL Free Plan usage is limited to eligible micro instances. These limits may not fit actual data volume or load.

**Production gate:** Before public launch, the owner must decide whether to use the Paid Plan and set an approved spend limit, or keep the application non-production on the Free Plan. If choosing the Free Plan for evaluation, record the earlier of the account/credit cutoff and migrate or upgrade before it; do not wait until service is needed. Verify eligibility, eligible resources, and account-specific terms in the actual AWS account.

Cost review must include the steady-state period after credits, not just the first six months. Price the database, compute, load balancing, network egress/NAT, storage, logs/metrics, secrets, backups, DNS/TLS, and deployment artifacts in the chosen region. No estimate is included here because the region, AWS plan, database service, availability target, and workload measurements are not yet known.

## 3. Proposed deployment shape

```text
Web users ── HTTPS ── CloudFront ── private S3 origin (React build)
                              │
                              └── /api ── HTTPS load balancer
                                           └── ECS Fargate (FastAPI)
                                                ├── managed PostgreSQL (private)
                                                ├── Firebase Admin / Firebase Auth
                                                ├── Razorpay API + signed webhook
                                                ├── Gemini/Groq APIs (if enabled)
                                                └── optional outbound SMTP for contact form

Android app ── HTTPS ───────────────────────────┘
```

### Service responsibilities

| Component | Proposal | DevOps review points |
|---|---|---|
| Web | Build the existing React app and serve static files from a private S3 origin through CloudFront with Origin Access Control. Configure SPA route fallback, security response headers, and separate cache policy for `index.html` versus fingerprinted assets. | Domain/DNS ownership, ACM certificate, build-time Firebase/API/Razorpay variables, cache invalidation, CloudFront/WAF logging and cost. |
| API | Containerize FastAPI and run it on ECS Fargate behind an HTTPS load balancer. Start with one task in staging; decide production task count and AZ coverage based on availability and cost requirements. | Task sizing from load tests; private/public subnet layout; outbound egress required for Firebase, Razorpay, AI providers, and optional SMTP; task roles and logs. |
| Database | Aurora PostgreSQL Serverless is the provisional recommendation; RDS for PostgreSQL is the alternative for review. Keep it private and permit inbound PostgreSQL only from the API task security group. | Confirm support for the exact SQLAlchemy/asyncpg configuration, availability, backup/restore objectives, free-plan limits, storage growth, and paid steady-state cost. |
| Identity/payments | Keep Firebase Auth and Razorpay. Configure exact web origins and mobile production API URL; use separate test/live Razorpay credentials and webhook secrets. | Firebase authorized domains and Android package/SHA setup; Razorpay plans, live activation, signature validation and renewal/cancellation events. |
| Secrets | Inject runtime secrets from Secrets Manager (or an approved equivalent), not image layers, Git, build logs, or plaintext task definitions. `GEMINI_API_KEY` is currently required at API import/startup; Firebase Admin credentials are required in production. Razorpay keys, plan IDs, and webhook secret are required for live subscriptions. | Restrict task execution role to named secrets; rotate by deploying new tasks; separate staging and production secrets. |
| Infrastructure | Use reviewed infrastructure-as-code. CDK is a candidate because none is currently present; DevOps may select the team standard instead. Isolate database state in a protected stack and inspect every change with a diff before deployment. | Bootstrap only after account, region, least-privilege deploy role and approval are in place. Never use CDK hotswap/express deployment for production. |
| CI/CD | Add PR checks and a staging deploy first. DevOps to select GitHub Actions with OIDC or AWS CodePipeline/CodeConnections. Do not use long-lived AWS access keys in CI. | The repo currently has no deployment pipeline configuration. If CodePipeline is chosen, scope repository/branch access and complete the source connection authorization in AWS Console. |

## 4. Preparation completed in this repository

- Added a non-root Python 3.11 API container image and a backend `.dockerignore`; the image starts in production mode and expects production configuration.
- Added `/health/live` and `/health/ready`. Readiness checks database connectivity, returns 503 if it is unavailable, and does not expose database details.
- Added focused health-check tests.
- Corrected the environment example: the Razorpay webhook already fails closed if payment credentials or the webhook secret are missing; it does not accept unsigned requests.
- Corrected the mobile configuration comment: its current defaults target the Render API and a Razorpay **test** key. Android production builds must explicitly set `BACKEND_URL` and `RAZORPAY_KEY_ID` through build-time configuration.
- Existing PostgreSQL/Alembic migration and Atlas-import tooling remain unrun against live data. The API does not auto-run schema migrations at startup; deployment must run `alembic upgrade head` as a controlled one-off job before rolling out API tasks.

## 5. Release and migration sequence

### Phase A — DevOps review and account preparation

1. Approve the AWS account plan (including the Free Plan closure/credit cutoff), region, spend ceiling, domain, production availability target, and database service.
2. Set up MFA and a least-privilege human/CI role; use OIDC/federated access rather than static IAM keys. Enable billing alerts before creating resources.
3. Confirm the chosen region supports the approved database and compute configuration. Review the infrastructure design, network egress, backup policy, and projected post-credit costs.
4. Approve the infrastructure-as-code tool, stateful-resource deletion protections, naming/tagging, secret ownership, and break-glass procedure.

### Phase B — Build and staging

1. Build the API container from `app/backend`; scan it and pin/review dependency versions. Confirm its runtime user is non-root and no `.env` or test data enters the image.
2. Create staging resources through reviewed IaC. Keep the database private; restrict the API security group and TLS ingress.
3. Put staging values in the approved secret store: PostgreSQL URL, Firebase Admin credentials, `GEMINI_API_KEY`, Razorpay test credentials/plan IDs/webhook secret, optional Groq fallback key, and optional SMTP credentials.
4. Run `alembic upgrade head` as a one-off staging task, then deploy the API. Configure load-balancer health checks to `/health/ready`; use `/health/live` only for container liveness.
5. Build the web client with its staging API URL and Firebase settings. Verify SPA deep links, CORS, registration/login, Google sign-in, trial grant, promo outcomes, and sign-out.
6. Build Android with `--dart-define=BACKEND_URL=<staging-api>/api` and the Razorpay **test** key. Verify install/upgrade, app restart session persistence, Google/email auth, registration, promo handling, subscription checkout, and API error states.
7. Test Razorpay test-mode subscription creation, webhook signature verification, payment confirmation, renewal/cancel events, idempotency, and entitlement expiration. Do not use live payment credentials for these tests.

### Phase C — Atlas to PostgreSQL cutover rehearsal

1. Take and retain an Atlas backup/export; rehearse the importer against a disposable PostgreSQL database.
2. Run importer dry-run and inspect every precision/ownership/duplicate finding. Apply only with the importer’s explicit backup and quiesced-source confirmations.
3. Compare users, categories, transactions, debts, invoices, promo redemptions, payment/subscription records, and per-user monetary totals. Record reconciliation evidence and database restore evidence.
4. Rehearse a write freeze, final import, API connection switch, smoke test, and rollback. Do not run dual writes unless a separately reviewed dual-write/reconciliation design is implemented.
5. Keep Atlas available read-only through the agreed rollback window. Define how to reconcile any PostgreSQL writes if rollback is needed; switching the API back to Atlas alone would otherwise lose new writes.

### Phase D — Public production release

1. Confirm the AWS account will remain active beyond the Free Plan/credit cutoff; upgrade to the Paid Plan before relying on it for live customers if required by the selected account plan.
2. Configure production domain, TLS, exact CORS origins, Firebase authorized domains, live Razorpay keys/plans/webhook secret, and production mobile build definitions.
3. Take a final source backup; stop writes for the approved cutover window; import and reconcile; run Alembic; deploy API; then publish the static web build and Android release.
4. Verify signup, first-time 180-day trial, promo codes, Google/email auth, session restart, all subscription entitlements, payment webhook, data CRUD/export, contact form, error handling, and account deletion.
5. Monitor errors, latency, task health, database connections/storage, backup status, and billing alerts during hypercare. Keep the previous API image and rollback instructions available.

## 6. Required automated gates and operational checks

- Pull request: backend offline tests; frontend tests and production build; Flutter tests and analysis; container build; migration tests against PostgreSQL (not just SQLite); dependency and image vulnerability scans.
- Pre-production: authenticated web/API smoke tests; Android staging smoke tests; Razorpay test-mode webhook tests; backup restore; data reconciliation; load ramp tests. Treat 1,000 as registered users—not a concurrency forecast. Measure several concurrency steps, response latency, error rate, DB connections, memory, and cost.
- Production alarms: API 5xx/latency/healthy task count; database availability/connections/storage/CPU; failed migration/deploy; backup failure; billing threshold. Logs must not include tokens, credentials, full financial records, or payment secrets. Review WAF rate-based rules and managed rules, DDoS protections, and access logging for public web/API traffic; log destinations must be encrypted and access-restricted.
- Define and approve RPO/RTO, backup retention, restore frequency, incident owner, maintenance/cutover notice, and rollback authority before public launch.
- Replace the contact route’s process-local rate limiter before scaling beyond one API task; it is not shared across replicas. Do not deploy a mail server—the app only performs optional outbound SMTP for its contact form.

## 7. Known open decisions for DevOps

- AWS account plan and what happens at the six-month/credit cutoff.
- Region and domain; approved monthly spend ceiling and post-credit estimate.
- Aurora PostgreSQL Serverless versus RDS for PostgreSQL; production HA, backup retention, and restore objectives.
- ECS task count/AZs, subnet/egress design, and staging/production isolation.
- IaC and CI/CD standard.
- Whether contact-form email remains enabled and which SMTP provider/account owns it.
- Measured load-test concurrency steps and the resulting capacity/scaling thresholds.

## References

- [AWS Free Tier](https://aws.amazon.com/free/) and [AWS RDS Free Tier](https://aws.amazon.com/rds/free/) — checked 2026-12-05; verify again against the actual account.
- [Aurora PostgreSQL documentation](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/Aurora.AuroraPostgreSQL.html).
- [ECS security best practices](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/security-tasks-containers.html).
- [Amazon S3 pricing](https://aws.amazon.com/s3/pricing/) — storage, requests, and data transfer are cost dimensions to include in the estimate.
