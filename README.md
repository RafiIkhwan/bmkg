# BMKG — Bisa Mengatur Keuangan Genz (v1.0.0)

**BMKG v1.0.0** is a self-hosted personal finance management mobile application (Flutter) backed by a containerized TypeScript/Hono API and MySQL database. Designed for personal and close-circle use on a private VM, it enables fast cashflow tracking (manual entry, recurring schedules, on-device OCR receipt scanning, and Android notification detection), protects savings discipline by separating **Aman Dipakai** (Safe to Spend) from funds **Disisihkan** (Set Aside) in **Kantong & Goals**, and previews spending impact on goal timelines before saving.

---

## Core Features (v1.0.0)

### Transaction Recording & Automation
- **Quick-Add & Manual Entry (`SCR-03`)** — Record income, expenses, and **Internal Transfers** (between personal wallets without double-counting in cashflow reports) with a smart collapsible keypad, real-time auto-categorization, and an inline **Aman Dipakai** & goal impact callout.
- **Centralized Inbox Review (`SCR-05`)** — 1-tap verification queue (with 5-minute duplicate detection) so automated candidates never pollute financial reports before confirmation.
- **Android Notification Detection (`FR-006`)** — Local `NotificationListenerService` bridge supporting 7 Indonesian financial apps (**BCA**, **Mandiri**, **Jago**, **GoPay**, **OVO**, **DANA**, **ShopeePay**) with on-device anti-OTP/promo filtering and a 50-item offline retry buffer. (iOS displays an informational notice explaining OS notification restrictions.)
- **Scan Nota / On-Device OCR (`SCR-04`)** — On-device text extraction via Google ML Kit (`OcrEngine` interface), spatial Y-clustering, flash/torch & auto-crop, instant local preview, and client-side receipt compression (`<= 500 KB`) archived privately on the VM.
- **Recurring Schedules (`SCR-09`)** — Daily, weekly, and monthly schedules with `Inbox Review` or `Auto-Record` execution modes and idempotent catch-up on server startup.

### Budgeting, Insights & Access Control
- **Kantong & Goals (`SCR-06`)** — Virtual allocations layered on top of real wallet balances (`Aman Dipakai = Total Saldo - Disisihkan`), with goal completion estimates derived from the 3-month average cashflow surplus (or onboarding monthly saving target).
- **Cashflow Reports & History (`SCR-07`)** — `Ringkasan` (period filters, unified cashflow card, interactive Donut Chart with tap-to-filter, and 6-period Bar Trend chart) and `Riwayat` (search, type/account/category filters, date-grouped list, and receipt photo viewer).
- **Privacy, Reminders & Theme (`SCR-02`, `SCR-10`)** — One-tap **Hide Balance** (`•••••` across screens and privacy-safe toasts), local **Daily Nudge** notifications, and **Light / Dark / System** themes with circular-reveal transitions.
- **Invite-Only Email Auth & Admin Provisioning (`SCR-01`, `SCR-01B`, `SCR-01C`, `SCR-11`)** — Passwordless email Magic Link invitations, email-first sign-in, self-service password reset, and an `.env`-configured initial admin account editable directly from the app (`Edit Profil` & `Ganti Kata Sandi`).

---

## Tech Stack

- **Mobile App (`apps/mobile`)**: Flutter (Android primary, iOS supported), Riverpod, Dio, Google ML Kit Text Recognition (`google_mlkit_text_recognition`), Solar Icons (`solar_iconkit`), `app_links`, native `CustomPainter` charts, `flutter_local_notifications`, and Android `NotificationListenerService`.
- **Backend API (`apps/api`)**: TypeScript on Node.js (`>= 24.7`), Hono, Drizzle ORM, Zod, `node-cron`, Argon2id password hashing, and modular Mailer (`resend`, `smtp`, or `console`).
- **Database & Storage**: MySQL 8.4 (InnoDB with `DECIMAL(15,2)` ledger precision) + private Docker volume (`/data/receipts`) served only through authenticated API endpoints.
- **Infrastructure**: Docker Compose (`mysql` + `api` bound to `127.0.0.1`) behind an NGINX TLS reverse proxy on a private VM (4 vCPU, 4 GiB RAM, 70 GiB Disk).

