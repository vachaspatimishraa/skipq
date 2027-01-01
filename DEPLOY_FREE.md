# SkipQ — ₹0/Month Free Showcase Launch Guide (Neon + Render + Brevo + Vercel)

Follow these exact 5 steps in order (~15 minutes) to publish SkipQ **for free**, showcase to real users & malls, and move seamlessly to a VPS later when traffic grows.

---

## Step 1: Neon Free PostgreSQL (Database)
1. Go to https://neon.tech → Sign up free → Create project **`skipq-prod`**.
2. Copy the **Connection String** (looks like `postgresql://...@ep-xxx.neon.tech/neondb?sslmode=require`).
3. Done! SkipQ's `PostgresPersistence` automatically creates the `skipq_state` table on first boot and saves every signup, order, bill, guard, flag, ad, notification, and app update durably across Render sleeps/restarts.

---

## Step 2: Brevo Free Email (Forgot Password OTPs — 300/day free)
1. Go to https://app.brevo.com → Sign up free.
2. **Senders & IP → Senders → Add a Sender** (verify your email address).
3. **SMTP & API → API Keys → Generate new API Key** (`xkeysib-...`).
4. Save both `BREVO_API_KEY` and `EMAIL_FROM`.

---

## Step 3: Render Free Backend API (`render.yaml`)
1. Push this repository to GitHub (`.gitignore` already blocks secrets, `key.properties`, and agent `.md` files).
2. Go to https://render.com → **New → Blueprint** → select your repo (reads [render.yaml](./render.yaml)).
3. Fill in the `sync: false` env vars:
   - `DATABASE_URL` = your Neon connection string
   - `ENCRYPTION_KEY_HEX` = generate with: `node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"`
   - `BREVO_API_KEY` & `EMAIL_FROM` = from Step 2
   - `ALLOWED_ORIGINS` = your Vercel URLs (comma-separated, e.g. `https://skipq.vercel.app,https://skipq-mall.vercel.app,https://skipq-admin.vercel.app`)
   - Keep `SEED_DEMO_DATA=true` and `ALLOW_DEMO_CHECKOUT=true` only while showcasing demo malls; set both to `false` (and set `SUPER_ADMIN_EMAIL`/`SUPER_ADMIN_PASSWORD` + Razorpay keys) before taking real money!
4. Deploy! Verify `https://<your-service>.onrender.com/readyz` returns:
   `{"status":"ready","mode":"neon-postgres","integrations":{"brevoEmail":true,...}}`

> **Tip:** Render Free spins down after 15 min idle (takes ~30s cold start on the next request). For showcase demos, open `/healthz` 1 minute before presenting (or upgrade to a cheap VPS when real users arrive).

---

## Step 4: Build & Deploy Frontend Web Portals on Vercel (Free)
Replace `https://skipq-api.onrender.com` with your actual Render URL from Step 3:

```powershell
cd frontend
$API = "https://skipq-api.onrender.com"

flutter build web --release --dart-define=SKIPQ_API_URL=$API
flutter build web --release -t lib/main_guard.dart -o build/web_guard --dart-define=SKIPQ_API_URL=$API
flutter build web --release -t lib/main_mall.dart  -o build/web_mall  --dart-define=SKIPQ_API_URL=$API
flutter build web --release -t lib/main_admin.dart -o build/web_admin --dart-define=SKIPQ_API_URL=$API
```

Deploy each folder as a free Vercel project (`npx vercel --prod` inside each folder, or connect on vercel.com):
- `site/` → **`skipq.com`** (landing page + `privacy.html` + `terms.html` + `downloads/skipq-latest.apk`)
- `frontend/build/web` → Customer Web App
- `frontend/build/web_guard` → Guard Web Portal
- `frontend/build/web_mall` → Mall Backend Portal
- `frontend/build/web_admin` → Super-Admin Portal

*(Add `site/vercel.json` or copy root `vercel.json` into `site/` for APK download headers.)*

---

## Step 5: Build Signed Android APKs / Play Store `.aab`
1. Generate your private upload keystore (keep it backed up forever — never commit!):
   ```powershell
   keytool -genkey -v -keystore skipq-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
2. Copy `frontend/android/key.properties.example` → `frontend/android/key.properties` and fill your passwords.
3. Build real production apps pointing at Render:
   ```powershell
   cd frontend
   $API = "https://skipq-api.onrender.com"

   # Customer App (Play Store .aab + Website .apk)
   flutter build appbundle --release --dart-define=SKIPQ_API_URL=$API
   flutter build apk --release --dart-define=SKIPQ_API_URL=$API
   Copy-Item build\app\outputs\flutter-apk\app-release.apk ..\site\downloads\skipq-latest.apk -Force

   # Separate Guard App (coexists on the same phone: in.skipq.guard!)
   flutter build apk --release -t lib/main_guard.dart -PskipqFlavor=guard --dart-define=SKIPQ_API_URL=$API
   ```

---

## Later: Migrating from Render/Neon to a VPS
Zero code changes required:
1. Rent a VPS (or Oracle Cloud Always Free ARM) and run `infra/docker-compose.prod.yml`.
2. Export Neon DB with `pg_dump "$NEON_URL" > skipq.sql` and restore into VPS PostgreSQL with `psql "$VPS_URL" < skipq.sql`.
3. Move the same environment variables over and point DNS `api.skipq.com` to the VPS!
