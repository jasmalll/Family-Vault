import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';

/// Phase 6.1.4 - runtime security model.
///
/// The native side (RuntimeSecurityChecker.kt) only OBSERVES and reports indicator
/// codes. Everything here is policy: it turns those observations into a
/// [RuntimeSecurityReport]. Nothing in this file ever exits the app, locks the vault
/// or touches keys, databases or documents - a detection is a warning, never a wipe.
/// No file path, package list, fingerprint or memory content is logged.

/// Result of comparing the installed APK's signing certificate(s) with the
/// optional expected release fingerprint compiled into BuildConfig.
enum SignatureStatus {
  /// Runtime certificate equals a configured expected fingerprint.
  match,

  /// An expected fingerprint IS configured and the runtime certificate differs.
  mismatch,

  /// No expected fingerprint is configured yet ("unpinned_signature"). Never a
  /// failure: CI builds signed with the debug key must keep working.
  unpinned,

  /// A fingerprint is configured but the runtime certificate could not be read
  /// (or the configured value is unusable), so nothing can be concluded.
  unverifiable,
}

enum RuntimeRisk { none, info, warning, critical }

/// Stable, non-sensitive codes recorded in [RuntimeSecurityReport.warnings].
class RuntimeWarning {
  const RuntimeWarning._();
  static const rooted = 'rooted_device';
  static const frida = 'frida_detected';
  static const hooking = 'hooking_framework_detected';
  static const debugger = 'debugger_attached';
  static const debuggable = 'debuggable_build';
  static const packageMismatch = 'package_name_mismatch';
  static const signatureMismatch = 'signature_mismatch';
  static const unpinnedSignature = 'unpinned_signature';
  static const signatureUnverifiable = 'signature_unverifiable';
  static const nativeUnavailable = 'native_check_unavailable';
}

/// SHA-256 certificate fingerprint helpers (pure, unit tested).
class SigningFingerprint {
  const SigningFingerprint._();

  static final _hex64 = RegExp(r'^[0-9A-F]{64}$');
  static final _separators = RegExp(r'[\s:\-]');

  /// Upper-case 64-char hex, or null when [raw] is not a SHA-256 fingerprint.
  /// Accepts "AA:BB:..." / lower case / surrounding whitespace.
  static String? normalize(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(_separators, '').toUpperCase();
    return _hex64.hasMatch(cleaned) ? cleaned : null;
  }

  /// Normalised, de-duplicated; unusable entries are dropped.
  static List<String> normalizeAll(Iterable<String> raw) {
    final out = <String>[];
    for (final r in raw) {
      final n = normalize(r);
      if (n != null && !out.contains(n)) out.add(n);
    }
    return out;
  }

  /// [runtime] = certificates the installed APK is signed with now.
  /// [expected] = fingerprints configured at build time (empty = not pinned).
  ///
  /// Several expected values are allowed (key rotation). A match on ANY runtime
  /// signer is enough: a re-signed copy carries only the re-signer's key.
  static SignatureStatus evaluate({
    required Iterable<String> runtime,
    required Iterable<String> expected,
  }) {
    final configured = expected.where((e) => e.trim().isNotEmpty).toList();
    if (configured.isEmpty) return SignatureStatus.unpinned;
    final exp = normalizeAll(configured);
    final run = normalizeAll(runtime);
    if (exp.isEmpty || run.isEmpty) return SignatureStatus.unverifiable;
    return run.any(exp.contains)
        ? SignatureStatus.match
        : SignatureStatus.mismatch;
  }
}

/// Structured outcome of one runtime check.
class RuntimeSecurityReport {
  const RuntimeSecurityReport({
    this.rooted = false,
    this.rootIndicators = const [],
    this.fridaDetected = false,
    this.hookingDetected = false,
    this.hookingIndicators = const [],
    this.debuggerAttached = false,
    this.debuggableBuild = false,
    this.packageNameMismatch = false,
    this.signatureStatus = SignatureStatus.unpinned,
    this.runtimeSignerSha256 = const [],
    this.nativeChecked = true,
    this.releaseMode = true,
  });