---

## Technical Documentation & Repository Scope

### Included Technical Documents
- [`README.md`](file:///d:/porto/bmkg/README.md) — Project overview, architecture, environment setup, and commands for BMKG v1.0.0.
- [`docs/PRD.md`](file:///d:/porto/bmkg/docs/PRD.md) — Product Requirements Document (v1.0.0): product scope, user flows, functional requirements (`FR-001`–`FR-010`), non-functional requirements, data model, screen inventory, and architecture.
- [`docs/DESIGN-BRIEF.md`](file:///d:/porto/bmkg/docs/DESIGN-BRIEF.md) — Design Brief (v1.0.0): Figma file & variable structure, screen inventory (`SCR-01`–`SCR-11`), component inventory (`COMPONENT_SET` ↔ `apps/mobile/lib/design_system/`), 4-tier feedback system, color/typography/dimension tokens, Solar icon roles, and launcher/splash assets.
- [`apps/mobile/README.md`](file:///d:/porto/bmkg/apps/mobile/README.md) — Mobile package overview and build/test commands.

### Excluded Local, AI-Agent & Internal Planning Files
The following files and directories are excluded from version control via `.gitignore` and are not part of the hosted codebase or technical documentation:
- `AGENTS.md`
- `CLAUDE.md`
- `.agents/`
- `.claude/`
- `.kilo/` (and `.kilocode/`)
- `docs/KICKOFF-PROMPT.md`
- `docs/REVAMP-PLAN.md`
- `docs/VM-HOSTING-PLAN.md`
- `docs/FIGMA-REVISION-v2.1.md`

The `.codegraph/` directory is retained in the workspace (with only `.codegraph/.gitignore` tracked so local database and runtime files remain untracked).

---

## Initial Admin & Hosting Setup

BMKG v1.0.0 provisions **only a single initial admin account** on first startup, configured via environment variables (never hardcoded in source code):

1. Copy `.env.example` to `.env` in the repository root and set:
   - `JWT_SECRET` (random string, `>= 32` characters)
   - `MYSQL_PASSWORD` and `MYSQL_ROOT_PASSWORD`
   - `ADMIN_EMAIL`, `ADMIN_PASSWORD` (`>= 8` characters), and `ADMIN_NAME`
   - Mailer & domain settings (`MAIL_PROVIDER`, `MAIL_FROM`, `RESEND_API_KEY` or `SMTP_URL`, `APP_BASE_URL`)
2. Start the stack:
   ```bash
   docker compose up -d --build
   ```
   On startup, `apps/api/src/index.ts` runs Drizzle migrations and calls `ensureInitialAdmin`. When no `admin` account exists in the database yet, it creates the single initial admin account from `ADMIN_EMAIL` / `ADMIN_PASSWORD` / `ADMIN_NAME`.
3. **Editing Admin Credentials Through the System**:
   - Once signed in, the admin can update their **name** and **email** via **Pengaturan → Akun & Akses → Edit Profil** (`PATCH /auth/me`) and their **password** via **Pengaturan → Akun & Akses → Ganti Kata Sandi** (`POST /auth/change-password`).
   - Subsequent server restarts preserve edits made in the database and never overwrite an existing admin account.
4. Invite additional members via **Pengaturan → Akun & Akses → Kelola Undangan** (`SCR-11`) inside the app (or via `npm run invite:send -- <email>`).

---

## Development & Verification Commands

- **Docker Stack (Root)**:
  ```bash
  docker compose up -d
  ```
- **Backend API (`apps/api`, Node `>= 24.7`)**:
  ```bash
  cd apps/api
  npm install
  npm run dev        # starts local dev server with .env
  npm run lint       # ESLint + TypeScript type check
  npm test           # Vitest integration & unit suite (uses bmkg_test DB)
  npm run build      # tsc --noEmit
  npm run db:generate
  ```
- **Mobile App (`apps/mobile`)**:
  ```bash
  cd apps/mobile
  flutter pub get
  flutter analyze
  flutter test
  flutter run --dart-define=API_BASE_URL=https://api.example.com
  ```
