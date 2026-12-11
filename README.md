# Family Vault

An offline, encrypted family document vault for Android, built with Flutter.
Documents, bills and personal records stay on the device, encrypted at rest,
behind a password + PIN (or biometric) lock. There is no account server, no
cloud sync and no analytics: the release build declares **no `INTERNET`
permission**.

> Package / application ID: `com.example.family_vault` (kept unchanged so
> existing installs and their data keep working). Launcher name: **Family Vault**.

## Features

- **Family member vaults** - one section per person, plus custom sections you
  create, rename and delete (a section must be empty before it can be deleted).
- **Documents** - import from camera, gallery or a PDF; categories (ID Proofs,
  Medical, Property, Education, Photos / PDFs, Other), tags, optional expiry
  date with a status badge, in-app image and PDF viewer, and search
  across sections, titles and tags.
- **Bills** - amounts stored as integer paise, due dates, paid / overdue / due
  soon / upcoming status, recurrence (including monthly and yearly), and an
  optional receipt filed as an encrypted document.
- **Encrypted storage** - every file is encrypted with its own key; the
  database is encrypted too (see Security architecture).
- **Biometric / PIN lock** - first-run setup creates the single device account
  (email + password + 6-digit PIN). Day-to-day unlock is PIN or biometrics;
  a full sign-out asks for email + password again.
- **Dark / light / system theme.**
- **Encrypted backup & restore** - passphrase-protected `.fvault` file you save
  where you like, restorable on a fresh install from the setup screen.
- **No recovery by design** - there is no password / PIN / passphrase reset.

## Security architecture

Hardening was added in phases. Everything below is what the repository
actually implements.

### 6.1.1 Android hardening

- `allowBackup="false"`, plus `dataExtractionRules` (Android 12+) and
  `fullBackupContent` (Android 11 and lower) that exclude all app data from
  cloud backup and device transfer.
- `usesCleartextTraffic="false"` with a network security config that allows
  HTTPS to system CAs only. No `INTERNET` permission in the release manifest
  (the debug / profile manifests add it for Flutter tooling).
- Only the launcher activity is exported; it has no other intent filters.
- Release builds are never debuggable. Release signing credentials come from
  git-ignored `android/key.properties` or `FV_RELEASE_*` environment variables.

### 6.1.2 Encryption security

- **Files:** chunked AES-256-GCM ("FVLT" format), a random per-file key, a
  random nonce prefix per file, and per-chunk authentication that binds each
  chunk to its position and to the end of the file.
- **Database:** Drift on SQLite3MultipleCiphers (SQLCipher format, AES-256)
  with a random 256-bit database key.
- **Keys:** the database key and a separate master key (which wraps per-file
  keys) are generated with `Random.secure()` and kept in Android
  Keystore-backed secure storage.
- **Backups:** `.fvault` files use PBKDF2-HMAC-SHA256 on the passphrase and the
  same authenticated chunked encryption; wrong passphrases, tampering and
  truncation are rejected before anything on the device changes.

### 6.1.3 Authentication security

- PBKDF2-HMAC-SHA256 (600,000 iterations) with a random salt per secret and
  constant-time comparison for the password and PIN.
- Brute-force lockout: no delay for the first failures, then escalating
  cooldowns capped at 15 minutes, hardened against device clock rollback.
- Biometrics never bypass a PIN lockout.
- Session auto-lock: 30 seconds in the background, 3 minutes idle. File
  pickers and the camera pause the background timer, bounded by a 10-minute
  safety limit.

### 6.1.4 Runtime security

- Offline native checks (`RuntimeSecurityChecker.kt`) report root indicators,
  hooking frameworks, an attached debugger, a debuggable build and
  package / signing-certificate mismatch. Findings are a dismissible warning in
  release builds only; nothing is ever blocked, locked or wiped.
- Memory hygiene: decrypted buffers are zeroed and decoded images dropped when
  the vault locks or signs out. (Dart cannot guarantee no other copy exists;
  this shrinks the window.)

### 6.1.5 Data leakage protection

- **Screenshots, screen recording, recent apps:** `FLAG_SECURE` is set in
  `MainActivity.onCreate` before the first frame and re-asserted in `onStart`,
  `onResume` and `onPause`; the native `disable` call no longer clears it. On
  Android 13+ the system recents screenshot is also disabled. Flutter dialogs,
  bottom sheets and the document viewer render in the same protected window.
