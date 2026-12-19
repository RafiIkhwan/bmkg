# BMKG Mobile (`apps/mobile`) — v1.0.0

Flutter mobile application for **BMKG (Bisa Mengatur Keuangan Genz)** (`v1.0.0+1`), targeting Android as the primary platform with iOS build support.

## Commands

```bash
flutter pub get
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=https://api.example.com
```

Android emulator builds default `API_BASE_URL` to `http://10.0.2.2:3000`. Release builds pass `-PAPP_LINK_HOST=<domain>` to configure Android App Links in `AndroidManifest.xml`.