  /// Native checks could not run (non-Android platform, channel error, bad reply).
  /// Fail-safe: reported as an informational note, never as a threat.
  const RuntimeSecurityReport.unavailable({this.releaseMode = true})
      : rooted = false,
        rootIndicators = const [],
        fridaDetected = false,
        hookingDetected = false,
        hookingIndicators = const [],
        debuggerAttached = false,
        debuggableBuild = false,
        packageNameMismatch = false,
        signatureStatus = SignatureStatus.unpinned,
        runtimeSignerSha256 = const [],
        nativeChecked = false;

  final bool rooted;
  final List<String> rootIndicators;

  /// Frida specifically (frida / gadget / gum-js-loop artefacts).
  final bool fridaDetected;

  /// Any hooking framework: Frida, Xposed, LSPosed, Substrate, ...
  final bool hookingDetected;
  final List<String> hookingIndicators;

  /// Debugger connected, waiting for a debugger, or a non-zero TracerPid.
  final bool debuggerAttached;

  /// ApplicationInfo.FLAG_DEBUGGABLE is set on this install.
  final bool debuggableBuild;
  final bool packageNameMismatch;
  final SignatureStatus signatureStatus;
  final List<String> runtimeSignerSha256;
  final bool nativeChecked;

  /// Whether this was evaluated for a release build. Debug/profile builds never
  /// raise user alerts, and debugger/debuggable are expected there.
  final bool releaseMode;

  /// Package-name or signing-certificate mismatch.
  bool get tampered =>
      packageNameMismatch || signatureStatus == SignatureStatus.mismatch;

  /// Every observation, as stable codes. Recorded in all build modes.
  List<String> get warnings => [
        if (!nativeChecked) RuntimeWarning.nativeUnavailable,
        if (rooted) RuntimeWarning.rooted,
        if (fridaDetected) RuntimeWarning.frida,
        if (hookingDetected && !fridaDetected) RuntimeWarning.hooking,
        if (debuggerAttached) RuntimeWarning.debugger,
        if (debuggableBuild) RuntimeWarning.debuggable,
        if (packageNameMismatch) RuntimeWarning.packageMismatch,
        if (signatureStatus == SignatureStatus.mismatch)
          RuntimeWarning.signatureMismatch,
        if (signatureStatus == SignatureStatus.unpinned && nativeChecked)
          RuntimeWarning.unpinnedSignature,
        if (signatureStatus == SignatureStatus.unverifiable)
          RuntimeWarning.signatureUnverifiable,
      ];

  /// Overall severity. In non-release builds the debugger / debuggable flags are
  /// expected (flutter run, adb, tests) and do not count.
  RuntimeRisk get risk {
    if (tampered || hookingDetected) return RuntimeRisk.critical;
    if (releaseMode && (debuggerAttached || debuggableBuild)) {
      return RuntimeRisk.critical;
    }
    if (rooted || signatureStatus == SignatureStatus.unverifiable) {
      return RuntimeRisk.warning;
    }
    if (!nativeChecked || signatureStatus == SignatureStatus.unpinned) {
      return RuntimeRisk.info;
    }
    return RuntimeRisk.none;
  }

  /// Show the non-blocking notice? Release builds only, warning level or above.
  bool get shouldAlert =>
      releaseMode && risk.index >= RuntimeRisk.warning.index;

  /// Identity of the alert, so the same notice is shown once per session.
  String get alertKey => warnings
      .where((w) =>
          w != RuntimeWarning.unpinnedSignature &&
          w != RuntimeWarning.nativeUnavailable)
      .join(',');

  /// One short, non-sensitive sentence for the most serious finding, or null.
  String? get alertMessage {
    if (!shouldAlert) return null;
    const tail = ' Your vault data was not changed.';
    if (tampered) {
      return 'Security notice: this copy of the app does not match the '
          'expected release. Use only a copy you installed from a source you '
          'trust.$tail';
    }
    if (hookingDetected) {
      return 'Security notice: a code-injection or hooking tool was detected '
          'on this device.$tail';
    }
    if (debuggerAttached) {
      return 'Security notice: a debugger is attached to this app.$tail';
    }
    if (debuggableBuild) {
      return 'Security notice: this build of the app allows debugging.$tail';
    }
    if (rooted) {
      return 'Security notice: this device appears to be rooted or modified, '
          'which weakens protection for your vault.$tail';
    }
    return 'Security notice: the app signature could not be verified.$tail';
  }

