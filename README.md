# SkipQ — Frictionless Scan-and-Go Retail Platform

Zero-cost, open-source stack: **Flutter** (Web/PWA + Android/iOS) + **Node.js (Fastify + TypeScript)** + **PostgreSQL 16 (PostGIS + Prisma)** + **Valkey/Redis**.

## Project Layout
- `backend/` — Stateless Fastify API, Prisma PostgreSQL schema, Argon2id auth, RBAC + tenant isolation, idempotency keys, circuit breakers, rotating QR e-bills, Prometheus p95 metrics, and Vitest integration tests.
- `mock-store-api/` — Simulated REST & GraphQL supermarket inventory APIs with a toggleable fault/latency mode for testing circuit breakers and 5s timeouts.
- `frontend/` — Flutter app matching the Stitch design system (`#005440` / `#0f6e56` teal, `#FAFAF8` warm canvas, `#E5E4DE` borders, `#3B8F63` success green, `#D85A30` coral):
  - Public Site (Open Web App, Download APK, Connect Store API)
  - Customer App (Splash, Login, Home w/ live Ads & Stores, Scan, Cart w/ UPI, E-Bills w/ rotating 30s QR & Appeals)
  - Guard App (Store-scoped Login `DM-G01` / `VM-G01`, Forced/Self PW Reset, QR Verification, Cross-Store Flagging)
  - Mall Backend (Overview, Self-Serve Inventory API Onboarding, Live Inventory, Sync Logs, Guard ID/PW Manager, Trust & Appeals)
  - Super-Admin Portal (All Malls, All Customers, Ad Broadcasting & Revenue, Remote Optional/Force Update Manager)
- `infra/` — Prometheus `p95` alert rules and daily encrypted `pg_dump` backup script.

## Quick Start (Local)
```powershell
# 1. Backend API (runs immediately even without Docker; auto-uses PostgreSQL when DATABASE_URL is set)
cd backend
npm install
npm test
npm run dev

# 2. Optional: Mock Store API simulator (port 4100)
cd ../mock-store-api
npm install
npm run dev

# 3. Optional: PostgreSQL + Valkey via Docker
docker compose up -d
cd backend
npx prisma migrate dev --name init
npm run seed

# 4. Flutter App (Web / Android)
cd ../frontend
flutter pub get
flutter run -d chrome
# Build free direct-download Android APK:
# flutter build apk --release
```

## Demo Guard Credentials (Conflict-Free Store Scoping)
Notice both **Downtown Metro (`DM`)** and **Vishal Mega Mart (`VM`)** use local ID **`G01`** with zero collision:
- `DM-G01` / `dm123` (Ramesh Kumar — active)
- `DM-G02` / `temp123` (Suresh Yadav — forces password reset on login)
- `VM-G01` / `vm123` (Vikram Singh — locked strictly to Vishal Mega Mart)
