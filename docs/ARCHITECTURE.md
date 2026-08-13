# Arsitektur BMKG

Dokumen ini menjelaskan struktur base-code yang sudah disiapkan dan langkah
untuk mulai menjalankannya.

## Stack

| Layer | Pilihan | Alasan singkat |
|---|---|---|
| State management | `flutter_riverpod` | Testable, tanpa `BuildContext` di layer logic, cocok untuk stream data lokal (saldo/transaksi yang reaktif). |
| Navigasi | `go_router` | Deklaratif, mendukung nested navigation (bottom nav) via `ShellRoute`. |
| Database lokal | `drift` (SQLite) + `drift_flutter` | Data keuangan bersifat relasional (rekening ↔ transaksi ↔ kategori ↔ pocket) — cocok dengan SQL, query reaktif (`.watch()`) langsung dipakai provider. |
| Chart laporan | `fl_chart` | Ringan, cukup untuk bar chart cashflow & bisa dikembangkan ke pie chart kategori. |
| Scan nota | `image_picker` + `google_mlkit_text_recognition` | OCR on-device (gratis, jalan offline), lihat catatan status di bawah. |
| Export | `excel` + `share_plus` | Generate `.xlsx` lalu dibagikan/disimpan (jalur termudah menuju integrasi Google Sheets/Excel). |

Tidak memakai code-gen `freezed`/`json_serializable` untuk entity domain agar
setup lebih ringan — model data memakai row class hasil generate Drift
langsung sebagai domain model. Satu-satunya code generator yang wajib
dijalankan adalah `build_runner` untuk Drift.

## Struktur folder

```
lib/
  main.dart                # entry point, init locale id_ID
  app.dart                 # MaterialApp.router + theme

  core/                     # semua hal lintas-fitur
    constants/              # warna, dsb.
    theme/                  # ThemeData light/dark
    router/                 # go_router config + daftar path route
    utils/                  # formatter mata uang & tanggal
    database/               # Drift: tabel + AppDatabase (+ seed data awal)
    services/               # abstraksi OCR, notification listener, export
    providers/               # provider singleton (mis. AppDatabase)

  shared/
    widgets/                # widget dipakai lintas fitur (app shell, empty state)

  features/
    accounts/               # rekening (tunai/bank/e-wallet)
    categories/              # kategori transaksi
    pockets/                 # money pocket
    transactions/            # daftar transaksi + form tambah manual
    scan_receipt/            # skema 1: baca otomatis dari nota
    reports/                 # cashflow, breakdown kategori, export
    dashboard/                # halaman Home
    ai_recommendation/        # placeholder fitur roadmap
    settings/                 # pengaturan & entry point fitur lain
```

Tiap fitur mengikuti pola ringan (bukan full Clean Architecture, supaya tidak
over-engineered untuk ukuran app ini saat ini):

```
features/<nama_fitur>/
  data/         # repository yang membungkus query ke AppDatabase
  providers/    # Riverpod provider (state + akses repository)
  pages/        # halaman (widget level Scaffold)
  widgets/      # widget kecil khusus fitur tsb
```

## Alur data pengeluaran (dua skema, sesuai README)

1. **Otomatis dari nota** — `features/scan_receipt` → ambil foto/nota →
   `OcrService` (saat ini stub, lihat status di bawah) mengekstrak
   merchant/nominal/tanggal → mengisi `AddTransactionPage`.
2. **Manual** — `features/transactions/pages/add_transaction_page.dart` →
   pengguna memilih sendiri rekening sumber dana, kategori, dan (opsional)
   money pocket.

Kedua jalur berujung ke `TransactionRecorder`
(`features/transactions/providers/transaction_providers.dart`) yang menyimpan
baris transaksi **sekaligus** menyesuaikan saldo rekening terkait — logika
ini disentralisasi supaya nantinya jalur ketiga (notifikasi otomatis) tinggal
memanggil method yang sama.

## Status implementasi & yang perlu disambungkan berikutnya

Base-code ini fokus menyiapkan arsitektur, model data, dan UI yang bisa
langsung dipakai. Beberapa bagian sengaja dibuat sebagai **stub/interface**
karena butuh implementasi native/platform-specific atau layanan eksternal:

- **OCR nota** (`core/services/ocr_service.dart`) — interface sudah ada,
  `MlKitOcrService` masih melempar `UnimplementedError`. Sambungkan ke
  `google_mlkit_text_recognition` lalu tulis heuristik parsing (regex
  nominal/tanggal, baris pertama = nama merchant, dsb).
- **Baca notifikasi otomatis** (`core/services/notification_listener_service.dart`)
  — Android-only, butuh `NotificationListenerService` native + izin
  "Notification Access". Belum ada implementasi native channel-nya.
- **AI Recommendation** (`features/ai_recommendation`) — masih halaman
  "Segera Hadir" sesuai roadmap di README.
- **Transfer antar rekening** — enum `TransactionType.transfer` sudah ada di
  skema database, tapi form manual saat ini baru menangani
  income/expense. `TransactionRecorder` punya `TODO` untuk logika
  debit-kredit dua rekening.

## Setup pertama kali

Flutter SDK belum terpasang di lingkungan tempat base-code ini dibuat,
sehingga folder platform (`android/`, `ios/`, dst.) dan file hasil code-gen
Drift (`*.g.dart`) belum di-generate. Langkah setelah clone/pull:

```bash
flutter create .                      # generate folder platform tanpa menimpa lib/
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # generate app_database.g.dart
flutter run
```

Jalankan `dart run build_runner watch --delete-conflicting-outputs` selama
development supaya `app_database.g.dart` otomatis ter-update saat tabel
Drift diubah.

Versi dependency di `pubspec.yaml` adalah perkiraan versi stabil terbaru
saat base-code ini ditulis — cek `flutter pub outdated` setelah `pub get`
pertama kali untuk menyesuaikan ke versi kompatibel terbaru.
