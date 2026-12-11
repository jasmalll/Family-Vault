package com.example.family_vault

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.Debug
import java.io.BufferedReader
import java.io.File
import java.io.FileReader
import java.io.InputStreamReader
import java.security.MessageDigest

/**
 * Phase 6.1.4 - offline runtime security checks.
 *
 * Pure observation: this class only READS state and reports it to Dart through the
 * "vault/runtime_security" MethodChannel. It never exits the process, never deletes
 * anything and never opens a socket (the app has no INTERNET permission).
 *
 * Every probe is wrapped in [safe], so a SecurityException, IOException or any other
 * failure on an odd device simply means "indicator not observed" - never a crash.
 *
 * Only indicator CODES are returned (e.g. "su_binary", "maps:frida"); file paths,
 * package lists and memory contents are never sent to Dart, logged or stored.
 * The Dart side (RuntimeSecurityService) owns the policy and the signature comparison.
 */
class RuntimeSecurityChecker(private val context: Context) {

    fun check(): Map<String, Any?> {
        val root = safe(emptyList<String>()) { rootIndicators() }
        val hooking = safe(emptyList<String>()) { hookingIndicators() }
        val signers = safe(emptyList<String>()) { signerSha256() }

        return mapOf(
            "schemaVersion" to 1,
            "sdkInt" to Build.VERSION.SDK_INT,
            "rootIndicators" to root,
            "hookingIndicators" to hooking,
            "debuggerConnected" to safe(false) { Debug.isDebuggerConnected() },
            "waitingForDebugger" to safe(false) { Debug.waitingForDebugger() },
            "tracerPid" to safe(0) { tracerPid() },
            "debuggableFlag" to safe(false) {
                (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
            },
            "debuggableRom" to safe(false) { readSystemProperty("ro.debuggable") == "1" },
            "packageName" to context.packageName,
            "expectedPackageName" to BuildConfig.APPLICATION_ID,
            "signerSha256" to signers,
            // Raw, comma separated build-time value; Dart normalises and compares it.
            "expectedSha256" to BuildConfig.EXPECTED_CERT_SHA256
                .split(",")
                .map { it.trim() }
                .filter { it.isNotEmpty() },
        )
    }

    // ------------------------------------------------------------------ root

    private fun rootIndicators(): List<String> {
        val found = linkedSetOf<String>()
        if (safe(false) { suBinaryPresent() }) found += "su_binary"
        if (safe(false) { magiskArtifactsPresent() }) found += "magisk_artifacts"
        if (safe(false) { superSuArtifactsPresent() }) found += "supersu_artifacts"
        if (safe(false) { rootPackagePresent() }) found += "root_package"
        if (safe(false) { Build.TAGS?.contains("test-keys") == true }) found += "test_keys"
        if (safe(false) { systemMountedWritable() }) found += "system_writable"
        if (safe(false) { readSystemProperty("ro.secure") == "0" }) found += "ro_secure_0"
        return found.toList()
    }

    private fun suBinaryPresent(): Boolean {
        if (SU_PATHS.any { safe(false) { File(it).exists() } }) return true
        val path = System.getenv("PATH") ?: return false
        return path.split(":").filter { it.isNotEmpty() }
            .any { safe(false) { File(it, "su").exists() } }
    }

    private fun magiskArtifactsPresent(): Boolean =
        MAGISK_PATHS.any { safe(false) { File(it).exists() } }

    private fun superSuArtifactsPresent(): Boolean =
        SUPERSU_PATHS.any { safe(false) { File(it).exists() } }

    /**
     * Targeted getPackageInfo() lookups. This does NOT need QUERY_ALL_PACKAGES, but on
     * Android 11+ it only works for packages declared in the manifest <queries> block
     * (see AndroidManifest.xml). A package that is not visible reads as "not installed".
     */
    private fun rootPackagePresent(): Boolean = ROOT_PACKAGES.any { isInstalled(it) }

    private fun isInstalled(pkg: String): Boolean = try {
        packageInfo(pkg, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    } catch (e: SecurityException) {
        false
    } catch (e: Exception) {
        false
    }

    /** True when /system (or another core read-only partition) is mounted read-write. */
    private fun systemMountedWritable(): Boolean {
        val file = File("/proc/mounts")
        if (!file.canRead()) return false
        BufferedReader(FileReader(file)).use { reader ->
            var lines = 0
            while (lines < MAX_PROC_LINES) {
                val line = reader.readLine() ?: break
                lines++
                val parts = line.split(" ")
                if (parts.size < 4) continue
                val mountPoint = parts[1]
                if (mountPoint != "/system" && mountPoint != "/vendor") continue
                if (parts[3].split(",").contains("rw")) return true
            }
        }
        return false
    }

    /** Reads one system property through /system/bin/getprop (no hidden-API reflection). */
    private fun readSystemProperty(name: String): String? {
        var process: Process? = null
        return try {
            process = ProcessBuilder("/system/bin/getprop", name)
                .redirectErrorStream(true)
                .start()
            BufferedReader(InputStreamReader(process.inputStream)).use { it.readLine() }?.trim()
        } catch (e: Exception) {
            null
        } finally {
            try {
                process?.destroy()
            } catch (e: Exception) {
            }
        }
    }

    // ------------------------------------------------------ debugger / hooking

    private fun tracerPid(): Int {
        val file = File("/proc/self/status")
        if (!file.canRead()) return 0
        BufferedReader(FileReader(file)).use { reader ->
            var lines = 0
            while (lines < MAX_PROC_LINES) {
                val line = reader.readLine() ?: break
                lines++
                if (line.startsWith("TracerPid:")) {
                    return line.substringAfter(":").trim().toIntOrNull() ?: 0
                }
            }
        }
        return 0
    }

    /**
     * Offline-only: /proc/self/maps, thread names, class artefacts and stack frames.
     * Deliberately NO localhost/TCP probing (e.g. Frida's port 27042): without the
     * INTERNET permission opening a socket throws SecurityException.
     */
    private fun hookingIndicators(): List<String> {
        val found = linkedSetOf<String>()
        found += safe(emptyList<String>()) { mapsIndicators() }
        found += safe(emptyList<String>()) { threadIndicators() }
        if (safe(false) { hookClassLoaded() }) found += "class:xposed"
        if (safe(false) { hookFramesOnStack() }) found += "stack:hook_frame"
        if (safe(false) { hookPackagePresent() }) found += "package:hook_manager"
        return found.toList()
    }

    private fun mapsIndicators(): List<String> {
        val file = File("/proc/self/maps")
        if (!file.canRead()) return emptyList()
        val hits = linkedSetOf<String>()
        BufferedReader(FileReader(file)).use { reader ->
            var lines = 0
            while (lines < MAX_MAPS_LINES) {
                val line = (reader.readLine() ?: break).lowercase()
                lines++
                for (token in MAPS_TOKENS) {
                    if (line.contains(token)) hits += "maps:$token"
                }
            }
        }
        return hits.toList()
    }

    private fun threadIndicators(): List<String> {
        val tasks = File("/proc/self/task").listFiles() ?: return emptyList()
        val hits = linkedSetOf<String>()
        for (task in tasks.take(MAX_THREADS)) {
            val name = safe("") { File(task, "comm").readText().trim().lowercase() }
            for (token in THREAD_TOKENS) {
                if (name.contains(token)) hits += "thread:$token"
            }
        }
        return hits.toList()
    }

    private fun hookClassLoaded(): Boolean = HOOK_CLASSES.any { name ->
        try {
            Class.forName(name, false, context.classLoader)
            true
        } catch (e: ClassNotFoundException) {
            false
        } catch (e: LinkageError) {
            false
        }
    }

    private fun hookFramesOnStack(): Boolean =
        Throwable().stackTrace.any { frame ->
            HOOK_FRAME_PREFIXES.any { frame.className.startsWith(it) }
        }

    private fun hookPackagePresent(): Boolean = HOOK_PACKAGES.any { isInstalled(it) }

    // --------------------------------------------------------------- signature

    /** Upper-case hex SHA-256 of every current APK signing certificate. */
    @Suppress("DEPRECATION")
    private fun signerSha256(): List<String> {
        val pkg = context.packageName
        val signatures: Array<android.content.pm.Signature> =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val info = packageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES)
                // apkContentsSigners = the certificates the installed APK is signed with now
                // (not the rotation history), for single and multiple signers alike.
                info.signingInfo?.apkContentsSigners ?: emptyArray()
            } else {
                // API 24-27: GET_SIGNING_CERTIFICATES does not exist yet.
                packageInfo(pkg, PackageManager.GET_SIGNATURES).signatures ?: emptyArray()
            }
        return signatures.map { sha256Hex(it.toByteArray()) }.distinct()
    }