  static final _safeCode = RegExp(r'^[a-z0-9_:\-]{1,40}$');
  static const _maxIndicators = 32;

  static bool _bool(Object? v) => v == true;
  static int _int(Object? v) => v is int ? v : 0;

  static List<String> _strings(Object? v) {
    if (v is! List) return const [];
    final out = <String>[];
    for (final e in v) {
      if (e is String && out.length < _maxIndicators) out.add(e);
    }
    return out;
  }

  /// Only short indicator codes are accepted, so a malformed or hostile reply
  /// can never push free text (paths, names) into the report.
  static List<String> _codes(Object? v) =>
      _strings(v).where(_safeCode.hasMatch).toList(growable: false);

  /// Parses the native reply. Anything that is not a map yields
  /// [RuntimeSecurityReport.unavailable]; wrong field types fall back to the
  /// safe default instead of throwing.
  factory RuntimeSecurityReport.fromNative(
    Object? raw, {
    bool releaseMode = kReleaseMode,
  }) {
    if (raw is! Map) {
      return RuntimeSecurityReport.unavailable(releaseMode: releaseMode);
    }
    final root = _codes(raw['rootIndicators']);
    final hooks = _codes(raw['hookingIndicators']);
    final frida = hooks.any((h) =>
        h.contains('frida') || h.contains('gadget') || h.contains('gum-js'));

    final pkg = raw['packageName'];
    final expectedPkg = raw['expectedPackageName'];
    final packageMismatch = pkg is String &&
        expectedPkg is String &&
        expectedPkg.isNotEmpty &&
        pkg != expectedPkg;

    final signers = SigningFingerprint.normalizeAll(_strings(raw['signerSha256']));
    final status = SigningFingerprint.evaluate(
      runtime: signers,
      expected: _strings(raw['expectedSha256']),
    );

    return RuntimeSecurityReport(
      rooted: root.isNotEmpty,
      rootIndicators: root,
      fridaDetected: frida,
      hookingDetected: hooks.isNotEmpty,
      hookingIndicators: hooks,
      debuggerAttached: _bool(raw['debuggerConnected']) ||
          _bool(raw['waitingForDebugger']) ||
          _int(raw['tracerPid']) > 0,
      debuggableBuild: _bool(raw['debuggableFlag']),
      packageNameMismatch: packageMismatch,
      signatureStatus: status,
      runtimeSignerSha256: signers,
      releaseMode: releaseMode,
    );
  }

  /// Codes only; never fingerprints, paths or indicator details.
  @override
  String toString() => 'RuntimeSecurityReport(risk: ${risk.name}, '
      'warnings: ${warnings.join(',')})';
}

/// Talks to RuntimeSecurityChecker.kt over the dedicated MethodChannel.
/// Every failure path returns a report; nothing here can throw into the UI.
class RuntimeSecurityService {
  RuntimeSecurityService({
    MethodChannel? channel,
    bool releaseMode = kReleaseMode,
    Duration timeout = const Duration(seconds: 5),
  })  : _channel = channel ?? const MethodChannel(channelName),
        _releaseMode = releaseMode,
        _timeout = timeout;

  static const channelName = 'vault/runtime_security';

  final MethodChannel _channel;
  final bool _releaseMode;
  final Duration _timeout;

  Future<RuntimeSecurityReport> check() async {
    try {
      final raw =
          await _channel.invokeMethod<Object?>('check').timeout(_timeout);
      return RuntimeSecurityReport.fromNative(raw, releaseMode: _releaseMode);
    } on MissingPluginException {
      // iOS / desktop / tests: no native checker.
      return RuntimeSecurityReport.unavailable(releaseMode: _releaseMode);
    } on PlatformException {
      return RuntimeSecurityReport.unavailable(releaseMode: _releaseMode);
    } catch (_) {
      // Timeout or anything unexpected: fail safe, never block the user.
      return RuntimeSecurityReport.unavailable(releaseMode: _releaseMode);
    }
  }
}
