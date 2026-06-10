package com.noop.ui

import android.content.Context
import android.content.Intent
import android.os.Build
import android.widget.Toast
import androidx.core.content.FileProvider
import com.noop.BuildConfig
import com.noop.ble.PuffinExperiment
import java.io.File

/**
 * Shares the strap connection log as a plain-text file so users can attach it to a bug report.
 *
 * Android's `Log.d` output isn't reachable without adb, which is why people on issues #17/#18
 * couldn't share what was happening on their strap. [com.noop.ble.WhoopBleClient] now keeps an
 * in-memory ring buffer (`exportLogText()`); this writes it to a cache file and fires a share sheet.
 */
object LogExport {

    /**
     * A short `yyMMdd-HHmm` wall-clock stamp for export filenames (#510 — maddognik's protocol RE), so
     * a reporter who shares several strap logs / raw captures in a row gets sortable, non-colliding
     * files (e.g. `noop-strap-log-260617-1042.txt`). Locale-independent (US/POSIX) so the stamp is
     * stable on every device. Matches the Swift `FileExport.timestamp()`.
     */
    fun timestamp(): String =
        java.text.SimpleDateFormat("yyMMdd-HHmm", java.util.Locale.US)
            .format(System.currentTimeMillis())

    /**
     * A full `YYYYMMDD-HHMMSS` wall-clock stamp for the SCHEDULED daily auto-export (#510, maddognik), so
     * a day-after-day run drops sortable, second-precise, non-colliding files:
     * `noop-straplog-20260617-070000.txt` (and the raw `.bin` alongside). Distinct from [timestamp]
     * (minute-precision, for interactive shares) because the scheduler can fire twice in the same minute
     * across a reschedule and we never want one auto-export to clobber another. Locale-independent so the
     * stamp is identical on every device. Injectable epoch purely for the unit test.
     */
    fun exportStamp(nowMs: Long = System.currentTimeMillis()): String =
        java.text.SimpleDateFormat("yyyyMMdd-HHmmss", java.util.Locale.US).format(nowMs)

    /** The scheduled-export filenames, kept together so the formatter + extensions live in one place. */
    fun strapLogFilename(nowMs: Long = System.currentTimeMillis()) = "noop-straplog-${exportStamp(nowMs)}.txt"
    fun rawCaptureFilename(nowMs: Long = System.currentTimeMillis()) = "noop-straplog-${exportStamp(nowMs)}.bin"

    /**
     * Mirror the latest strap-log tail into the durable [StrapLogBuffer] (#510). Called from the same UI
     * actions that ship a log interactively, AND on demand by [DebugExportScheduler] before a scheduled
     * write, so the 24h rolling buffer that the background worker reads is kept current even though the
     * worker can't reach the live BLE client. REPLACE semantics: `logText` is the client's authoritative
     * recent window, so we overwrite rather than append (no overlap duplication).
     */
    fun mirrorToRollingBuffer(logText: String) {
        StrapLogBuffer.replaceWith(logText)
    }

    /**
     * The SCHEDULED daily debug export (#510): write the rolling-buffer strap log — plus the raw 5/MG
     * capture alongside as a `.bin`, if one exists — into the app-private export dir under a timestamped
     * name, returning the files written (log first). Unlike the interactive share paths this fires no
     * chooser: it runs from a [androidx.work.Worker] with no UI, leaving a dated pair on disk the user can
     * pick up later from Settings or a file manager. Reuses [StrapLogBuffer.snapshot] for the body so the
     * scheduled file matches what an interactive share would have shown.
     *
     * [logText] is the live tail if the scheduler could reach the BLE client; when it can't, it passes the
     * empty string and we fall back to the rolling buffer alone. Best-effort: returns an empty list on
     * failure rather than throwing into the worker.
     */
    fun writeScheduledExport(context: Context, logText: String, nowMs: Long = System.currentTimeMillis()): List<File> =
        runCatching {
            if (logText.isNotBlank()) StrapLogBuffer.replaceWith(logText, nowMs)
            val body = StrapLogBuffer.snapshot(nowMs)

            val dir = exportDir(context)
            val out = arrayListOf<File>()

            val header = buildString {
                appendLine("NOOP strap log (scheduled debug export)")
                appendLine("App:     ${BuildConfig.VERSION_NAME} (${BuildConfig.TIER})")
                appendLine("Android: ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})")
                appendLine("Device:  ${Build.MANUFACTURER} ${Build.MODEL}")
                appendLine("─".repeat(40))
            }
            val text = body.ifBlank { "(rolling strap-log buffer is empty — connect to your strap so lines accrue)" }
            val logFile = File(dir, strapLogFilename(nowMs))
            logFile.writeText(header + "\n" + text)
            out.add(logFile)

            // The raw 5/MG capture (JSONL of every backfilled frame) copied alongside as a matching `.bin`
            // so the scheduled drop is a self-contained pair, mirroring the interactive shareRawAndLog. Only
            // present when a 5/MG owner has the opt-in capture on and a history sync has run.
            val main = File(context.filesDir, com.noop.ble.WhoopBleClient.WHOOP5_CAPTURE_FILE)
            val prev = File(context.filesDir, "${com.noop.ble.WhoopBleClient.WHOOP5_CAPTURE_FILE}.1")
            if (main.exists() || prev.exists()) {
                val rawFile = File(dir, rawCaptureFilename(nowMs))
                rawFile.outputStream().bufferedWriter().use { w ->
                    for (f in listOf(prev, main)) if (f.exists()) f.bufferedReader().use { r -> r.copyTo(w) }
                }
                out.add(rawFile)
            }
            out.toList()
        }.getOrDefault(emptyList())

