# Ledger API: AWS staging deployment plan (minimum-cost)

**Status:** proposal for DevOps review · **Supersedes:** `aws-production-deployment-plan.md` (ECS + Aurora; too expensive for a 6-month free-plan staging run)

## 1. Goal and constraints

| Item | Decision |
|---|---|
| Purpose | Staging for real test users, about 6 months, then move to another provider |
| Budget | Stay within AWS Free-plan credits (new accounts: sign-up credits, about $100–200; **verify on the account's Free Tier page**) |
| Region | The project's selected Region only (expected `ap-south-1`, Mumbai; confirm in AWS Settings → View all projects → Overview → Additional info → Region) |
| Runtime | Docker; deploy on every push to the `staging` branch via GitHub Actions |
| Portability | Nothing AWS-proprietary in the app path: plain Docker images, plain Postgres, `pg_dump` backups |

## 2. Architecture

```
 Users ─► Vercel (React web, unchanged, free)
   │            │ HTTPS API calls
   ▼            ▼
 Flutter app ─► api.<domain>  (Elastic-IP-less public IPv4, DNS A record)
                  │
        ┌─────────┴──────────── EC2 t4g.small (2 vCPU ARM, 2 GB + 2 GB swap), 20 GB gp3 ────┐
        │  docker compose:                                                                  │
        │   caddy  :80/:443  auto-HTTPS (Let's Encrypt) ─► api :8000 (FastAPI, 2 workers)  │
        │   db     Postgres 16 (internal network only, volume on EBS)                         │
        │  systemd timers: nightly backup · expire.py · inactivity report (dry-run)          │
        └──────────────────────────────────────────┬──────────────────────────────────────────┘
                                                   │ pg_dump nightly
                                                   ▼
                                     S3 bucket (backups + deploy bundle, 14-day expiry)

 GitHub push (staging) ─► Actions: test → build arm64 image → GHCR (free)
                                   → OIDC role → S3 (bundle) → SSM Run Command → deploy.sh on EC2
```

**Why this shape (and not ECS/Fargate/RDS/ALB):** each of those is billed per hour even when idle. An ALB is about $16+/month and a NAT gateway about $32+/month, and RDS costs more than the whole proposed host. One instance running Compose keeps the bill to the instance, its disk and its IPv4 address. The trade-off is a single point of failure, which is acceptable for staging and is covered by nightly off-box backups and a rebuild runbook (§8).

**External services unchanged:** Firebase Auth, Razorpay (test mode on staging), Gemini/Groq, SMTP, and the Vercel frontend.

## 3. Estimated monthly cost (ap-south-1, on-demand list prices; confirm in the AWS Pricing Calculator)

| Resource | Size | ≈ USD / month |
|---|---|---|
| EC2 t4g.small | 730 h | 8–12 |
| EBS gp3 | 20 GB | ~2 |
| Public IPv4 address | 1 | ~3.7 |
| S3 | < 2 GB backups | < 0.10 |
| SSM Run Command, Parameter Store (standard), CloudWatch basic metrics + 2 alarms, IAM, OIDC | | 0 |
| Data transfer out | < 100 GB (free allowance) | 0 |
| **Total** | | **≈ $14–18 / month ≈ $85–110 for 6 months** |

**Explicitly not used (cost traps):** NAT Gateway, ALB/NLB, RDS/Aurora, ECS/EKS, Secrets Manager ($0.40/secret), interface VPC endpoints, CloudWatch Logs agent shipping, extra Elastic IPs, Lambda@Edge, cross-Region anything.

**Cheaper option if credits run short:** t4g.micro (1 GB), about $4/month less. Not recommended: OCR imports plus Postgres plus 2 API workers will swap heavily in 1 GB.

## 4. Security model

- **No SSH.** Port 22 is closed; shell access only via SSM Session Manager (logged, IAM-controlled).
- **Security group inbound:** 80 and 443 from 0.0.0.0/0 only (80 is needed for the Let's Encrypt challenge and redirects to 443). Postgres is never published.
- **No AWS keys in GitHub.** Actions assumes an IAM role via OIDC, restricted to this repo's `staging` environment.
- **Secrets** in SSM Parameter Store `SecureString` under `/ledger/staging/*`. They are written to `/opt/ledger/.env` (mode 600) at deploy time and are never in git or the image.
- **Container:** runs as a non-root user (uid 10001); API memory capped at 1 GB; Caddy adds HSTS and caps uploads at 12 MB.
- **Instance:** IMDSv2 required; EBS encrypted (default key); automatic OS security updates via `dnf-automatic` (optional).

## 5. One-time setup (console steps, in order; about 1 hour)

> Do every step in the **selected Region** (top-right Region selector). AWS Budgets is global.

1. **Budget alarm first.** Billing and Cost Management → Budgets → create a monthly cost budget of $20 with alerts at 50%, 80% and 100% to your email. Also check AWS Settings → Billing for the plan type (Free/Paid) and any **spend limit**; a spend limit pauses the project when hit.
2. **S3 bucket** `ledger-staging-backups-<random>`: Block Public Access on (default), default encryption, versioning off. Lifecycle rules: expire `daily/` after 14 days, `predeploy/` after 7 days.
3. **SSM parameters** (Systems Manager → Parameter Store, Standard tier, type `SecureString` for secrets) under `/ledger/staging/`:

   | Name | Value |
   |---|---|
   | `API_DOMAIN` | `api-staging.<your-domain>` or `<public-ip-with-dashes>.sslip.io` if you have no domain |
   | `POSTGRES_PASSWORD` | long random string |
   | `CORS_ORIGINS` | the Vercel URL(s), comma-separated |
   | `FIREBASE_CREDENTIALS` | service-account JSON (one line) |
   | `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_PLAN_MONTHLY`, `RAZORPAY_PLAN_YEARLY`, `RAZORPAY_WEBHOOK_SECRET` | **test-mode** keys |
   | `GEMINI_API_KEY`, `GROQ_API_KEY`, `GROQ_MODEL` | |
   | `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`, `CONTACT_EMAIL_TO` | |
   | `GHCR_USER`, `GHCR_TOKEN` | GitHub username + a fine-grained PAT with **read:packages only** (skip both if the GHCR package is made public) |

   Any other key from `app/backend/.env.example` goes here too. The parameter name becomes the env var name.
4. **IAM role for the instance** `ledger-staging-ec2` (trusted entity: EC2):
   - Managed policy `AmazonSSMManagedInstanceCore`.
   - Inline policy:
     ```json
     {"Version":"2012-10-17","Statement":[
      {"Effect":"Allow","Action":"ssm:GetParametersByPath","Resource":"arn:aws:ssm:<region>:<acct>:parameter/ledger/staging"},
      {"Effect":"Allow","Action":["ssm:GetParameters","ssm:GetParameter"],"Resource":"arn:aws:ssm:<region>:<acct>:parameter/ledger/staging/*"},
      {"Effect":"Allow","Action":["s3:PutObject","s3:GetObject"],"Resource":"arn:aws:s3:::<bucket>/*"},
      {"Effect":"Allow","Action":"s3:ListBucket","Resource":"arn:aws:s3:::<bucket>"}]}
     ```
     (SecureStrings encrypted with the default `aws/ssm` key need no extra KMS statement.)
5. **EC2 instance:** Amazon Linux 2023 **arm64**, `t4g.small`, 20 GB gp3 (encrypted), the IAM role above, metadata **IMDSv2 required**, tag `App=ledger-staging`. New security group: inbound 80 and 443 only. No key pair. **User data:** contents of `deploy/bootstrap.sh`, with `REGION` and `BACKUP_BUCKET` edited first.
6. **DNS:** point `api-staging.<domain>` (A record) at the instance's public IP, or use `sslip.io` (no DNS needed). Note: the public IP changes if the instance is stopped and started; update DNS or `API_DOMAIN` then. An Elastic IP costs the same $3.7 while attached and avoids this, so it's optional.
7. **GitHub OIDC:** IAM → Identity providers → add `token.actions.githubusercontent.com` (audience `sts.amazonaws.com`). Create role `ledger-github-deploy` with trust condition `token.actions.githubusercontent.com:sub = repo:<owner>/<repo>:environment:staging`, and inline policy:
   ```json
   {"Version":"2012-10-17","Statement":[
    {"Effect":"Allow","Action":"ssm:SendCommand","Resource":"arn:aws:ssm:<region>::document/AWS-RunShellScript"},
    {"Effect":"Allow","Action":"ssm:SendCommand","Resource":"arn:aws:ec2:<region>:<acct>:instance/*",
     "Condition":{"StringEquals":{"ssm:resourceTag/App":"ledger-staging"}}},
    {"Effect":"Allow","Action":["ssm:GetCommandInvocation","ec2:DescribeInstances"],"Resource":"*"},
    {"Effect":"Allow","Action":["s3:PutObject","s3:DeleteObject"],"Resource":"arn:aws:s3:::<bucket>/deploy/*"},
    {"Effect":"Allow","Action":"s3:ListBucket","Resource":"arn:aws:s3:::<bucket>"}]}
   ```
8. **GitHub repo settings:** create environment `staging` (optionally with required reviewers as a manual gate). Add secret `AWS_DEPLOY_ROLE_ARN`, and variables `AWS_REGION` and `BACKUP_BUCKET`.
9. **CloudWatch alarms** (free tier): EC2 `StatusCheckFailed` ≥ 1 for 5 minutes, action = EC2 *recover*, plus an email notification; `CPUUtilization` > 85% for 15 minutes, email.
10. **First deploy:** push to `staging` (or *Run workflow*). Then on the instance (Session Manager), import existing data once:
    `cd /opt/ledger && set -a && . ./.env && set +a && export API_IMAGE=$(cat .current_image) && docker compose run --rm api sh -c "pip install --user motor==3.3.1 pymongo==4.6.3 && python scripts/atlas_to_postgres.py --help"`
    (add `ATLAS_MONGO_URL` / `ATLAS_DB_NAME` parameters first; follow the script's flags).
11. **Point clients at staging:** set the Vercel env `REACT_APP_BACKEND_URL` (preview/staging) and the mobile `BACKEND_URL` dart-define to `https://<API_DOMAIN>`. Add the domain to Firebase Auth authorized domains, and set the Razorpay webhook to `https://<API_DOMAIN>/api/payments/webhook`.

## 6. How a deploy works (`.github/workflows/deploy-staging.yml` → `deploy/deploy.sh`)

1. **test:** pytest (SQLite in-memory; live-AI tests excluded).
2. **build:** `linux/arm64` image → `ghcr.io/<owner>/ledger-api:sha-<12>` and `:staging`, with layer cache.
3. **deploy:**
   - OIDC → sync `deploy/` to S3.
   - SSM Run Command on the instance tagged `App=ledger-staging` runs `deploy.sh <image>`, which:
     - loads parameters into `.env`
     - pulls the image
     - takes a **pre-deploy pg_dump**
     - runs `alembic upgrade head`
     - starts the stack
     - waits for `/health/ready`
   - If the health check fails, it rolls the API back to the previous image and the job goes red.
   - Rollback does **not** revert DB migrations, so migrations must stay backward-compatible (add columns first, drop them in a later release).
4. To roll back manually, re-run an older successful workflow run (*Re-run jobs*).

## 7. Backups and restore

- **Nightly** (03:00 IST) `pg_dump --format=custom` → `s3://<bucket>/daily/`, kept 14 days, plus one before every deploy (kept 7 days).
- **Restore:** `aws s3 cp s3://<bucket>/daily/<file>.dump - | docker compose exec -T db pg_restore -U ledger -d ledger --clean --if-exists`
- **Test a restore** once in week 1 and again before migrating off AWS.

## 8. Failure runbook

| Symptom | Action |
|---|---|
| Deploy job red | Read the SSM output printed in the job log; the previous version is still serving |
| Site down, instance up | Session Manager → `cd /opt/ledger && docker compose ps && docker compose logs --tail 100 api` |
| Instance lost | Launch a new instance with the same role, user data and tag → re-run the last workflow → restore the latest dump (§7) → update DNS. Estimated time to recover (RTO) is about 30 minutes; maximum data loss (RPO) is 24 hours or up to the last deploy |
| Sudden *Access Denied* on things that worked | Check AWS Settings → Billing for a hit **spend limit** or the Free-plan end date |
| Disk > 80% | `docker system prune -af`; check the `pgdata` volume size |

## 9. Six-month exit plan (start at month 5)

> On the AWS Free plan, the account must be upgraded or it is closed when the plan period ends. Set a calendar reminder at **month 5**.

1. Provision the new server (any VPS with Docker), copy `deploy/` and create `.env` from the same values (the app needs nothing AWS-specific).
2. Freeze writes (maintenance window), run `backup.sh predeploy`, download the dump, `pg_restore` on the new host, start the stack, and switch DNS.
3. Verify, then **clean up AWS:**
   - terminate the instance
   - delete the EBS volume and snapshots
   - release any Elastic IP
   - empty and delete the S3 bucket
   - delete the SSM parameters, the IAM roles and the OIDC provider
   - delete the CloudWatch alarms and the budget

   If upgrading instead: on the Paid plan the same setup costs about $15–18/month.

## 10. Open items for the reviewer

- Confirm the Region and whether a domain is available (otherwise use `sslip.io`).
- Free vs Paid plan status and spend limit (AWS Settings → Billing).
- GHCR package visibility: private + read-only PAT (default) or public.
- The inactivity purge timer runs in **report-only** mode (`deactivate_inactive_users.py` without `--confirm`); enabling deletion is a product decision.
- Bill and statement imports now send document content to Google Gemini (`IMPORT_AI_ENABLED=false` disables this; OCR fallback remains). The privacy policy should mention this before real users test.
