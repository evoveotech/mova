package com.mova.ui

import android.content.Context
import android.content.Intent
import android.os.Build
import android.widget.Toast
import androidx.core.content.FileProvider
import com.mova.BuildConfig
import com.mova.ble.PuffinFlags
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Shares the strap connection log as a plain-text file so users can attach it to a bug report.
 *
 * Android's `Log.d` output isn't reachable without adb, which is why people on issues #17/#18
 * couldn't share what was happening on their strap. [com.mova.ble.WhoopBleClient] now keeps an
 * in-memory ring buffer (`exportLogText()`); this writes it to a cache file and fires a share sheet.
 */
object LogExport {

    /**
     * A short `yyMMdd-HHmm` wall-clock stamp for export filenames (#510 — maddognik's protocol RE), so
     * a reporter who shares several strap logs / raw captures in a row gets sortable, non-colliding
     * files (e.g. `mova-strap-log-260617-1042.txt`). Locale-independent (US/POSIX) so the stamp is
     * stable on every device. Matches the Swift `FileExport.timestamp()`.
     */
    fun timestamp(): String =
        java.text.SimpleDateFormat("yyMMdd-HHmm", java.util.Locale.US)
            .format(System.currentTimeMillis())

    /**
     * A full `YYYYMMDD-HHMMSS` wall-clock stamp for the SCHEDULED daily auto-export (#510, maddognik), so
     * a day-after-day run drops sortable, second-precise, non-colliding files:
     * `mova-straplog-20260617-070000.txt` (and the raw `.bin` alongside). Distinct from [timestamp]
     * (minute-precision, for interactive shares) because the scheduler can fire twice in the same minute
     * across a reschedule and we never want one auto-export to clobber another. Locale-independent so the
     * stamp is identical on every device. Injectable epoch purely for the unit test.
     */
    fun exportStamp(nowMs: Long = System.currentTimeMillis()): String =
        java.text.SimpleDateFormat("yyyyMMdd-HHmmss", java.util.Locale.US).format(nowMs)

    /** The scheduled-export filenames, kept together so the formatter + extensions live in one place. */
    fun strapLogFilename(nowMs: Long = System.currentTimeMillis()) = "mova-straplog-${exportStamp(nowMs)}.txt"
    fun rawCaptureFilename(nowMs: Long = System.currentTimeMillis()) = "mova-straplog-${exportStamp(nowMs)}.bin"

    /**
     * Profile-tagged, self-describing bundle filename: `mova-<profile>-<platform>-v<version>-<yyMMdd-HHmm>.zip`
     * (spec section 5.1). Twin of the Swift `FileExport.bundleName`. Self-describing so a maintainer knows
     * the profile, platform and version before opening the zip. Uses the same minute-precision [timestamp]
     * the interactive shares use. Injectable epoch purely for the unit test.
     */
    fun bundleName(profile: String, platform: String, version: String, nowMs: Long = System.currentTimeMillis()): String {
        val stamp = java.text.SimpleDateFormat("yyMMdd-HHmm", java.util.Locale.US).format(nowMs)
        return "mova-$profile-$platform-v$version-$stamp.zip"
    }

    /**
     * Pure zip builder (twin of Swift `FileExport.zipData`): write `entries` (in-zip name to bytes) into a
     * single zip and return its bytes, or null if there are no entries. No file IO or UI so it is JVM
     * unit-testable. EVERY entry must already be redacted by the caller (spec section 5.3).
     */
    fun zipEntries(entries: List<Pair<String, ByteArray>>): ByteArray? {
        if (entries.isEmpty()) return null
        val bos = java.io.ByteArrayOutputStream()
        java.util.zip.ZipOutputStream(bos).use { zos ->
            for ((name, data) in entries) {
                zos.putNextEntry(java.util.zip.ZipEntry(name))
                zos.write(data)
                zos.closeEntry()
            }
        }
        return bos.toByteArray()
    }