    /** App-private export dir for the scheduled drops — under the same cache/logs tree the FileProvider
     *  already grants, so a future "open last export" share works without a manifest change. */
    private fun exportDir(context: Context): File =
        File(context.cacheDir, "logs").apply { mkdirs() }

    /**
     * Build the shareable strap-log file (header + body + last crash) under cache/logs and return it,
     * so both the single-share and the "raw + log" matched-pair export write the SAME content.
     */
    private fun writeStrapLogFile(context: Context, logText: String): File {
        // Mirror every interactively-shared tail into the durable rolling buffer (#510) so the scheduled
        // background export has a current source even when the live BLE client is gone.
        mirrorToRollingBuffer(logText)
        val header = buildString {
            appendLine("NOOP strap log")
            appendLine("App:     ${BuildConfig.VERSION_NAME} (${BuildConfig.TIER})")
            appendLine("Android: ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})")
            appendLine("Device:  ${Build.MANUFACTURER} ${Build.MODEL}")
            appendLine("─".repeat(40))
        }
        val body = logText.ifBlank { "(strap log is empty — connect to your strap, reproduce the issue, then share again)" }

        // Append the last captured crash (if any) so a device-specific crash like the Insights
        // tab (#224/#267) arrives with its real stack trace instead of being unreachable.
        val crash = com.noop.CrashCapture.lastCrash(context)
        val crashSection = if (crash != null) "\n\n${"─".repeat(40)}\nLast crash:\n$crash" else ""

        val dir = File(context.cacheDir, "logs").apply { mkdirs() }
        val file = File(dir, "noop-strap-log-${timestamp()}.txt")
        file.writeText(header + "\n" + body + crashSection)
        return file
    }

    /**
     * Build the shareable 5/MG raw-capture file (header + the rotated + live JSONL captures) under
     * cache/logs and return it, or null if no capture has been recorded yet. Shared by the single
     * share and the "raw + log" matched-pair export so both emit the SAME content.
     */
    private fun writeCaptureFile(context: Context): File? {
        val main = File(context.filesDir, com.noop.ble.WhoopBleClient.WHOOP5_CAPTURE_FILE)
        val prev = File(context.filesDir, "${com.noop.ble.WhoopBleClient.WHOOP5_CAPTURE_FILE}.1")
        if (!main.exists() && !prev.exists()) return null
        val header = buildString {
            appendLine("# NOOP 5/MG raw backfill capture (JSONL; one frame per line)")
            appendLine("# App: ${BuildConfig.VERSION_NAME} (${BuildConfig.TIER}) · Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT}) · ${Build.MANUFACTURER} ${Build.MODEL}")
            appendLine("# NOTE: contains raw biometric frames (heart rate, R-R, skin temp, motion) and the strap's console text — share only if you're comfortable with that.")
        }
        val dir = File(context.cacheDir, "logs").apply { mkdirs() }
        val out = File(dir, "noop-raw-capture-${timestamp()}.jsonl")
        out.outputStream().bufferedWriter().use { w ->
            w.write(header)
            // Oldest first: previous generation (if rotated), then the live file.
            for (f in listOf(prev, main)) if (f.exists()) f.bufferedReader().use { r -> r.copyTo(w) }
        }
        return out
    }

    private fun fileUri(context: Context, file: File) =
        FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)

    fun shareStrapLog(context: Context, logText: String) {
        runCatching {
            val file = writeStrapLogFile(context, logText)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_STREAM, fileUri(context, file))
                putExtra(Intent.EXTRA_SUBJECT, "NOOP strap log")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            context.startActivity(Intent.createChooser(send, "Share strap log"))
        }.onFailure {
            Toast.makeText(context, "Couldn't share the log: ${it.message}", Toast.LENGTH_LONG).show()
        }
    }

    /**
     * Shares the opt-in 5/MG raw backfill capture (JSONL of every frame from history syncs) for the
     * puffin biometric decode effort (#78). Copies filesDir → cache (the FileProvider path already
     * covers cache/logs) and prepends a header with an informed-consent line: the file holds raw
     * biometric frames and the strap's own console text.
     */
    fun shareWhoop5Capture(context: Context) {
        runCatching {
            val main = File(context.filesDir, com.noop.ble.WhoopBleClient.WHOOP5_CAPTURE_FILE)
            val prev = File(context.filesDir, "${com.noop.ble.WhoopBleClient.WHOOP5_CAPTURE_FILE}.1")
            if (!main.exists() && !prev.exists()) {
                Toast.makeText(
                    context,
                    "No capture yet — turn on \"Record 5/MG raw capture\", let a history sync run, then share again.",
                    Toast.LENGTH_LONG,
                ).show()
                return
            }
            val header = buildString {
                appendLine("# NOOP 5/MG raw backfill capture (JSONL; one frame per line)")
                appendLine("# App: ${BuildConfig.VERSION_NAME} (${BuildConfig.TIER}) · Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT}) · ${Build.MANUFACTURER} ${Build.MODEL}")
                appendLine("# NOTE: contains raw biometric frames (heart rate, R-R, skin temp, motion) and the strap's console text — share only if you're comfortable with that.")
            }
            val dir = File(context.cacheDir, "logs").apply { mkdirs() }
            val out = File(dir, "noop-whoop5-capture.jsonl")
            out.outputStream().bufferedWriter().use { w ->
                w.write(header)
                // Oldest first: previous generation (if rotated), then the live file.
                for (f in listOf(prev, main)) if (f.exists()) f.bufferedReader().use { r -> r.copyTo(w) }
            }
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", out)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, "NOOP 5/MG protocol capture")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            context.startActivity(Intent.createChooser(send, "Share 5/MG capture"))
        }.onFailure {
            Toast.makeText(context, "Couldn't share the capture: ${it.message}", Toast.LENGTH_LONG).show()
        }
    }
}
