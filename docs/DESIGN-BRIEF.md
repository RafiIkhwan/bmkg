# DESIGN-BRIEF v1.0.0 — BMKG (Bisa Mengatur Keuangan Genz)

UI/UX and design system specification for **BMKG v1.0.0**, uniting the **Figma** design file (`BMKG`) and the **Flutter** implementation (`apps/mobile/lib/design_system/` and `apps/mobile/lib/features/`). Business rules and functional acceptance criteria live in [`docs/PRD.md`](file:///d:/porto/bmkg/docs/PRD.md).

> **Technical Scope & Excluded Files**: This document is part of the core technical documentation (`README.md`, `docs/PRD.md`, `docs/DESIGN-BRIEF.md`). Local AI-agent and internal planning files (`AGENTS.md`, `CLAUDE.md`, `.agents/`, `.claude/`, `.kilo/`, `docs/KICKOFF-PROMPT.md`, `docs/REVAMP-PLAN.md`, `docs/VM-HOSTING-PLAN.md`, `docs/FIGMA-REVISION-v2.1.md`) are excluded from version control via `.gitignore` (while `.codegraph/` is retained).

---

## 0. Figma File Structure (`BMKG`)

The `BMKG` Figma document is organized into three pages and three variable collections:

| Page | Node ID | Contents |
| :--- | :--- | :--- |
| `Inspiration` | `104:5103` | Visual references for Light (`image 1` / `image 2`) and Dark (`Fintrack`). |
| `BMKG v2 · Foundations & Components` | `80:601` | 39 top-level items: `Foundations · Tokens v2` board (`110:19568`), unified Solar icon set `Icons/Solar` (`115:20521`, 110 variants across contextual weights), 28 `COMPONENT_SET` definitions, and standalone `COMPONENT` definitions. |
| `BMKG v2 · Screens` | `80:602` | 14 active sections (`SCR-01`, `SCR-01B`, `SCR-01C`, `SCR-02`–`SCR-11`, and `Showcase · Sistem Feedback 4-Tier (Privacy-Safe)`) totaling 138 active frames (Light mode, 10 key Dark mode frames, 4 UI states, and open-keyboard frames), plus an off-canvas archive section `[v1 Arsip] Screens v1 — jangan dipakai` (`110:5426`). |

### Figma Variable Collections & Mode Architecture
- **`BMKG Color`** (`VariableCollectionId:80:603`, `Light` mode, 79 color variables) and **`BMKG Color (Dark)`** (`VariableCollectionId:110:5348`, `Dark` mode, 79 color variables) share identical variable names so each mode maps 1:1 to `ThemeExtension<BmkgColors>` (`BmkgColors.light` and `BmkgColors.dark`) in Flutter.
- **`BMKG Dimension`** (`VariableCollectionId:80:633`, `Default` mode, 14 float variables): `space/4`, `space/8`, `space/12`, `space/16`, `space/20`, `space/24`, `space/32`, `radius/8`, `radius/12`, `radius/16`, `radius/20`, `radius/24`, `radius/full`, and `size/tap` (`48`).
- **Dark Mode Frames** (10 frames across `SCR-02` ×2, `SCR-03`, `SCR-04`, `SCR-05`, `SCR-06`, `SCR-07` ×2, `SCR-08`, `SCR-10`): clones of Light frames rebound to `BMKG Color (Dark)` with 1px `border/subtle` hairlines on cards (`radius >= 12`) and along the top curved edge of `BmkgBottomNav`.
- **Embedded Alpha Tokens**: Translucent white layers over the Hero Gradient use `overlay/on-brand-8|12|16|22`, Hero ambient glows use `brand/glow-iris` and `brand/glow-mint`, and 16% alert tints/borders use `*-alpha-16` tokens so alpha values remain intact across Figma component instances.
- **Variable Binding & Tap Targets**: Active frames bind fills, strokes, and radii (`radius/*`) to tokens, with minimum `48dp` interactive hit targets (`size/tap`).

---

## 1. Screen Inventory (`SCR-01`–`SCR-11`)

Baseline viewport is `360x800` dp (Android), with responsive scaling up to `390x844` pt (iOS) and `430dp` width, verified at `1.3x` text scale. All screen examples share a single unified dataset (§1.1). User-facing UI copy is in Indonesian (`id-ID`).

| ID | Screen | Layout & Behavior Specification |
| :--- | :--- | :--- |
| `SCR-01` | **Mulai & Masuk** *(Email-First Auth)* | **Step 1**: `BmkgLogoMark` + BMKG wordmark + *"Atur uang tanpa ribet"* + ambient Iris/Mint glow + 1 Email field + `Lanjutkan` in `BmkgActionBar` (no Login/Register tabs, no invite-code field). **Step 2A**: email chip + `Ubah` + `BmkgPasswordField` (eye-toggle) + `Lupa kata sandi?` + `Masuk`. **Step 2B (Magic Link)**: green badge *"Diundang oleh [Admin]"* + read-only email + `Nama Panggilan` + password with min-8-char indicator + `Aktifkan Akun`. **Step 2C**: Solar email illustration + *"Kami sudah kirim link aktivasi ke [email]"* + `Buka Aplikasi Email` + `Kirim Ulang Link (60d)`. All auth primary actions use `BmkgActionBar` (transparent bottom bar that lifts `12dp` above the keyboard when open, matching the `Keyboard Terbuka` Figma frames). |
| `SCR-01B` | **Onboarding 2 Langkah** | Step indicator `1/2`. **Step 1**: *"Tambah Dompet Pertamamu"* + quick preset chips (`BCA`, `Mandiri`, `Jago`, `GoPay`, `OVO`, `DANA`, `Tunai`) + `BmkgAmountField` for opening balance. **Step 2** (skippable via `Lewati`): visual formula card `Total Saldo − Disisihkan = Aman Dipakai` + optional monthly saving target field. |
| `SCR-01C` | **Lupa & Buat Kata Sandi Baru** | Prefilled email confirmation + `Kirim Link Reset` → *"Cek Email Kamu"* (`Buka Aplikasi Email` + `Kirim Ulang (60d)`) → `Buat Kata Sandi Baru` (two `BmkgPasswordField` inputs) + `Simpan Kata Sandi`. Error states cover expired and already-used reset tokens. |
| `SCR-02` | **Beranda (Dashboard)** | Header with initial avatar + `Halo, Dina` + Inbox icon with pending dot. `BmkgHeroBalanceCard` (`188dp` height, Midnight-to-Iris gradient + Iris & Mint ambient glows; `Aman Dipakai` + `?` tooltip + eye toggle, hero amount, slim ratio bar, 2 tappable glass tiles `Total Saldo` & `Disisihkan`). 4 inline Quick Actions (`Catat`, `Scan Nota`, `Transfer`, `Dompet`). Compact Inbox Strip (shown only when `pending > 0`). Priority Goal compact card with `Chart/ProgressRing` + `~Mei 2027`. Recent Transactions (max 4 + `Lihat semua`; at least 2 full rows visible above `BmkgBottomNav` at `360x800`). `BmkgBottomNav` + Center FAB `+` (tap = `SCR-03`, long-press = quick menu). |
| `SCR-03` | **Catat & Edit Transaksi** | `BmkgTopBar` (`×`, title, camera icon → Scan Nota). `BmkgSegmentControl` (`Keluar` / `Masuk` / `Transfer`). Tappable Hero Amount Box (active border reflects type: `semantic/expense-fg` / `income-fg` / `transfer-fg`). Quick preset chips (`+10rb`, `+20rb`, `+50rb`, `+100rb`). Compact `BmkgCallout` showing **Aman Dipakai** & Goal impact. Twin `BmkgSelectorCard` row (`160×52` each: `Kategori · Auto` and `Dompet` without truncating category names). Flexible `Catatan` field + `BmkgDatePill` (`48dp` height: `Hari ini` / `4 Des`, visible on `Keluar`, `Masuk`, and `Transfer`). Smart Input Mode switches cleanly between `BmkgKeypad` (for Nominal and Transfer `Biaya admin` with `Gratis`/`2.500`/`6.500` presets), system text keyboard (`NoteKeyboard`), and `Collapsed` state, with `Simpan` anchored `12dp` above the active pad/keyboard (`~688dp` total height). Type-specific note placeholders: *"mis. nasi padang"*, *"mis. uang saku"*, *"mis. isi saldo GoPay"*. |
| `SCR-04` | **Scan Nota (Kamera & Galeri)** | Full-bleed camera viewfinder (`BoxFit.cover`, `bg/camera`) with top/bottom gradients, 4 clean curved corner guide brackets, Flash/Torch toggle, `Galeri`, shutter button, and `Manual` fallback. Compact stepped loading indicator. Instant OCR Preview (thumbnail + compressed KB size + locally extracted Merchant/Nominal/Date/Category) + single save CTA `Kirim ke Inbox Review` + `Foto Ulang`. |
| `SCR-05` | **Inbox Review** | Queue count header + filter pills (`Semua`, `Notif`, `Nota`, `Rutin`). Spacious candidate cards with source badge, timestamp, `Duplikat?` badge, and receipt thumbnail (tappable zoom). Ready cards show `Tolak` icon (`48dp`) + `Edit` (secondary) + `Setujui` (primary CTA). Incomplete cards show `Tolak` icon + single full primary button `Lengkapi & Setujui`. |
| `SCR-06` | **Kantong & Goals** | `BmkgTopBar` + `+` action. Summary Card with 10dp segmented bar and legend (`Disisihkan 53%` / `Aman Dipakai 47%`). Deficit state shows `BmkgStatusBanner` (*"Kantong Melebihi Saldo"*, Inset Rounded Alert Card with `Sesuaikan` CTA) and full `semantic/expense-fg` bar labeled `Melebihi saldo 4%` (no green bar). `Aktif` / `Selesai & Arsip` filter. Priority Goal hero card (`Chart/GoalProgressBar` with thumb + percentage badge + `BmkgInsightStrip` `OnTrack` / `Warning`). Other pockets use compact cards with `Chart/ProgressRing`. Tapping opens Pocket Detail Sheet (progress, `Isi` & `Tarik`, `Ubah`, last 5 allocations). |
| `SCR-07` | **Laporan & Riwayat** | Segmented `Ringkasan` / `Riwayat`. Right AppBar calendar icon opens `Kustom` date range (displays removable pill `1–15 Des ×` when active). **Ringkasan**: 3 full-width period chips (`Minggu ini`, `Bulan ini`, `3 Bulan`), unified Cashflow card (~`112dp`: Surplus + `Pemasukan` \| `Pengeluaran`), `Pengeluaran per kategori` card with `BmkgChartToggle` (`Donut \| Bar Tren`), interactive `Chart/Donut` (`212dp`, `26dp` ring, `3.8°` effective gap, `5.5px` rounded annular arcs, center total), 6-period `Chart/BarTrend` with floating tooltip pill, and 2-line category breakdown (`BmkgIconBadge` `36dp` + full category name + amount + percentage badge + `6dp` category-colored bar). **Riwayat**: search pill + filter chips (`Semua`, `Keluar`, `Masuk`, `Transfer`, `Filter`) + date-grouped list (`Hari ini`, `Kemarin`, `2 Des`) with single-line ellipsis titles. Tapping opens Transaction Detail + receipt photo viewer. |
| `SCR-08` | **Dompet & Rekening** | `BmkgTopBar` `+` to add wallet. Total Balance summary card. Collapsible groups: `Bank`, `E-Wallet`, `Tunai`, `Diarsipkan`. Action sheet (`Ubah Nama`, `Arsipkan`, `Hapus`). Primary CTA `Tambah Dompet` shown only in Empty State. No Category management tab. |
| `SCR-09` | **Jadwal Rutin** | `BmkgTopBar` with `?` (feature explanation sheet) and `+` (create schedule). Clean schedule cards (`Inbox` / `Otomatis` badge, next due date). Primary CTA `Tambah Jadwal` shown only in Empty State. Single-column form sheet (`BmkgAmountField`, `BmkgPickerField`). |
| `SCR-10` | **Pengaturan** | Tappable Profile Card (avatar initial, name, email, `Admin` badge). Groups: `Keuangan` (`Dompet & Rekening`, `Jadwal Rutin`), `Otomatisasi` (`Deteksi Notifikasi` on Android / `BmkgCallout` notice on iOS), `Tampilan & Privasi` (`Tema Aplikasi` Terang/Gelap/Sistem with circular-reveal transition, `Sembunyikan Saldo`, `Pengingat Harian` with `Jam Pengingat` revealed when ON), `Akun & Akses` (`Kelola Undangan` for Admin only, `Edit Profil` for name/email updates, `Ganti Kata Sandi`), and standalone `Keluar` card (`BmkgConfirmSheet`). Footer version label reads **`BMKG v1.0.0`**. Notification Detection Error uses a calm `Terhenti` status dot in the toggle card plus a single Inset Rounded Alert Card (*"Deteksi terhenti di latar belakang"* + `Atur Pengaturan Baterai`), never stacked banners. |
| `SCR-11` | **Kelola Undangan (Admin)** | `Email teman` input + `Kirim Undangan` + `Salin Link`. Invitation list with status badges (`Menunggu`, `Bergabung`, `Kedaluwarsa`, `Dibatalkan`) and `Kirim Ulang` / `Batalkan` actions (`Batalkan` uses `BmkgButton` `GhostDestructive`). |

### 1.1 Unified Mockup Dataset

| Metric | Value |
| :--- | :--- |
| Total Saldo | `Rp 5.200.000` (`BCA 3.100.000` + `GoPay 1.550.000` + `Tunai 550.000`) |
| Disisihkan | `Rp 2.750.000` (`53%`) = Laptop Kuliah `1.500.000 / 3.000.000` (`50%`, `~Mei 2027`) + Dana Darurat `750.000 / 3.000.000` (`25%`, `~Agu 2027`) + Liburan Bali `500.000 / 1.000.000` (`50%`, `~Feb 2027`) |
| Aman Dipakai | `Rp 2.450.000` (`47%`); monthly surplus `+Rp 300rb` |
| December Report | Income `2.300.000`, Expense `1.240.000`, Surplus `+1.060.000`. Categories: Makan & Minum `34%` (`421.600`), Transportasi `20%` (`248.000`), Kos & Tagihan `16%` (`198.400`), Belanja `12%` (`148.800`), Hiburan `10%` (`124.000`), Lainnya `8%` (`99.200`) |
| Deficit Scenario (`SCR-06`) | Allocations exceed balance by `Rp 120.000`; `Aman Dipakai` `−Rp 120.000`; label `Melebihi saldo 4%` |

### 1.2 Interactive Chart & Privacy Showcase Frames

| Frame | Figma Node | Details |
| :--- | :--- | :--- |
| `SCR-07 · Ringkasan — Segmen Terpilih (Interaktif)` | `115:30540` | `Chart/Donut` `State=Selected` (e.g., Makan & Minum 34%): selected arc pops out `+6dp`, other slices dim to `40%`, `tooltip/bg` pill attaches to the slice, center updates to category name + amount + `Lihat 8 transaksi →` pill (jumps to filtered `Riwayat`; tapping outside resets to Total Pengeluaran), and the matching breakdown row highlights with `bg/subtle` + category accent border. |
| `Showcase · Tier 1 · BmkgToast — Hide Balance Aktif (tanpa nominal)` | `115:31239` | Demonstrates privacy-safe toast copy without currency amounts when **Hide Balance** is active. |

---

## 2. Primary User Flows

1. **Email Invitation Activation**: Admin invites email (`SCR-11`) → Magic Link → `SCR-01` Step 2B (`Aktifkan Akun`) → `SCR-01B` → `SCR-02`.
2. **Email-First Sign-In & Self-Service Reset**: `SCR-01` Step 1 (Email) → Step 2A (Password) → `SCR-02`; or `Lupa kata sandi?` → `SCR-01C` → Magic Link → `Buat Kata Sandi Baru` → `SCR-02`.
3. **Mindful Spending Entry**: `SCR-02` → Center FAB `+` (1 tap) → `SCR-03` → enter amount → review **Aman Dipakai** & Goal impact callout → `Simpan` → `BmkgToast` → `SCR-02`.
4. **Automated Capture & Review**: Android Notification / `SCR-04` (Scan Nota) / `SCR-09` (Recurring) → `SCR-02` Inbox badge & strip → `SCR-05` → 1-tap `Setujui` (or quick edit) → balances & `SCR-07` update immediately.
5. **Virtual Allocations**: `Kantong` tab (`SCR-06`) → Pocket Detail Sheet → `Isi` / `Tarik` → `Aman Dipakai` on `SCR-02` recalculates without altering real wallet balances.
6. **Expense Drill-Down**: `SCR-07` `Ringkasan` → tap Donut slice or category row → `Lihat N transaksi →` → `Riwayat` filtered to that category.
7. **Account & Admin Management**: `SCR-10` → `Edit Profil` (update name/email) / `Ganti Kata Sandi` / `Kelola Undangan` (`SCR-11`, Admin only).

---

## 3. Visual Direction & Navigation

- **Character**: Clean, airy, modern, Gen Z friendly; built around *3-Second Glance* readability and *Progressive Disclosure* (details in sheets, `?` tooltips, and segmented sub-tabs).
- **60-30-10 Palette (*Obsidian Ink & Periwinkle Iris*)**:
  - **60%** clean neutrals (`bg/canvas` + `bg/surface`).
  - **30%** dark editorial anchor (`brand/cta` for primary buttons, Midnight-to-Iris gradient on `BmkgHeroBalanceCard`).
  - **10%** `Periwinkle Iris` accent (`brand/primary`) reserved for Center FAB `+`, active tab, active switches, Goal progress, focus borders, priority badges, and links.
  - **4 Companion Semantic Accents**: Seafoam Mint (income, surplus, reached), Glacier Sky (internal transfers), Rose-Coral (expense, deficit, destructive), Honey Amber (warnings, Inbox).
- **Navigation**: 4-tab `BmkgBottomNav` (**Beranda**, **Laporan**, **Kantong**, **Pengaturan**) surrounding an elevated gradient Center FAB `+` inside a concentric curved cradle (`6dp` breathing gap + `12dp` C1 fillet). Active tabs use `solar:*-bold` (`brand/primary`) + `brand/text` label (**no dot indicator below icons**); inactive tabs use `solar:*-linear` (`text/muted`).
- **Numeric Hierarchy**: All amounts, percentages, and numeric dates use `tabular-nums` (`tnum`) formatted as `Rp 150.000`. When **Hide Balance** is active, amounts mask to `•••••` (including the Donut center and Bar Trend tooltip; toasts omit amounts).

---

## 4. Component Inventory (`COMPONENT_SET` Figma ↔ `apps/mobile/lib/design_system/`)

| Figma Component | Flutter File | Variants & Specification |
| :--- | :--- | :--- |
| `Icons/Solar` (`115:20521`) | `icons.dart` | Single Solar icon family with 3 contextual roles (§7.5): `bold-duotone`, `linear`, and `bold`. |
| `BmkgButton` | `buttons.dart` | `Variant`: Primary (`brand/cta` + `text/on-cta`), Secondary (`brand/soft`), Ghost, Destructive, GhostDestructive (`semantic/expense-text`) × `Size`: `md` (`48dp`), `sm` (`40dp`) × `State`: Default, Loading, Disabled (30 variants). |
| `BmkgIconButton` | `buttons.dart` | `Style`: Ghost, Tonal, Surface (`48×48` circle with card shadow in Light / hairline in Dark), Destructive, OnBrand. |
| `BmkgSegmentControl` | `controls.dart` | 2 or 3 segments; active pill uses `bg/surface` + Dark hairline + `text/primary` over `bg/subtle`. |
| `BmkgPillChip`, `BmkgBadge`, `BmkgSwitch` | `controls.dart` | Chip `state`: default, selected (`brand/primary` + `text/on-brand`, `36dp` visual height, `48dp` touch target; optional icon & clear `×`). Badge `tone`: brand, income, expense, warning, transfer, neutral. Switch ON = `brand/primary`. |
| `BmkgInput` (Text / Password / Amount / Picker), `BmkgSelectorCard`, `BmkgDatePill`, `BmkgKeypad` | `inputs.dart` | Input states: default, focused (`brand/primary` `2px`), error (inline icon + text), disabled. `BmkgPasswordField` includes eye-toggle. `BmkgAmountField` adds `Rp` prefix, clear `×`, thousands grouping, preset chips, iOS Done bar. `BmkgSelectorCard`: `160×52`, `radius/12`. `BmkgDatePill`: `48dp` height. `BmkgKeypad`: `paddingTop: 12`, 4×`48dp` rows + sticky `Simpan` (`~264dp`, no extra header bar). |
| `BmkgCard`, `BmkgHeroBalanceCard`, `BmkgIconBadge`, `BmkgSectionHeader`, `BmkgInsightStrip`, `BmkgLogoMark`, `BmkgSplashView` | `cards.dart` | Hero Card: `188dp` height, `radius/20`, `Hidden` (`No`/`Yes`). `BmkgIconBadge`: `Squircle`/`Circle` × `32/40/48/64`. `BmkgSectionHeader`: `24dp` visual height with `48dp` hit outset. `BmkgInsightStrip`: `OnTrack`/`Warning`, `radius/12`. `BmkgLogoMark` (`CustomPainter`, `48×48`, `radius/16`) + `BmkgSplashView` cold-start match. |
| `Chart/Donut`, `Chart/ProgressRing`, `Chart/GoalProgressBar`, `Chart/BarTrend` | `charts.dart` | Native `CustomPainter` (zero chart dependencies). `BmkgDonutChart`: `212dp`, `26dp` ring, `3.8°` effective gap, `5.5px` rounded annular arcs, automatic top-4 + `"N kategori lainnya"` grouping when `> 5` categories, `5.5%` minimum visual floor for tiny slices while preserving exact values/percentages, states `Data`/`Empty`/`Hidden`/`Selected`. `BmkgProgressRing`: `52dp`, `6dp` rounded stroke. `BmkgGoalProgressBar`: `10dp` gradient bar + `16dp` thumb. `BmkgBarTrend`: 6 periods + floating dark tooltip + `BmkgChartToggle`. |
| `BmkgToast`, `BmkgCallout`, `BmkgStatusBanner`, `BmkgEmptyState` / `BmkgLoadError`, `BmkgSkeleton` | `feedback.dart` | 4-Tier Feedback (§5) + shimmer skeleton respecting `disableAnimations`. |
| `BmkgBottomSheet`, `BmkgConfirmSheet`, `BmkgSessionExpiredModal` | `sheets.dart` | ConfirmSheet (`default`, `destructive`) + single centered non-dismissible modal for `401` Session Expired. |
| `BmkgBottomNav`, `BmkgTopBar`, `System/StatusBar` | `navigation.dart` | Curved cradle `BmkgBottomNav` + gradient Center FAB; `BmkgTopBar` (`Root`/`Detail`/`Modal`) with circular Surface right actions (`paddingRight: 16`). |
| `BmkgTransactionTile`, `BmkgGoalCard`, `BmkgInboxCard`, `BmkgAccountCard`, `BmkgListRow`, `BmkgQuickAction` | `domain_cards.dart` | Uniform domain cards and single-line ellipsis transaction rows across all feature screens. |

---

## 5. 4-Tier Feedback System

| Tier | Component | Usage | Visual Specification |
| :--- | :--- | :--- | :--- |
| 1 | `BmkgToast` | Lightweight confirmations (saved, copied, processed elsewhere) | Floating top (`SafeArea.top + 8`, `16dp` margin), `bg/surface-elevated`, ~`60dp` height, `radius/16`, `Elevation/Raised`, swipe-up dismiss. Omits currency amounts when Hide Balance is active. |
| 2 | `BmkgCallout` | Inline form context (spending impact, submit errors above CTA, iOS notice) | `48–68dp` height, `12/14` padding, `semantic/*-bg` + `1px` `*-alpha-16` border, `solar:*-bold` icon, `radius/16`. |
| 3 | `BmkgStatusBanner` | Persistent condition (`Offline` > `Permission` > `Deficit` > `Inbox`), max 1 | **Inset Rounded Alert Card**: `16dp` horizontal margin, `radius/16`, `semantic/*-bg` + `1px` `*-alpha-16` border, `36dp` `*-alpha-16` icon circle with high-contrast `semantic/*-text` icon (`>= 4.07:1` Light / `5.27:1` Dark), compact `36dp` solid action button (`48dp` hit area), `12dp` vertical spacing. |
| 4 | `BmkgConfirmSheet` | Destructive or critical confirmations | Bottom sheet (`radius/24` top), squircle tone icon, title + explanation, full-width confirm + ghost `Batal`. Centered modal reserved solely for Session Expired (`401`). |

One condition is communicated once: avoid stacking a top banner, subtitle, and callout for the same issue.

---

## 6. Mandatory UI States

Every screen defines variants across four states (where applicable):
- **Empty**: `BmkgEmptyState` (Solar `bold-duotone` icon in tinted squircle + title + 1-sentence guidance + primary CTA).
- **Loading**: `BmkgSkeleton` shimmer mirroring the actual card/list geometry (no full-screen spinners except inside submit buttons).
- **Error**: `BmkgCallout` or `BmkgLoadError` following `[What happened] + [Why] + [Next step]` with `Coba Lagi` (forms preserve user input).
- **Permission Denied / Unauthorized**: Camera/Gallery education (`SCR-04`), Android Notification Listener & Daily Nudge prompts + iOS callout (`SCR-10`), non-admin guard (`SCR-11`), and `BmkgSessionExpiredModal` (`401`).

---

## 7. Design Tokens (Source of Truth: Figma Variables)

### 7.1 `BMKG Color` (Light & Dark Modes, WCAG AA Verified)

Text contrast `>= 4.5:1` and control borders `>= 3:1` in both modes. `*-fg` tokens are restricted to icons, bars, and chart segments; readable text always uses `*-text` on `*-bg` or surface.

| Token | Light | Dark | Usage |
| :--- | :--- | :--- | :--- |
| `bg/canvas` | `#F6F7FA` | `#0C0D14` | Screen background |
| `bg/surface` | `#FFFFFF` | `#151621` | Cards, sheets, bottom nav |
| `bg/surface-elevated` | `#FFFFFF` | `#1E2030` | Modals, toasts, picker sheets |
| `bg/subtle` | `#EEF0F5` | `#202233` | Segment tracks, neutral chips, filled inputs |
| `bg/skeleton` | `#E3E6EE` | `#232538` | Shimmer base |
| `bg/skeleton-highlight` | `#F3F5FA` | `#2E314A` | Shimmer highlight |
| `bg/scrim` | `#14162480` | `#000000B3` | Sheet & modal scrim |
| `bg/camera` | `#12131F` | `#05060B` | `SCR-04` viewfinder canvas |
| `border/subtle` | `#E6E8F0` | `#26283B` | Hairline dividers, Dark card borders, input rest stroke |
| `border/control` | `#858CA0` | `#636882` | Switches and standalone controls (`3.36:1` L / `3.28:1` D) |
| `text/primary` | `#141624` | `#F3F4FA` | Primary copy & amounts |
| `text/secondary` | `#52586B` | `#A3A8BC` | Subtitles & metadata |
| `text/muted` | `#636A80` | `#858BA3` | Placeholders & inactive nav icons |
| `text/disabled` | `#9CA2B5` | `#54586E` | Disabled controls only |
| `brand/cta` | `#161826` | `#F3F4FA` | Primary buttons (`Simpan`, `Lanjutkan`, `Setujui`) |
| `brand/cta-pressed` | `#26293D` | `#DCE0F0` | Primary button pressed state |
| `text/on-cta` | `#FFFFFF` | `#12131F` | Text on `brand/cta` |
| `brand/primary` | `#5552D9` | `#9395FF` | **Periwinkle Iris**: FAB `+`, active tab, switch ON, progress, focus border |
| `brand/pressed` | `#4340BF` | `#7E80F5` | Iris pressed state |
| `brand/soft` | `#EFEFFF` | `#232345` | Icon tint, priority badge, secondary button fill |
| `brand/text` | `#4643C7` | `#A7A9FF` | Brand text & links |
| `text/on-brand` | `#FFFFFF` | `#0D0E1A` | Text/icons on `brand/primary` |
| `text/on-brand-muted` | `#E6E6FF` | `#262750` | Secondary text on `brand/primary` |
| `brand/hero-start` | `#161729` | `#1B1B36` | Hero gradient start |
| `brand/hero-end` | `#2C2B5E` | `#101122` | Hero gradient end |
| `brand/glow-iris` / `brand/glow-mint` | `#6D6FF2` @28% / `#34D399` @14% | same | Hero ambient corner glows |
| `text/on-hero` / `text/on-hero-muted` | `#FFFFFF` / `#D4D6F5` | `#F3F4FA` / `#B9BCE6` | Text on Hero Card |
| `overlay/on-brand-8` / `-12` / `-16` / `-22` | `#FFFFFF` @8 / 12 / 16 / 22% | same | Glass tiles & dividers on Hero Card |
| `tooltip/bg` / `tooltip/text` | `#161826` / `#FFFFFF` | `#F3F4FA` / `#12131F` | Donut & Bar Trend floating tooltip pill |
| `semantic/income-fg` / `-text` / `-bg` | `#10B981` / `#117A4B` / `#E8F8F0` | `#34D399` / `#5CE1A8` / `#0F2B20` | Income, surplus, reached (Seafoam Mint) |
| `semantic/expense-fg` / `-text` / `-bg` | `#E5484D` / `#C23030` / `#FDEEEE` | `#FB7175` / `#FCA5A5` / `#38181C` | Expense, deficit, error, destructive (Rose-Coral) |
| `semantic/warning-fg` / `-text` / `-bg` | `#D97706` / `#9E5306` / `#FFF5E4` | `#F59E0B` / `#FCD34D` / `#33240C` | Warning, Inbox (Honey Amber) |
| `semantic/transfer-fg` / `-text` / `-bg` | `#0284C7` / `#0369A1` / `#E8F5FD` | `#38BDF8` / `#7DD3FC` / `#0F2738` | Internal Transfer (Glacier Sky) |
| `semantic/expense-alpha-16` | `#E5484D29` | `#FB717529` | 16% danger banner/callout border & icon circle |
| `semantic/warning-alpha-16` | `#D9770629` | `#F59E0B29` | 16% warning banner/callout border & icon circle |
| `semantic/income-alpha-16` | `#10B98129` | `#34D39929` | 16% success callout border & tint |
| `semantic/transfer-alpha-16` | `#0284C729` | `#38BDF829` | 16% transfer info border & tint |
| `brand/alpha-16` | `#5552D929` | `#9395FF29` | 16% Inbox banner / info callout border & icon circle |
| `neutral/alpha-16` | `#636A8029` | `#858BA329` | 16% Offline banner border & icon circle |

Note: Input fields and selector cards use `border/subtle` at rest for a refined surface, shifting to `brand/primary` `2px` on focus; `border/control` remains active on switches and standalone controls.

### 7.2 System Categories (`category/<slug>/fg` & `category/<slug>/bg`)

Used for `bold-duotone` Solar icons in tinted squircles and Donut segments. Zero hardcoded hex colors in `features/`.

| Category | Token | Solar Icon | Light fg / bg | Dark fg / bg |
| :--- | :--- | :--- | :--- | :--- |
| Makan & Minum | `category/food` | `cup-hot` | `#E5484D` / `#FDEEEE` | `#FB7175` / `#38181C` |
| Transportasi | `category/transport` | `scooter` | `#5552D9` / `#EFEFFF` | `#9395FF` / `#232345` |
| Kos & Tagihan | `category/housing` | `bolt` | `#0284C7` / `#E8F5FD` | `#38BDF8` / `#0F2738` |
| Belanja | `category/shopping` | `bag` | `#D97706` / `#FFF5E4` | `#F59E0B` / `#33240C` |
| Hiburan | `category/entertainment` | `clapperboard-play` | `#DB2777` / `#FDF0F6` | `#F472B6` / `#381529` |
| Pendidikan | `category/education` | `square-academic-cap` | `#0D9488` / `#E6F7F5` | `#2DD4BF` / `#0E2C2A` |
| Kesehatan | `category/health` | `medical-kit` | `#10B981` / `#E8F8F0` | `#34D399` / `#0F2B20` |
| Biaya Admin | `category/admin` | `bill-list` | `#64748B` / `#EEF0F5` | `#94A3B8` / `#202233` |
| Uang Saku | `category/allowance` | `hand-money` | `#10B981` / `#E8F8F0` | `#34D399` / `#0F2B20` |
| Gaji & Freelance | `category/salary` | `case-round` | `#0D9488` / `#E6F7F5` | `#2DD4BF` / `#0E2C2A` |
| Hadiah & Bonus | `category/gift` | `gift` | `#8B5CF6` / `#F3EEFE` | `#A78BFA` / `#251C40` |
| Cashback & Refund | `category/cashback` | `undo-left-round` | `#0284C7` / `#E8F5FD` | `#38BDF8` / `#0F2738` |
| Lainnya (income & expense) | `category/other` | `widget` | `#64748B` / `#EEF0F5` | `#94A3B8` / `#202233` |

### 7.3 Typography

- **Font Family**: `Plus Jakarta Sans` with `FontFeature.tabularFigures()` (`tnum`) enforced on all monetary amounts, percentages, and numeric dates.
- **Scale**: `Amount/Hero` (`36/44 Bold, -1%`), `Amount/Display` (`24/32 Bold`), `Heading/Screen` (`20/28 SemiBold`), `Heading/Section` (`16/24 SemiBold`), `Body/Strong` (`14/20 SemiBold`), `Body/Regular` (`14/20 Regular`), `Caption/Medium` (`12/16 Medium`).

### 7.4 `BMKG Dimension`, Radius & Elevation

- **Spacing**: `space/4`, `space/8`, `space/12`, `space/16`, `space/20`, `space/24`, `space/32`.
- **Tap Target**: `size/tap` = `48` minimum.
- **Radius**: `radius/8` (micro badge), `radius/12` (inputs, buttons, active segment, selector cards), `radius/16` (cards, toasts, callouts, banners), `radius/20` (Hero Card), `radius/24` (top corners of bottom sheets), `radius/full` = `999` (pills, chips, FAB).
- **Elevation (Light)**: `Elevation/Card` (`0, 12`, blur `32`, `#1E1842` @ 5%), `Elevation/Raised` (`0, 8`, blur `24`, `#1E1842` @ 12%).
- **Elevation (Dark)**: shadowless; uses surface luminance steps (`bg/surface` → `bg/surface-elevated`) + `1px` `border/subtle` hairlines.
- **Theme Transition**: `BmkgThemeTransition` uses a circular reveal snapshot when switching Light/Dark modes to avoid low-contrast intermediate color interpolation frames.

### 7.5 Iconography (`Solar Icons` — 3 Contextual Roles)

All icons belong to the rounded **Solar Icons** family (`solar:*` in Figma ↔ `solar_iconkit` in Flutter via `BmkgIcons` / `BmkgIcon` in `icons.dart`), divided by UI role:

1. **`Solar Bold Duotone` (`solar:*-bold-duotone` ↔ `BmkgIconRole.content`)** — Content, expressive, and tinted-container icons: all 13 transaction categories (§7.2), 4 Beranda Quick Actions (`add-circle`, `scanner`, `transfer-horizontal`, `wallet`), wallet/app icons (`bank`, `smartphone`, `banknote-2`), Settings squircle icons, Goal cards, Compact Inbox Strip, and large (`48–64px`) illustrations in `BmkgEmptyState`, `BmkgConfirmSheet`, and Auth/Onboarding.
2. **`Solar Linear` (`solar:*-linear` ↔ `BmkgIconRole.chrome`)** — Chrome, inactive nav tabs, and utility controls: `BmkgTopBar` & Beranda header (`arrow-left`, `close`, `add`, `question-circle`, `camera`, `calendar`, `inbox`), Hero card utilities (`question-circle`, `eye`/`eye-closed`, `alt-arrow-right`), inactive Bottom Nav tabs (`home`, `pie-chart`, `money-bag`, `settings`), Center FAB (`add`), keypad (`backspace`), input clear (`close-circle`), `BmkgDatePill` (`calendar`), search/filter/chevron/chart-toggle (`magnifier`, `filter`, `pie-chart`, `chart-2`), row actions (`pen`, `trash-bin-trash`, `copy`, `refresh`, `archive`, `logout-2`, `menu-dots`, `gallery`, `bolt`, `user`), `wi-fi-off`, and `BmkgInsightStrip` (`arrow-right-up` / `arrow-left-down`).
3. **`Solar Bold` (`solar:*-bold` ↔ `BmkgIconRole.emphasis`)** — Active Bottom Nav tabs (`home-bold`, `pie-chart-bold`, `money-bag-bold`, `settings-bold` in `brand/primary`, without bottom dots) and high-contrast status/alert icons (`danger-triangle-bold`, `check-circle-bold`, `close-circle-bold`, `info-circle-bold`, `inbox-bold`) in `BmkgStatusBanner`, `BmkgCallout`, and `BmkgToast`.

### 7.6 App Assets (Launcher Icon & Splash)

- **Source Mark**: `BmkgLogoMark` (`48×48`, `radius/16`): diagonal gradient `brand/hero-start → brand/hero-end`, Iris glow, open white ring (center `(24,24)`, radius `12`, stroke `5`, rounded ends, `274°` arc from `-13°` clockwise), and `#10B981` mint dot (`Ø8` at `(31,14)` in `MarkPainter`). Rendered natively by `CustomPainter` in Flutter and generated for native assets via `apps/mobile/tool/app_icons/`.
- **Android**: Adaptive Icon (`mipmap-anydpi-v26/ic_launcher.xml`) with gradient+glow background (`ic_launcher_background.png`), ring+dot foreground (`ic_launcher_foreground.png`), Android 13 monochrome (`ic_launcher_monochrome.png`), and legacy `mipmap-*/ic_launcher.png`.
- **iOS**: Opaque `AppIcon.appiconset` + `LaunchImage` + `LaunchBackground`.
- **Splash**: `bg/canvas` (`#F6F7FA` Light, `#0C0D14` Dark via `values-night`) + centered `160dp` mark (`drawable-*/splash_icon.png`, `288dp` canvas for Android 12+ `values-v31`), matched 1:1 by the initial Flutter frame `BmkgSplashView` for seamless cold start.
