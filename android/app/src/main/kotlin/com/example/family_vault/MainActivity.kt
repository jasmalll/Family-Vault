package com.example.family_vault

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

// FlutterFragmentActivity is required by local_auth.
class MainActivity : FlutterFragmentActivity() {
    // Phase 6.1.4: runtime checks read /proc and PackageManager; keep them off the UI thread.
    private val securityExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    // Phase 6.1.5: true while a clip written by this app may still be on the clipboard.
    private var ownsClip = false

    private fun enforceSecureWindow() {
        // Secure by default: blocks screenshots, recording and recent-apps preview.
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
        // Android 13+: also ask the system not to capture a recents screenshot.
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(false)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Must happen BEFORE super.onCreate so the very first frame is already secure.
        enforceSecureWindow()
        super.onCreate(savedInstanceState)
    }

    // Phase 6.1.5: re-assert the flag on every transition back to the foreground so no
    // dialog, picker or library can leave the window unprotected.
    override fun onStart() {
        enforceSecureWindow()
        super.onStart()
    }

    override fun onResume() {
        super.onResume()
        enforceSecureWindow()
    }

    override fun onPause() {
        // The window is secure before it leaves the foreground, so the task-switcher
        // thumbnail is blank.
        enforceSecureWindow()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vault/secure_screen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enable" -> {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
                    }
                    "disable" -> {
                        // Phase 6.1.5: FLAG_SECURE is never cleared. The Dart API is kept for
                        // compatibility, but the vault window stays protected at all times.
                        enforceSecureWindow()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Phase 6.1.5: sensitive clipboard writes (EXTRA_IS_SENSITIVE on API 33+) and clearing.
        // Only a clip this app wrote is ever cleared. Nothing is logged.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vault/clipboard")
            .setMethodCallHandler { call, result ->
                val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                if (clipboard == null) {
                    result.error("clipboard_unavailable", "Clipboard unavailable.", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "setSensitive" -> {
                        val text = call.argument<String>("text")
                        if (text == null) {
                            result.error("bad_args", "Missing text.", null)
                        } else {
                            try {
                                val clip = ClipData.newPlainText(CLIP_LABEL, text)
                                if (Build.VERSION.SDK_INT >= 33) {
                                    clip.description.extras = PersistableBundle().apply {
                                        putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                                    }
                                }
                                clipboard.setPrimaryClip(clip)
                                ownsClip = true
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("clipboard_failed", "Clipboard unavailable.", null)
                            }
                        }
                    }
                    "clear" -> {
                        try {
                            // After a process restart ownsClip is lost; the label identifies our clip
                            // (readable only while we are in the foreground, which is when we ask).
                            val labelIsOurs = try {
                                clipboard.primaryClipDescription?.label?.toString() == CLIP_LABEL
                            } catch (e: Exception) {
                                false
                            }
                            if (ownsClip || labelIsOurs) {
                                if (Build.VERSION.SDK_INT >= 28) {
                                    clipboard.clearPrimaryClip()
                                } else {
                                    clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                                }
                            }
                            ownsClip = false
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("clipboard_failed", "Clipboard unavailable.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Phase 6.1.4: read-only runtime security report (root / hooking / debugger / signature).
        // Never exits, wipes or blocks anything; the Dart side decides how to react.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vault/runtime_security")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "check" -> {
                        val appContext = applicationContext
                        try {
                            securityExecutor.execute {
                                val report = try {
                                    RuntimeSecurityChecker(appContext).check()
                                } catch (e: Exception) {
                                    null
                                }
                                mainHandler.post {
                                    if (report != null) {
                                        result.success(report)
                                    } else {
                                        result.error("check_failed", "Runtime check failed.", null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.error("check_failed", "Runtime check failed.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        securityExecutor.shutdown()
        super.onDestroy()
    }

    private companion object {
        const val CLIP_LABEL = "fv_sensitive"
    }
}