    /**
     * Zip `entries` into one `.zip` under cache/logs (the FileProvider path) and fire the share chooser,
     * returning the staged file or null. Twin of Swift `FileExport.exportBundle`. EVERY entry must already
     * be redacted by the caller; the 20 MB cap is the assembler's job before this is called.
     *
     * The zip build + write (`zipEntries` + `writeBytes`) runs on [Dispatchers.IO] (#646/#651) so a
     * multi-MB bundle doesn't stall the caller's dispatcher; only the chooser intent fires back on
     * whatever dispatcher the caller resumed on (Main, for every UI call site today).
     */
    suspend fun exportBundle(context: Context, entries: List<Pair<String, ByteArray>>, suggestedName: String): File? =
        runCatching {
            val file = withContext(Dispatchers.IO) {
                zipEntries(entries)?.let { bytes ->
                    val dir = File(context.cacheDir, "logs").apply { mkdirs() }
                    File(dir, suggestedName).also { it.writeBytes(bytes) }
                }
            } ?: return null
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "application/zip"
                putExtra(Intent.EXTRA_STREAM, fileUri(context, file))
                putExtra(Intent.EXTRA_SUBJECT, suggestedName)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            context.startActivity(Intent.createChooser(send, "Share report bundle"))
            file
        }.onFailure {
            Toast.makeText(context, "Couldn't export the bundle: ${it.message}", Toast.LENGTH_LONG).show()
        }.getOrNull()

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
    suspend fun writeScheduledExport(context: Context, logText: String, nowMs: Long = System.currentTimeMillis()): List<File> =
        runCatching {
            if (logText.isNotBlank()) StrapLogBuffer.replaceWith(logText, nowMs)
            val body = StrapLogBuffer.snapshot(nowMs)

            val dir = exportDir(context)
            val out = arrayListOf<File>()

            val dynamic = com.mova.data.AndroidDiagnostics.dynamicLines(context)
            val header = buildString {
                appendLine("MOVA strap log (scheduled debug export)")
                appendLine(com.mova.data.AndroidDiagnostics.appIdentityLine)
                // #453: the rolling BODY is scrubbed by WhoopBleClient.log(), but these HEADER lines never pass
                // through it - and they carry device ids, which embed a BLE address for a re-added or second
                // strap. Same redactor, so one export cannot be safe while the other leaks.
                for (line in com.mova.data.AndroidDiagnostics.summaryLines(context)) {
                    appendLine(com.mova.ble.redactStrapLogPii(line))
                }
                for (line in dynamic) appendLine(com.mova.ble.redactStrapLogPii(line))
                appendLine("─".repeat(40))
            }
            val text = body.ifBlank { "(rolling strap-log buffer is empty; connect to your strap so lines accrue)" }
            val logFile = File(dir, strapLogFilename(nowMs))
            logFile.writeText(header + "\n" + text)
            out.add(logFile)

            // Retention (#642): scheduled exports accumulate silently with no UI in the loop (unlike an
            // interactive share, nobody is looking when this runs), so prune every write — mirrors
            // BackupSync.backupNow calling prune() right after it writes.
            pruneScheduledExports(context, DebugExportSettings.from(context).keepCount)

            out.toList()
        }.getOrDefault(emptyList())

    /** App-private export dir for the scheduled drops — under the same cache/logs tree the FileProvider
     *  already grants, so a future "open last export" share works without a manifest change. */
    private fun exportDir(context: Context): File =
        File(context.cacheDir, "logs").apply { mkdirs() }

    /** Filename prefix common to BOTH scheduled-export files (the `.txt` log and the `.bin` raw capture),
     *  distinct from the interactive-share prefixes (`mova-strap-log-`, `mova-raw-capture-`) so retention
     *  and the manual clear action only ever touch scheduled drops, never an interactive share sitting in
     *  the same cache/logs dir. */
    private const val SCHEDULED_PREFIX = "mova-straplog-"

    /**
     * The `yyyyMMdd-HHmmss` stamp embedded in one scheduled-export filename (log `.txt` or raw `.bin`),
     * or null if [filename] isn't one of ours. Pure — no file IO — so retention math is unit-testable.
     */
    fun scheduledExportStamp(filename: String): String? {
        if (!filename.startsWith(SCHEDULED_PREFIX)) return null
        val rest = filename.removePrefix(SCHEDULED_PREFIX)
        return when {
            rest.endsWith(".txt") -> rest.removeSuffix(".txt")
            rest.endsWith(".bin") -> rest.removeSuffix(".bin")
            else -> null
        }
    }

    /**
     * Scheduled-export STAMPS (not filenames) to prune to keep only the [keep] newest generations — a
     * day's log+raw pair shares a stamp and counts once. Mirrors [BackupSync.snapshotsToPrune]. The
     * fixed-width, zero-padded `yyyyMMdd-HHmmss` stamp sorts correctly as a plain string (no date
     * parsing needed). Empty when already within budget.
     */
    fun scheduledExportStampsToPrune(names: List<String>, keep: Int): Set<String> {
        val stamps = names.mapNotNull(::scheduledExportStamp).distinct().sortedDescending()
        return if (stamps.size <= keep) emptySet() else stamps.drop(keep).toSet()
    }

    /** Best-effort retention (#642): delete scheduled-export files beyond [keep] generations, oldest
     *  first. Called after every scheduled write. Listing/delete failures are ignored — a transient
     *  hiccup here must never fail the export itself. */
    private fun pruneScheduledExports(context: Context, keep: Int) {
        val files = exportDir(context).listFiles()?.toList() ?: return
        val toPrune = scheduledExportStampsToPrune(files.map { it.name }, keep)
        if (toPrune.isEmpty()) return
        for (f in files) {
            val stamp = scheduledExportStamp(f.name)
            if (stamp != null && stamp in toPrune) runCatching { f.delete() }
        }
    }

