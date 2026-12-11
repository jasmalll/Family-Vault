package com.example.family_vault

import android.os.Bundle
import android.os.Handler
import android.os.Looper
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

    override fun onCreate(savedInstanceState: Bundle?) {
        // Secure by default: blocks screenshots, recording and recent-apps preview.
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
        super.onCreate(savedInstanceState)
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
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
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
}
