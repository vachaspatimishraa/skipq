# SkipQ — ₹0 / Month Production Deployment Guide

Deploy all 4 SkipQ products (**Customer Web/PWA + Android APK, Guard App, Mall Backend, Super-Admin**) with **₹0 fixed monthly hosting cost**.

---

## 1. Frontend Web / PWA → Cloudflare Pages Free (₹0/mo, Unlimited Bandwidth)

1. Build locally (already verified green!):
   ```powershell
   cd frontend
   flutter build web --release --dart-define=SKIPQ_API_URL=https://api.skipq.in
   ```
2. Upload `frontend/build/web` to **Cloudflare Pages** (either connect your GitHub repo or drag-and-drop / `wrangler pages deploy build/web`).
3. You get automatic global CDN, **Brotli compression**, and free HTTPS!

---

## 2. Direct-Download Android APK → Cloudflare R2 Free (10 GB, ₹0 Egress!)

1. Build release APK (already built at `frontend/build/app/outputs/flutter-apk/app-release.apk`):
   ```powershell
   cd frontend
   flutter build apk --release --dart-define=SKIPQ_API_URL=https://api.skipq.in
   ```
2. Upload to a **Cloudflare R2** public bucket (`skipq-media/downloads/skipq-v1.2.0.apk`).
3. Paste that R2 public URL into **Super-Admin → Remote App Update Popup Manager** whenever you ship a bug fix or new version.

---

## 3. Backend API + LB + PostgreSQL + Valkey → Oracle Cloud Always Free ARM (₹0/mo)

Oracle's Always Free tier gives **4 ARM OCPUs + 24 GB RAM + 200 GB storage** permanently free.

```bash
# On your Ubuntu ARM VM:
git clone <your-repo-url> skipq && cd skipq
cp .env.example .env
# Edit .env with strong 64-char random secrets + POSTGRES_PASSWORD + ALLOWED_ORIGINS

# Update domain inside infra/Caddyfile (default: api.skipq.in)
docker compose -f infra/docker-compose.prod.yml up -d --build

# Run Prisma schema migrations + Argon2id seed:
docker compose -f infra/docker-compose.prod.yml exec api-1 npx prisma migrate deploy
docker compose -f infra/docker-compose.prod.yml exec api-1 npm run seed
```

---

## 4. Automated Daily Backups → Cloudflare R2 (₹0/mo)

Add to VM crontab (`crontab -e`):
```cron
0 2 * * * DATABASE_URL="<prod-url>" BACKUP_PASSPHRASE="<secret>" R2_BUCKET="skipq-media" R2_ENDPOINT="<r2-endpoint>" bash /home/ubuntu/skipq/infra/backup-pg.sh >> /var/log/skipq-backup.log 2>&1
```

---

## 5. Free Monitoring & p95 Alerts (Grafana Cloud Free — ₹0/mo)

- Scrape `https://api.skipq.in/metrics` every `15s`.
- Import alert rules from `infra/prometheus-alerts.yml` (`p95 > 500ms` warning, `5xx > 2%` rollback trigger).

---

## 6. Automated Rollbacks (GitHub Actions Free)

In your GitHub repo **Settings → Secrets → Actions**, add:
- `DEPLOY_HOST` (VM SSH host)
- `HEALTH_URL` (`https://api.skipq.in`)

`.github/workflows/ci-deploy.yml` automatically runs backend tests, Flutter analyze/test/web build, and health-gates every release on `/readyz`.