    /**
     * Manual "Clear scheduled exports" action (#642): delete every scheduled-export file right now,
     * regardless of the retention setting, so a user who wants the folder empty can make it so without
     * waiting for the next daily prune. Never touches interactive-share files (distinct filename
     * prefixes) or anything else under cache/logs. Returns the number of files removed; self-toasts like
     * the other actions in this object.
     */
    fun clearScheduledExports(context: Context): Int {
        val files = exportDir(context).listFiles()?.filter { scheduledExportStamp(it.name) != null }
            ?: emptyList()
        var removed = 0
        for (f in files) if (runCatching { f.delete() }.getOrDefault(false)) removed++
        val message = if (removed > 0) "Cleared $removed scheduled export file(s)." else "No scheduled exports to clear."
        Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        return removed
    }

    /**
     * Build the shareable strap-log file (header + body + last crash) under cache/logs and return it,
     * so both the single-share and the "raw + log" matched-pair export write the SAME content.
     */
    private suspend fun writeStrapLogFile(context: Context, logText: String): File {
        // Mirror every interactively-shared tail into the durable rolling buffer (#510) so the scheduled
        // background export has a current source even when the live BLE client is gone.
        mirrorToRollingBuffer(logText)
        val dynamic = com.mova.data.AndroidDiagnostics.dynamicLines(context)
        val header = buildString {
            appendLine("MOVA strap log")
            appendLine(com.mova.data.AndroidDiagnostics.appIdentityLine)
            // #453: the rolling BODY is scrubbed by WhoopBleClient.log(), but these HEADER lines never pass
            // through it - and they carry device ids, which embed a BLE address for a re-added or second
            // strap. Same redactor, so one export cannot be safe while the other leaks.
            for (line in com.mova.data.AndroidDiagnostics.summaryLines(context)) {
                appendLine(com.mova.ble.redactStrapLogPii(line))
            }
            for (line in dynamic) appendLine(com.mova.ble.redactStrapLogPii(line))
            appendLine("─".repeat(40))
        }
        val body = logText.ifBlank { "(strap log is empty; connect to your strap, reproduce the issue, then share again)" }

        // Append the last captured crash (if any) so a device-specific crash like the Insights
        // tab (#224/#267) arrives with its real stack trace instead of being unreachable.
        val crashText = crashSection(com.mova.CrashCapture.lastCrash(context))

        val dir = File(context.cacheDir, "logs").apply { mkdirs() }
        val file = File(dir, "mova-strap-log-${timestamp()}.txt")
        file.writeText(header + "\n" + body + crashText)
        return file
    }

    private fun fileUri(context: Context, file: File) =
        FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)

    suspend fun shareStrapLog(context: Context, logText: String) {
        runCatching {
            // writeStrapLogFile does blocking file IO (#646/#651) — keep it off whatever dispatcher the
            // caller is on (Main, for every UI call site today).
            val file = withContext(Dispatchers.IO) { writeStrapLogFile(context, logText) }
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_STREAM, fileUri(context, file))
                putExtra(Intent.EXTRA_SUBJECT, "MOVA strap log")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            context.startActivity(Intent.createChooser(send, "Share strap log"))
        }.onFailure {
            Toast.makeText(context, "Couldn't share the log: ${it.message}", Toast.LENGTH_LONG).show()
        }
    }

    /**
     * The trailing "Last crash" section of a shared strap log, with its PII scrubbed.
     *
     * The crash file is written by the uncaught-exception handler, so unlike the rolling body it never
     * passes through `WhoopBleClient.log()`'s sink — an exception message that names a strap ("no device
     * FD:..") would carry a real BLE address straight into a public issue, and this is the artifact
     * people attach to one. Same rule the header lines above already follow (#453): one export cannot
     * be safe while the other leaks. Pure so the redaction is assertable without a Context.
     *
     * A crash record survives updates, so the one printed here is routinely OLDER than the build that
     * wrote the log. A 25-day-old record from build 382 arrived under a "build 534" header twice in one
     * week of triage and read as a fresh crash both times. The record carries its own version code and
     * the header carries the running one, but nothing put the two side by side, so catching it depended
     * on the reader noticing. When they differ this says so, above the record, before it can alarm.
     */
    internal fun crashSection(crash: String?, runningVersionCode: Int = BuildConfig.VERSION_CODE): String {
        if (crash == null) return ""
        val stale = crashVersionCode(crash)?.takeIf { it != runningVersionCode }
        val note = if (stale == null) "" else
            "NOTE: this crash is from build $stale, not the build that wrote this log ($runningVersionCode).\n"
        return "\n\n" + "─".repeat(40) + "\nLast crash:\n" + note + com.mova.ble.redactStrapLogPii(crash)
    }

    /**
     * The version code out of a crash record's `app:` line (`app:    11.8.0-staging (382) · com.mova…`).
     *
     * Null when the record predates that line or is shaped differently: an unreadable record is left
     * alone rather than guessed at, because a wrong build number in that note would be worse than no
     * note at all. Pure, so both the match and the refusal to match are assertable.
     */
    internal fun crashVersionCode(crash: String): Int? =
        Regex("^app:\\s+\\S+\\s+\\((\\d+)\\)", RegexOption.MULTILINE)
            .find(crash)?.groupValues?.get(1)?.toIntOrNull()

}
