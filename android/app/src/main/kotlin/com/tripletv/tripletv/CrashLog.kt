package com.tripletv.tripletv

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build

/**
 * What the app needs for an error report: how the last run ended and the
 * app's own log lines. An app can read only its own log (same uid), and the
 * log survives the crashed process, so on the next start the crash is there.
 */
object CrashLog {
    private const val PREFS = "crash_log"
    private const val SEEN = "seen"

    /** The device, for the report. */
    fun device(ctx: Context): Map<String, Any?> {
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        return mapOf(
            "maker" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "android" to Build.VERSION.RELEASE,
            "sdk" to Build.VERSION.SDK_INT,
            "abis" to Build.SUPPORTED_ABIS.joinToString(","),
            "ramMb" to (mem.totalMem / (1024 * 1024)),
            "lowRam" to am.isLowRamDevice,
            "fireOs" to prop("ro.build.version.name").takeIf { Build.MANUFACTURER.equals("Amazon", true) },
        )
    }

    /**
     * The crash (or kill) since the last one shown, or null:
     * {time (ms), reason, trace, log}. Seen ones are left out (see [markSeen]).
     */
    fun lastCrash(ctx: Context): Map<String, Any?>? {
        val seen = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getLong(SEEN, 0)
        var time = 0L
        var reason: String? = null
        var trace = ""
        if (Build.VERSION.SDK_INT >= 30) {
            val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val exit = am.getHistoricalProcessExitReasons(ctx.packageName, 0, 5)
                .firstOrNull {
                    it.timestamp > seen && it.reason in REASONS &&
                        // Android kills apps in the background to free memory: that is
                        // normal. Only a kill while on screen is a problem.
                        (it.reason in CRASHES || it.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE)
                }
            if (exit != null) {
                time = exit.timestamp
                reason = REASONS[exit.reason] + (exit.description?.let { " · $it" } ?: "") +
                    (if (exit.reason == ApplicationExitInfo.REASON_SIGNALED) " · señal ${exit.status}" else "")
                trace = try {
                    exit.traceInputStream?.use { it.readBytes().take(48_000).toByteArray().decodeToString() } ?: ""
                } catch (e: Exception) {
                    ""
                }
            }
        }
        // Java and native crashes are written to the crash log by the system.
        val crash = logcat(listOf("-b", "crash"), seen)
        if (crash.isNotEmpty()) {
            if (reason == null) {
                reason = if (crash.any { it.contains("FATAL EXCEPTION") }) "Error de Java" else "Cierre nativo"
            }
            if (time == 0L) time = (crash.last().substringBefore(' ').toDoubleOrNull() ?: 0.0).times(1000).toLong()
            if (trace.isEmpty()) trace = crash.takeLast(250).joinToString("\n")
        }
        if (reason == null) return null
        return mapOf(
            "time" to time,
            "reason" to reason,
            "trace" to trace,
            "log" to logcat(listOf("-b", "main"), seen).takeLast(300).joinToString("\n"),
        )
    }

    /** The app's recent log lines, for a report made by hand. */
    fun recentLog(): String = logcat(listOf("-b", "main", "-b", "crash"), 0).takeLast(400).joinToString("\n")

    /** A crash up to [time] (ms) was shown: it is not offered again. */
    fun markSeen(ctx: Context, time: Long) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putLong(SEEN, time).apply()
    }

    private val CRASHES = setOf(
        ApplicationExitInfo.REASON_CRASH,
        ApplicationExitInfo.REASON_CRASH_NATIVE,
        ApplicationExitInfo.REASON_ANR,
    )

    private val REASONS = mapOf(
        ApplicationExitInfo.REASON_CRASH to "Error de Java",
        ApplicationExitInfo.REASON_CRASH_NATIVE to "Cierre nativo",
        ApplicationExitInfo.REASON_ANR to "La app dejó de responder",
        ApplicationExitInfo.REASON_LOW_MEMORY to "Cerrada por falta de memoria",
        ApplicationExitInfo.REASON_SIGNALED to "Cerrada por el sistema",
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE to "Cerrada por usar demasiados recursos",
    )

    /** Log lines newer than [since] (ms), each starting with its time in seconds. */
    private fun logcat(buffers: List<String>, since: Long): List<String> = try {
        val p = ProcessBuilder(listOf("logcat", "-d", "-v", "epoch") + buffers).redirectErrorStream(true).start()
        val lines = p.inputStream.bufferedReader().readLines()
        p.waitFor()
        lines.map { it.trimStart() }.filter {
            val t = it.substringBefore(' ').toDoubleOrNull() ?: return@filter false
            (t * 1000).toLong() > since
        }
    } catch (e: Exception) {
        emptyList()
    }

    private fun prop(name: String): String? = try {
        @Suppress("PrivateApi")
        Class.forName("android.os.SystemProperties").getMethod("get", String::class.java)
            .invoke(null, name) as? String
    } catch (e: Exception) {
        null
    }?.takeIf { it.isNotEmpty() }
}
