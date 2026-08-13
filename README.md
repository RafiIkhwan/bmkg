# Nama sementara

Nama sementara adalah aplikasi manajemen keuangan pribadi berbasis mobile yang membantu Gen Z mencatat pemasukan dan pengeluaran secara cepat, otomatis, dan rapi — lengkap dengan pengkategorian, laporan cashflow, dan (ke depannya) rekomendasi finansial berbasis AI.

## ✨ Fitur Utama

### Pencatatan Pengeluaran
- **Deteksi otomatis dari nota** — scan struk/nota belanja untuk otomatis mengenali sumber rekening/metode pembayaran dan detail transaksi.
- **Input manual** — catat pengeluaran secara manual dengan memilih rekening sumber dana.

### Pencatatan Pemasukan
- **Deteksi otomatis dari notifikasi aplikasi** — membaca notifikasi rekening digital/e-wallet untuk mencatat pemasukan maupun pengeluaran secara otomatis.

### Manajemen & Pelaporan
- **Pengkategorian transaksi** — kelompokkan transaksi ke dalam kategori (makan, transportasi, hiburan, dll).
- **Scan nota** — ekstraksi otomatis data dari foto nota/struk (nominal, merchant, kategori, jenis transaksi/transfer).
- **Money Pocket** — kantong-kantong keuangan terpisah untuk kebutuhan atau tujuan tertentu (tabungan, dana darurat, dll).
- **Laporan Keuangan (Cashflow)** — ringkasan arus kas masuk dan keluar dalam periode tertentu.
- **Export & Integrasi Spreadsheet** — ekspor data ke Excel atau sinkronisasi langsung dengan spreadsheet (Google Sheets/Excel).

## 🚀 Rencana Pengembangan (Roadmap)

- **AI Recommendation**
  - Rekomendasi alokasi keuangan / metode pembagian anggaran di awal (mis. skema 50/30/20) berdasarkan pola pengkategorian pengguna.
  - Rekomendasi instrumen investasi yang sesuai dengan cashflow dan profil data pribadi pengguna.

## 🛠️ Tech Stack

- **Mobile App:** Flutter
- **State management:** flutter_riverpod
- **Navigasi:** go_router
- **Database lokal:** Drift (SQLite)
- **Chart laporan:** fl_chart
- **Scan nota:** image_picker + google_mlkit_text_recognition
- **Export:** package `excel` + share_plus

## 🚀 Getting Started

Base-code (struktur folder, model database, dan halaman-halaman utama)
sudah tersedia di [lib/](lib/). Detail arsitektur & status implementasi
tiap fitur ada di [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

Setup pertama kali:

```bash
flutter create .                      # generate folder platform (android/, ios/, dll)
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # generate kode Drift
flutter run
```

## 📌 Status

Proyek masih dalam tahap awal pengembangan. Base-code Flutter (arsitektur,
database lokal, dan UI utama) sudah tersedia; fitur OCR nota, baca
notifikasi otomatis, dan AI recommendation masih berupa stub/placeholder
yang siap disambungkan ke implementasi sesungguhnya (lihat
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)).
