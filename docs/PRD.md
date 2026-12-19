# PRD — BMKG (Bisa Mengatur Keuangan Genz) v1.0.0

Product Requirements Document for **BMKG v1.0.0**. Visual tokens, Figma architecture, and Flutter component mappings live in [`docs/DESIGN-BRIEF.md`](file:///d:/porto/bmkg/docs/DESIGN-BRIEF.md).

> **Technical Scope & Excluded Files**: This document is part of the core technical documentation (`README.md`, `docs/PRD.md`, `docs/DESIGN-BRIEF.md`). Local AI-agent and internal planning files (`AGENTS.md`, `CLAUDE.md`, `.agents/`, `.claude/`, `.kilo/`, `docs/KICKOFF-PROMPT.md`, `docs/REVAMP-PLAN.md`, `docs/VM-HOSTING-PLAN.md`, `docs/FIGMA-REVISION-v2.1.md`) are excluded from version control via `.gitignore` (while `.codegraph/` is retained).

---

## 1. Summary & Success Metrics

- **Problem & Core Value**: Students and young adults frequently overspend impulsively because they do not see the immediate impact of daily purchases on their savings goals, while commercial finance apps lock key features behind paywalls and manual spreadsheets are cumbersome on mobile. **BMKG v1.0.0** is a free, self-hosted mobile finance application running on a private VM that makes cashflow logging fast (manual entry, recurring schedules, on-device OCR receipt scanning, and Android notification detection), separates **Aman Dipakai** (Safe to Spend) from funds **Disisihkan** (Set Aside) in **Kantong & Goals**, and previews spending impact on goal timelines before saving.

### Domain Glossary

| Term | Meaning & Formula |
| :--- | :--- |
| **Aman Dipakai** | Safe-to-spend balance (`Total Saldo − Disisihkan`) |
| **Total Saldo** | Sum of all real non-archived wallet balances |
| **Disisihkan** | Total virtual funds allocated across active **Kantong & Goals** |
| **Kantong Melebihi Saldo** | Deficit state when `Disisihkan > Total Saldo` |
| **Dompet & Rekening** | User wallets (`bank`, `ewallet`, `cash`) |
| **Jadwal Rutin** | Recurring income or expense schedule (badge: `Rutin`) |
| **Kantong** | Virtual allocation bucket (plain pocket or target-based Goal) |
| **Kata Sandi** | Uniform user-facing term for passwords across UI and API errors |

| Success Metric | Baseline | Target | Measurement |
| :--- | :--- | :--- | :--- |
| Weekly logging consistency | Fragmented spreadsheet tracking | >= 5 active logging days/week during first 4 weeks | `transaction_created` & `inbox_item_approved` logs |
| Manual Quick-Add speed | > 45s (spreadsheet entry) | Median Quick-Add <= 15s from open to save | `quick_add_opened` to `transaction_created` delta |
| Inbox Review conversion | 0% automation | >= 75% of Inbox items approved without delete + re-entry | `inbox_item_approved` / total candidates |
| Goal spending awareness | Impulsive spending unchecked | >= 80% active users with >= 1 active Goal checking Kantong >= 2x/week | `goal_created` & `goal_viewed` events |
| Invitation activation | Manual invite codes | >= 90% opened email invitations activated within 7 days | `invite_accepted` / `invite_sent` |
| Private VM stability | — | API uptime >= 99% with total stack RAM <= 70% of 4 GiB | VM resource & HTTP error monitoring |

---

## 2. Target Users

- **Primary Users (Students & Close Circle)**: Ages 18–25 (including students and early-career peers) who frequently pay via e-wallets/QRIS and mobile banking on Android (or iOS) and want impulse-spending control without subscriptions.
- **Administrator / VM Owner (`role: 'admin'`)**: Provisions a single initial admin account via `.env` configuration on first hosting startup (never hardcoded), edits their own account credentials (`Edit Profil`, `Ganti Kata Sandi`) through the system, invites new members via email from **Kelola Undangan** (`SCR-11`) or CLI (`npm run invite:send -- <email>`), and monitors VM disk/RAM capacity.

---

## 3. Scope

- **Goals**:
  - Replace spreadsheets and paywalled finance apps with fast, daily mobile cashflow logging.
  - Connect daily spending to **Kantong & Goals** so users always know their **Aman Dipakai** balance before buying.
  - Provide a centralized **Inbox Review** queue for Android notifications, on-device OCR receipt scans, and recurring schedules.
  - Deliver an uncluttered Light/Dark interface readable within 3 seconds (*3-second glance*).
- **Non-Goals**:
  - No public self-registration, monetization, subscriptions, or ads.
  - No paid Open Banking API integrations or bank credential scraping.
  - No offline-first local conflict resolution sync engine in v1.0.0.
  - No AI investment/budgeting advisor or spreadsheet export/sync in v1.0.0.
  - No user-managed category CRUD (categories are system-curated, see `FR-002`).
  - No manual invite-code text field in the mobile UI (activations use Email Magic Links, see `FR-001`).
- **v1.0.0 Scope**:
  - Invite-only **Email Magic Link** auth, **Email-First** sign-in, self-service password reset, `.env`-bootstrapped editable admin account, & session management (`FR-001`).
  - **Dompet & Rekening**, 2-step Onboarding, & **System Categories + Auto-Category Engine** (`FR-002`).
  - Manual Quick-Add with **Smart Input Mode**, Internal Transfers, & Goal impact preview (`FR-003`).
  - Unified **Kantong & Goals** (virtual allocations) + cashflow surplus timeline estimates (`FR-004`).
  - Centralized **Inbox Review** (`FR-005`).
  - Android **Notification Detection** (`FR-006`).
  - **Scan Nota** via on-device Google ML Kit OCR + local preview + compressed VM receipt archiving (`FR-007`).
  - **Jadwal Rutin** recurring transactions (`FR-008`).
  - Cashflow **Ringkasan** & **Riwayat** reports (`FR-009`).
  - **Hide Balance**, **Daily Nudge**, & **Light / Dark / System** theme (`FR-010`).
- **Future Roadmap (Post-v1.0.0)**:
  - Bank/e-wallet statement import (CSV/PDF).
  - Excel / Google Sheets export and integration.
  - AI budget & investment recommendations.
  - Offline-first sync queue & optional `TesseractOcrEngine` fallback behind `OcrEngine`.

---

## 4. Application Overview

Access to BMKG is strictly invite-only. On first hosting startup, only a single initial admin account is provisioned from `.env` configuration (`ADMIN_EMAIL`, `ADMIN_PASSWORD`, `ADMIN_NAME`), never hardcoded in source code; once signed in, the admin can edit their name, email, and password directly inside Settings (`Edit Profil` and `Ganti Kata Sandi`). The admin invites members by email (`SCR-11`); recipients tap the **Magic Link**, enter a display name and password, and activate their account. Returning users sign in via an **Email-First** flow (`SCR-01`) or reset forgotten passwords via email (`SCR-01C`). First-time users complete a 2-step **Onboarding** (`SCR-01B`) to add their first wallet (`BCA`, `Mandiri`, `Jago`, `GoPay`, `OVO`, `DANA`, `Tunai`) and optional monthly saving target.

On **Beranda** (`SCR-02`), the **Hero Balance Card** highlights **Aman Dipakai**, **Total Saldo**, and **Disisihkan**, paired with a **Hide Balance** toggle, 4 Quick Actions (`Catat`, `Scan Nota`, `Transfer`, `Dompet`), a compact Inbox strip (when pending items exist), a priority Goal highlight, and recent transactions. Tapping the Center FAB `+` opens **Catat Transaksi** (`SCR-03`), where a collapsible keypad, automatic category matching, and an inline spending impact callout streamline entry. Receipt scans, Android notifications, and Inbox-mode recurring rules land in **Inbox Review** (`SCR-05`) prior to committing to wallet balances and reports (`SCR-07`).

---

## 5. User Flows

```mermaid
flowchart LR
  Bootstrap[".env Initial Admin Bootstrap"] --> Admin[Admin Sign-In & Edit Profil]
  Admin --> Invite[Email Invitation / Magic Link]
  Invite --> Activate[Complete Account: Name + Password]
  EmailFirst[Enter Email] --> Check{Email status?}
  Check -- active --> Password[Password -> Sign In]
  Check -- invited --> CheckMail[Check Your Email]
  Check -- not_invited --> NotInvited[Info: Request Admin Invite]
  CheckMail --> Invite
  Password -- Forgot password --> Reset[Email Reset Link -> New Password]
  Activate --> Onboarding[2-Step Onboarding: First Wallet]
  Onboarding --> Home[Beranda: Aman Dipakai, Total Saldo & Disisihkan]
  Password --> Home
  Reset --> Home

  Home --> QuickAdd[Record Transaction / Internal Transfer]
  Home --> Scan[Scan Nota: On-Device OCR + Local Preview]
  Home --> Inbox[Inbox Review: Android Notif / Receipt / Recurring]
  Home --> Goals[Kantong & Goals]
  Home --> Report[Reports: Ringkasan / Riwayat]

  QuickAdd --> Impact[Preview Aman Dipakai & Goal Impact]
  Impact --> SaveAPI[Persist to Backend API]

  Scan --> ParseAPI[Send OCR Text & Compressed Photo to API]
  ParseAPI --> Inbox

  Inbox --> Review{Approve / Edit / Reject?}
  Review -- Approve / Edit --> SaveAPI
  Review -- Reject --> Discard[Reject Candidate]

  SaveAPI --> UpdateUI[Update Balances, Goal Estimates & Cashflow]
```

---

## 6. Functional Requirements

### FR-001: Invite-Only Email Auth, Editable Initial Admin, Self-Service Reset & Session Management
- **Initial Admin Provisioning**: On startup, when `ADMIN_EMAIL` and `ADMIN_PASSWORD` (`>= 8` chars) are configured in `.env` and no `admin` user exists in the database, `ensureInitialAdmin` provisions a single `role: 'admin'` account (with `ADMIN_NAME`, defaulting to `'Admin'`) and its 14 system categories. Credentials are never hardcoded in source code, no regular users are pre-seeded, and subsequent restarts never overwrite an existing admin account.
- **Editable Account Credentials**: Signed-in users (including the initial admin) can edit `name` and `email` via `PATCH /auth/me` (**Pengaturan → Edit Profil**, requiring `currentPassword` when changing `email` and returning `409 EMAIL_TAKEN` on collision) and change passwords via `POST /auth/change-password` (**Pengaturan → Ganti Kata Sandi**, revoking all other device refresh tokens).
- **Admin Invitations (`SCR-11`)**: Authenticated admins send invitations via `POST /admin/invites` (or `npm run invite:send -- <email>`). The server stores `SHA-256(token)` (`invitations.status = 'pending'`, 7-day TTL) and emails `https://<domain>/invite/<rawToken>`. Resending rotates the token and resets the 7-day window; inviting an existing active member returns `409 ALREADY_MEMBER`. Admins can revoke pending invitations (`DELETE /admin/invites/:id`).
- **Email-First Auth (`SCR-01`)**: `POST /auth/check-email` returns only `{ status: 'active' | 'invited' | 'not_invited' }` without leaking names or account details. `invited` directs to *"Cek Email Kamu"* (preventing password creation without the email token).
- **Magic Link Activation**: `GET /invite/:token` and `GET /auth/invites/verify` are strictly read-only (anti email-scanner prefetch). `POST /auth/accept-invite` atomically consumes the token (`FOR UPDATE`), creates the account with default categories, issues JWT access + rotated refresh tokens, and routes to Onboarding (`SCR-01B`).
- **3-Layer Web Fallback**: `GET /invite/:token` and `GET /reset-password/:token` serve lightweight HTML with (1) `Buka di Aplikasi BMKG` (`intent://...` / `bmkg://...`), (2) `Unduh Aplikasi` (`APP_DOWNLOAD_URL`), and (3) Email-First fallback instructions.
- **Self-Service Password Reset (`SCR-01C`)**: `POST /auth/forgot-password` is strictly rate-limited (3/15m per email, 10/15m per IP), always responds `200` with a neutral message, invalidates prior unused reset tokens, and emails a 30-minute single-use link. `POST /auth/reset-password` atomically updates `password_hash`, marks `used_at`, revokes all `refresh_tokens`, and issues a fresh session.
- **Rate Limiting & Sign-Out**: All auth/invite/reset routes are protected by an in-memory sliding-window rate limiter (`429`). Signing out opens `BmkgConfirmSheet` before revoking the refresh token.

### FR-002: Dompet & Rekening, Onboarding & Read-Only System Categories
- **Onboarding (`SCR-01B`)**: Triggered once when a signed-in user has no active wallets: Step 1 adds the first wallet (`BCA`, `Mandiri`, `Jago`, `GoPay`, `OVO`, `DANA`, `Tunai` presets + opening balance); Step 2 (skippable) shows the `Total Saldo − Disisihkan = Aman Dipakai` formula and optional `monthlySavingTarget`.
- **Wallets (`SCR-08`)**: Users create, rename, archive, or delete wallets (`bank`, `ewallet`, `cash`, balance `>= 0`). Deleting a wallet referenced by transactions returns `IN_USE`, prompting `BmkgConfirmSheet` to archive it instead.
- **System Categories (Read-Only)**: 9 expense categories (`Makan & Minum`, `Transportasi`, `Kos & Tagihan`, `Belanja`, `Hiburan`, `Pendidikan`, `Kesehatan`, `Biaya Admin`, `Lainnya`) and 5 income categories (`Uang Saku`, `Gaji & Freelance`, `Hadiah & Bonus`, `Cashback & Refund`, `Lainnya`). `Biaya Admin` is reserved for transfer fees and hidden from manual pickers. `POST/PATCH/DELETE /categories` return `403 CATEGORY_MANAGED_BY_SYSTEM`.
- **Auto-Category Engine**: Real-time keyword/merchant matching in Flutter and server-side `resolveAutoCategory(type, note, merchant)` (including `incomeCategoryHint`), falling back to `Lainnya` when unmatched.

### FR-003: Manual Entry, Quick-Add, Internal Transfers & Impact Callout
- **Quick-Add (`SCR-03`)**: Center FAB `+` opens `SCR-03` in 1 tap (long-press opens quick menu). Defaults to last used wallet and auto-category.
- **Smart Input Mode**: State machine (`AmountPad`, `AdminFeePad`, `NoteKeyboard`, `Collapsed`) fits `360x800 dp` with `>= 48dp` targets (`~688dp` total). Transfer fees use the same custom keypad with `Gratis`, `2.500`, `6.500` presets.
- **Spending Impact Callout**: For expenses `> 0`, displays a live non-blocking `BmkgCallout` with post-transaction **Aman Dipakai** and priority Goal timeline shift.
- **Internal Transfers**: Deducts `amount + adminFee` from source wallet and credits `amount` to destination wallet in an atomic DB transaction. Transfers are excluded from cashflow income/expense totals; `adminFee > 0` is recorded as `Biaya Admin` expense. Rejects identical wallets (`SAME_ACCOUNT`).

### FR-004: Kantong & Goals with Cashflow Surplus Estimates
- **Virtual Allocations (`SCR-06`)**: Users create plain Pockets or target-based Goals (`targetAmount`, optional `targetDate`, `isPriority`).
- **Allocate / Withdraw**: Pocket Detail Sheet (`Isi` / `Tarik`, `25%`, `50%`, `Maks` chips) updates `allocated_amount` and `pocket_allocations` without mutating `accounts.balance`. Enforces `EXCEEDS_FREE_BALANCE` and `EXCEEDS_POCKET`.
- **Goal Timeline Estimates**: Uses 3-month average monthly surplus (excluding transfers) when `>= 30` days of history exist, or `monthlySavingTarget` under 30 days, rendering concise estimates (`~Agu 2027`). Non-positive surplus displays a clear textual status and minimum monthly saving requirement.
- **Deficit Banner & Archiving**: If `Disisihkan > Total Saldo`, displays `BmkgStatusBanner` (*"Kantong Melebihi Saldo"*) and a full coral deficit bar. Archiving non-empty pockets returns `POCKET_NOT_EMPTY`.

### FR-005: Centralized Inbox Review
- **Pending Queue (`SCR-05`)**: Shows pending count dot and Compact Inbox Strip on Beranda when `pending > 0`. Filterable by `Semua`, `Notif`, `Nota`, `Rutin`.
- **1-Tap Approval & Duplicate Detection**: Approving (`approved`) atomically creates the transaction (supporting income, expense, or conversion to Internal Transfer) and updates wallet balances. Rejecting (`rejected`) confirms via `BmkgConfirmSheet`. Items matching amount, type, and timestamp within `<= 5` minutes are flagged `Duplikat?`. Concurrent processing returns `409 ALREADY_PROCESSED`.

### FR-006: Android Notification Detection
- **7 Priority Financial Apps**: Rule-based parser supporting **BCA**, **Mandiri**, **Jago**, **GoPay**, **OVO**, **DANA**, and **ShopeePay**.
- **Local Privacy Filtering & Offline Buffer**: Android `NotificationListenerService` discards OTP/security/promo messages locally before network calls and queues up to 50 items locally when offline.
- **Platform Boundary**: On iOS, **Pengaturan → Otomatisasi** displays an informative `BmkgCallout` explaining OS notification restrictions.

### FR-007: Scan Nota (On-Device OCR) & Compressed Receipt Storage
- **On-Device Engine**: `google_mlkit_text_recognition` behind `OcrEngine`, using spatial Y-clustering (`|Δy| <= 0.6 × lineHeight`), camera viewfinder with Flash/Torch, tap-to-focus, auto-crop, and gallery import.
- **Compression & Preview**: Compresses receipt photos client-side to `<= 500 KB` (`RECEIPT_TOO_LARGE` 413 if exceeded; `STORAGE_FULL` 507 if VM free disk `< RECEIPTS_MIN_FREE_MB`). Displays instant local preview with a single save action: **`Kirim ke Inbox Review`** (`POST /inbox/ocr`). Rejected candidate photos older than 30 days are purged daily at 03:00 WIB.

### FR-008: Jadwal Rutin (Recurring Schedules)
- **Schedules (`SCR-09`)**: Supports `daily`, `weekly`, `monthly` frequencies (clamping end-of-month anchor days `29–31` safely) and `inbox` vs `auto` execution modes.
- **Idempotent Scheduler**: Runs daily at 00:05 WIB and on startup to catch up missed cycles without duplicating occurrences (`recurring_rule_id + occurrence_date` unique constraint).

### FR-009: Cashflow Reports & Transaction History
- **Ringkasan (`SCR-07`)**: Period chips (`Minggu ini`, `Bulan ini`, `3 Bulan`, plus AppBar `Kustom` date range), unified Surplus/Income/Expense card (excluding transfers), interactive `BmkgDonutChart` (tap slice → `Lihat N transaksi →` jumps to filtered `Riwayat`), and 6-period `BmkgBarTrend` toggle.
- **Riwayat & Detail**: Search bar, type/account/category filter chips, date-grouped paginated list, and `TransactionDetailScreen` with authenticated receipt photo viewing, editing, and `BmkgConfirmSheet` deletion.

### FR-010: Privacy Mode, Daily Nudge & App Theme
- **Hide Balance**: Persisted toggle masking all balances, totals, Donut center, and Bar Trend tooltips as `•••••`, and stripping amounts from `BmkgToast`.
- **Daily Nudge**: Persisted local daily notification schedule (`20:00` default; time row visible only while ON) with OS permission handling.
- **Theme**: `Light`, `Dark`, and `System` modes persisted locally with smooth circular-reveal transitions.

---

## 7. Non-Functional Requirements

- **Performance**: Initial Beranda load `<= 1.5s` on 4G (p95 API `<= 500ms`); local Hide Balance, theme, and Quick-Add impact updates `<= 100ms`; on-device OCR ~`150–400ms`; compressed receipt uploads `<= 500 KB`; VM backend stack memory `<= 2.5 GiB` within a `4 GiB` RAM / `70 GiB` disk budget.
- **Security & Privacy**: HTTPS/TLS in production; Argon2id password hashing; short-lived JWT access tokens + rotated opaque refresh tokens (`SHA-256` hashed in DB); 32-byte `base64url` invite/reset tokens (`SHA-256` hashed, read-only `GET`, atomic `POST`); strict `user_id` row-level authorization on all financial endpoints and receipt downloads (never mounted as public static files); `role == 'admin'` DB check on `/admin/*`; local OTP filtering on Android.
- **Accessibility & Error Contract**: Responsive `360–430dp` layouts at `1.3x` text scale; `48×48dp` minimum tap targets; WCAG AA contrast (`>= 4.5:1` text, `>= 3:1` controls) in Light & Dark modes; `disableAnimations` support; structured API errors `{ error: { code, title, message, field, actionHint, details[] } }` paired with 4-tier UI feedback (`BmkgToast`, `BmkgCallout`, `BmkgStatusBanner`, `BmkgConfirmSheet`).

---

## 8. Data Model

| Entity | Key Attributes | Relationships |
| :--- | :--- | :--- |
| `users` | `id`, `name`, `email`, `password_hash`, `monthly_saving_target`, `role` (`user`/`admin`), `created_at` | `1:N` to `accounts`, `categories`, `transactions`, `pockets`, `inbox_items`, `recurring_rules`, `refresh_tokens`, `password_resets`, `invitations` (`invited_by`) |
| `invitations` | `id`, `email`, `token_hash` (`char(64)` unique), `invited_by`, `status` (`pending`/`accepted`/`revoked`), `expires_at`, `accepted_at`, `created_at` | `N:1` to `users` (`invited_by`) |
| `password_resets` | `id`, `user_id`, `token_hash` (`char(64)` unique), `expires_at`, `used_at`, `created_at` | `N:1` to `users` |
| `refresh_tokens` | `id`, `user_id`, `token_hash`, `expires_at`, `revoked_at`, `created_at` | `N:1` to `users` |
| `invite_codes` *(legacy)* | `id`, `code`, `max_uses`, `used_count`, `expires_at`, `created_by` | `N:1` to `users` (`created_by`) |
| `accounts` | `id`, `user_id`, `name`, `type` (`bank`/`ewallet`/`cash`), `balance` (`DECIMAL(15,2)`), `is_archived`, `created_at` | `N:1` to `users`; `1:N` to `transactions` |
| `categories` | `id`, `user_id`, `name`, `type` (`income`/`expense`), `icon`, `color`, `is_default`, `is_archived` | `N:1` to `users`; `1:N` to `transactions` |
| `transactions` | `id`, `user_id`, `account_id`, `destination_account_id`, `category_id`, `type` (`income`/`expense`/`transfer`), `amount`, `admin_fee`, `note`, `merchant`, `receipt_path`, `source`, `transacted_at`, `created_at` | `N:1` to `users`, `accounts`, `categories` |
| `pockets` | `id`, `user_id`, `name`, `kind` (`pocket`/`goal`), `allocated_amount`, `target_amount`, `target_date`, `is_priority`, `status`, `created_at` | `N:1` to `users`; `1:N` to `pocket_allocations` |
| `pocket_allocations` | `id`, `pocket_id`, `user_id`, `direction` (`allocate`/`withdraw`), `amount`, `note`, `created_at` | `N:1` to `pockets`, `users` |
| `recurring_rules` | `id`, `user_id`, `account_id`, `category_id`, `type`, `amount`, `note`, `frequency`, `anchor_day`, `execution_mode`, `next_run_date`, `is_active`, `created_at` | `N:1` to `users`, `accounts`, `categories` |
| `inbox_items` | `id`, `user_id`, `source` (`notification`/`ocr`/`recurring`), `source_app`, `status` (`pending`/`approved`/`rejected`), `suggested_*`, `raw_payload`, `receipt_path`, `is_possible_duplicate`, `recurring_rule_id`, `occurrence_date`, `transaction_id`, `dedupe_key`, `detected_at`, `resolved_at` | `N:1` to `users`; optional `1:1` to `transactions` & `recurring_rules` |

---

## 9. Screen Inventory

| Screen ID | Name | Purpose | Related FR |
| :--- | :--- | :--- | :--- |
| `SCR-01` | Mulai & Masuk | Email-first sign-in, Magic Link activation, Check Email | `FR-001` |
| `SCR-01B` | Onboarding 2 Langkah | First wallet setup & optional monthly saving target | `FR-002`, `FR-004` |
| `SCR-01C` | Lupa & Buat Kata Sandi Baru | Request reset link, Check Email, set new password | `FR-001` |
| `SCR-02` | Beranda (Dashboard) | Hero Balance Card, Quick Actions, Inbox strip, priority Goal, recent transactions | `FR-003`–`FR-005`, `FR-010` |
| `SCR-03` | Catat & Edit Transaksi | Smart Input Mode form for expense, income, and transfer | `FR-002`, `FR-003` |
| `SCR-04` | Scan Nota | Camera viewfinder, Flash, gallery import, on-device ML Kit OCR preview | `FR-007` |
| `SCR-05` | Inbox Review | 1-tap approval, edit, or rejection of automated candidates | `FR-005`–`FR-008` |
| `SCR-06` | Kantong & Goals | Virtual allocations, summary deficit banner, detail sheet, estimates | `FR-004` |
| `SCR-07` | Laporan & Riwayat | `Ringkasan` (Donut & Bar Trend) and `Riwayat` (search, filters, detail + receipt) | `FR-007`, `FR-009` |
| `SCR-08` | Dompet & Rekening | Manage `Bank`, `E-Wallet`, `Tunai`, and `Diarsipkan` wallets | `FR-002` |
| `SCR-09` | Jadwal Rutin | Manage recurring income/expense schedules & execution modes | `FR-008` |
| `SCR-10` | Pengaturan | Profile card, Finance, Automation, Display & Privacy, Account & Access (`Kelola Undangan`, `Edit Profil`, `Ganti Kata Sandi`), Sign Out, `BMKG v1.0.0` | `FR-001`, `FR-006`, `FR-010` |
| `SCR-11` | Kelola Undangan | Admin email invitations, copy link, resend/revoke list | `FR-001` |

---

## 10. Architecture & Tech Stack

- **Mobile App (`apps/mobile`)**: Flutter (Android primary, iOS supported), Riverpod, Dio, Google ML Kit (`OcrEngine`), `solar_iconkit`, `app_links`, native `CustomPainter` charts, `flutter_local_notifications`, and Android `NotificationListenerService`.
- **Backend API (`apps/api`)**: TypeScript + Node.js (`>= 24.7`), Hono, Zod, Drizzle ORM, `node-cron`, modular `Mailer` (`resend`, `smtp`, `console`), and in-memory sliding-window rate limiter.
- **Database & Storage**: MySQL 8.4 (InnoDB ACID transactions, `DECIMAL(15,2)`) + private Docker volume (`/data/receipts`) served only through authorized API routes.
- **Infrastructure**: Docker Compose (`mysql` + `api` bound to `127.0.0.1`) behind an NGINX TLS reverse proxy on a private domain serving REST endpoints, web fallbacks (`/invite/:token`, `/reset-password/:token`), and App/Universal Link manifests (`/.well-known/assetlinks.json`, `/.well-known/apple-app-site-association`).