    @Suppress("DEPRECATION")
    private fun packageInfo(pkg: String, flags: Int): android.content.pm.PackageInfo =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.getPackageInfo(
                pkg,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            context.packageManager.getPackageInfo(pkg, flags)
        }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { "%02X".format(it) }

    // ----------------------------------------------------------------- helpers

    private inline fun <T> safe(default: T, block: () -> T): T = try {
        block()
    } catch (e: Exception) { // SecurityException, IOException, ... never crash the app
        default
    }

    private companion object {
        const val MAX_PROC_LINES = 512
        const val MAX_MAPS_LINES = 20_000
        const val MAX_THREADS = 512

        val SU_PATHS = listOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su", "/system/su",
            "/system/bin/.ext/.su", "/system/usr/we-need-root/su-backup",
            "/system/xbin/mu", "/data/local/su", "/data/local/bin/su",
            "/data/local/xbin/su", "/su/bin/su", "/system/sd/xbin/su",
            "/vendor/bin/su", "/odm/bin/su", "/product/bin/su",
        )
        val MAGISK_PATHS = listOf(
            "/sbin/.magisk", "/data/adb/magisk", "/data/adb/magisk.db",
            "/data/adb/modules", "/cache/magisk.log", "/data/local/tmp/magisk",
        )
        val SUPERSU_PATHS = listOf(
            "/system/app/Superuser.apk", "/system/app/SuperSU/SuperSU.apk",
            "/system/etc/init.d/99SuperSUDaemon", "/system/xbin/daemonsu",
            "/data/data/eu.chainfire.supersu",
        )
        val ROOT_PACKAGES = listOf(
            "com.topjohnwu.magisk", "eu.chainfire.supersu",
            "com.koushikdutta.superuser", "com.noshufou.android.su",
            "com.noshufou.android.su.elite", "com.thirdparty.superuser",
            "com.yellowes.su", "me.weishu.kernelsu", "com.kingroot.kinguser",
            "com.kingouser.com", "com.devadvance.rootcloak",
            "com.devadvance.rootcloakplus", "com.amphoras.hidemyroot",
            "com.zachspong.temprootremovejb",
        )
        val HOOK_PACKAGES = listOf(
            "de.robv.android.xposed.installer", "org.lsposed.manager",
            "io.github.lsposed.manager", "org.meowcat.edxposed.manager",
            "com.saurik.substrate",
        )
        // Lower-case substrings looked for in /proc/self/maps.
        val MAPS_TOKENS = listOf(
            "frida", "gadget", "xposed", "substrate", "lsposed", "lspd",
            "edxp", "riru",
        )
        val THREAD_TOKENS = listOf("gum-js-loop", "frida")
        val HOOK_CLASSES = listOf(
            "de.robv.android.xposed.XposedBridge",
            "de.robv.android.xposed.XC_MethodHook",
            "com.saurik.substrate.MS",
        )
        val HOOK_FRAME_PREFIXES = listOf(
            "de.robv.android.xposed.", "com.saurik.substrate.", "org.lsposed.",
        )
    }
}
