# Family Vault (Phase 2)

Encrypted family document vault. Phase 2 = security foundation:

- First-run setup (single device account, no public sign-up)
- Email + password login (PBKDF2-HMAC-SHA256, 600k iterations, random salt, constant-time compare)
- 6-digit PIN second factor + biometric unlock (`local_auth`, biometric-only)
- Keystore-backed secure storage; separate random 256-bit database key and master key
- Encrypted SQLite (Drift + SQLite3MultipleCiphers, SQLCipher format) in `vault.db`, app-private storage
- Auto-lock: 30 s in background, 3 min idle
- Android `FLAG_SECURE` (no screenshots / recent-apps preview)
- Riverpod state, GoRouter guarded by auth stage

## Build

```
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # generates app_database.g.dart
flutter analyze
flutter test
flutter build apk --release
```

Set `flutter.sdk` / `sdk.dir` in `android/local.properties` for your machine.
`minSdk` is 24. There is no password/PIN recovery by design.