- **Clipboard:** the app does not copy vault data anywhere today. If a copy
  feature is ever added it must use `SecureClipboard`, which flags the clip
  `EXTRA_IS_SENSITIVE` on Android 13+, clears it after 30 seconds, and clears
  it on lock, sign-out and app start. Only a clip the app itself wrote is
  cleared.
- **Keyboard / input:** password, PIN and backup-passphrase fields (and the
  document, bill, section and search fields) disable autocorrect, suggestions
  and IME personalized learning. Secret fields also drop Copy / Cut from the
  context menu even while the "show" toggle is on; Paste still works.
- **Temporary files:** `TempFileCleaner` zero-overwrites small and moderate
  files (up to 16 MB) and then deletes them. The app cache is swept on startup,
  on lock and on sign-out; picker copies are removed right after import. It
  only touches the cache directory and skips any protected vault directory;
  the encrypted database, encrypted document store and backups you saved are
  never touched.
- **Logging:** the app contains no `print` / `debugPrint` calls and logs no
  filenames, paths, passphrases or clipboard values.

Known limits: overwrite-before-delete is best effort on flash storage; a
rooted device or a hooking framework can still read process memory; and the
system clipboard overlay hiding only applies on Android 13+.

## Tech stack

Flutter / Dart (SDK `^3.13.4`), Riverpod, GoRouter, Drift + SQLite3MultipleCiphers,
`cryptography` / `cryptography_flutter`, `flutter_secure_storage`, `local_auth`,
`file_picker`, `image_picker`, `pdfx`, `archive`, `path_provider`, `intl`, `uuid`.
Android: Kotlin `MainActivity` (FLAG_SECURE, clipboard channel, runtime-security
channel) and `RuntimeSecurityChecker`.

## Project structure

```
lib/
  app/                 app shell, router, theme
  core/
    database/          Drift tables and encrypted database
    security/          file crypto, key manager, password hasher, auto-lock,
                       runtime security, secure screen / clipboard / input
    storage/           preferences, TempFileCleaner / TempCleaner
  features/
    auth/              setup, login, lock screen, credential store
    backup/            .fvault codec, service, dialogs and flows
    bills/             bill logic, service, screens
    documents/         import, viewer, encrypted document service
    home/ sections/ settings/
  shared/              shared widgets, icons, models
android/               manifest hardening, MainActivity.kt,
                       RuntimeSecurityChecker.kt, adaptive launcher icon
test/                  unit tests (crypto, auth, backup, runtime, leakage, ...)
```

## Local setup

Requires the Flutter SDK and Android SDK (Java 17). Set `flutter.sdk` and
`sdk.dir` in `android/local.properties`.

```
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # generates app_database.g.dart
flutter analyze
flutter test
```

`minSdk` is 24.

## Release build

```
flutter build apk --release
```

Output: `build/app/outputs/flutter-apk/app-release.apk`.

**Signing.** Without a release key the build falls back to the debug key and
prints a warning; that APK must not be distributed. Provide a key through
`android/key.properties` (`storeFile`, `storePassword`, `keyAlias`,
`keyPassword`) or the `FV_RELEASE_STORE_FILE`, `FV_RELEASE_STORE_PASSWORD`,
`FV_RELEASE_KEY_ALIAS` and `FV_RELEASE_KEY_PASSWORD` environment variables.
Pass `-PrequireReleaseSigning=true` (or `FV_REQUIRE_RELEASE_SIGNING=true`) to
fail the build when no key is configured.

**Certificate pinning (planned for Phase 6.1.6).** The build can embed the
expected SHA-256 fingerprint of your release certificate (`-PexpectedCertSha256`,
`FV_EXPECTED_CERT_SHA256` or `expectedCertSha256` in `key.properties`; several
comma-separated values allowed for key rotation). When set, the app warns if the
installed APK is signed with a different certificate; when unset it reports
"unpinned signature" and keeps working. This is APK signing-certificate
verification, not TLS pinning (the app makes no network requests). Configuring
the real release key and fingerprint is the remaining Phase 6.1.6 work.

The GitHub Actions workflow (`.github/workflows/android-apk.yml`) runs analyze,
tests and a release build, then checks the merged manifest (`allowBackup`,
cleartext traffic, debuggable).
