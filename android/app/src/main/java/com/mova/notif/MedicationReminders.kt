package com.mova.notif

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import com.mova.R
import com.mova.analytics.MedicationSchedule
import com.mova.data.WhoopDatabase
import com.mova.ui.MainActivity
import java.time.ZoneId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Spec 044 — medication dose reminders.
 *
 * Deliberately INEXACT one-shot alarms (`am.set`, RTC_WAKEUP): a medication nudge wants to
 * reach the user but — unlike the strap wake alarm — a few minutes of Doze deferral is
 * acceptable, so no exact-alarm permission is needed. Each scheduled instant arms ONE alarm;
 * the set is bounded by a rolling horizon ([HORIZON_DAYS]) and rebuilt on plan change, app
 * launch, receiver fire, and the boot/timezone receiver (wall-clock instants move when the
 * zone does).
 *
 * AlarmManager keeps no list of armed alarms, so cancellation works off the armed set this
 * object persists: every reschedule cancels the persisted set first, then re-arms — delete,
 * disable, and timezone hops can never strand an orphaned reminder.
 *
 * Privacy (FR-03): the notification copy is two static resource strings — no medicine name,
 * dose, or count can ever reach the lock screen. The medication id rides the alarm's data URI
 * (it never leaves the device); the tap routes to the Medications page via
 * `mova://medications`.
 */
object MedicationReminders {

    const val CHANNEL_ID = "mova_medication"
    const val ACTION_REMIND = "com.mova.med.action.DOSE_REMIND"
    const val ACTION_OPEN = "mova.med.action.OPEN"
    private const val PREFS = "mova_med_reminders"
    private const val KEY_ARMED = "armed"
    private const val HORIZON_DAYS = 3
    private const val NOTIF_ID = 4400     // 4201-4204 conn/illness/inactivity/alarm, 4311 wind-down

    /**
     * Rebuild the armed set: cancel every previously armed alarm, then arm one alarm per
     * scheduled instant of every ENABLED plan inside the horizon. Suspend — Room reads the
     * plans; callers launch on Dispatchers.IO. O(#medications × horizon), one-shot per change.
     */
    suspend fun reschedule(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

        // Cancel the persisted armed set — the only way to revoke alarms for a plan the user
        // may already have deleted (its instants are unknowable after the row is gone).
        for (key in armedSet(context)) {
            val parts = key.split("|", limit = 2)
            val ts = parts.getOrNull(1)?.toLongOrNull() ?: continue
            runCatching { am.cancel(remindIntent(context, parts[0], ts)) }
        }

        val dao = WhoopDatabase.get(context).medicationDao()
        val meds = dao.enabledMedications(com.mova.data.MedicationDao.MEDICATION_DEVICE_ID)
        val now = System.currentTimeMillis() / 1000
        val armed = HashSet<String>()

        for (med in meds) {
            val instants = MedicationSchedule.planOccurrences(
                timesJson = med.timesJson,
                weekdaysJson = med.weekdaysJson,
                startDay = med.startDay,
                endDay = med.endDay,
                from = now,
                horizonDays = HORIZON_DAYS,
                zone = ZoneId.systemDefault(),
            )
            for (ts in instants) {
                runCatching {
                    am.set(AlarmManager.RTC_WAKEUP, ts * 1000, remindIntent(context, med.id, ts))
                    armed.add("${med.id}|$ts")
                }
            }
        }
        prefs(context).edit().putStringSet(KEY_ARMED, armed).apply()
    }

    /** Post the generic reminder + roll the horizon forward. Called from [MedicationReceiver]. */
    suspend fun onFired(context: Context, medicationId: String, scheduledFor: Long) {
        val dao = WhoopDatabase.get(context).medicationDao()
        // Materialize the instant so the dose exists in the book even if the app never opens —
        // the reminder firing IS the dose coming due (FR-05). Idempotent on the natural key.
        dao.medicationById(medicationId)?.let { med ->
            dao.materializeDoses(med, listOf(scheduledFor), now = System.currentTimeMillis() / 1000)
        }
        fireNotification(context)
        reschedule(context)
    }

    /** Raise the reminder notification — generic copy, no medicine data (FR-03). */
    fun fireNotification(context: Context) {
        ensureChannel(context)
        runCatching {
            val open = PendingIntent.getActivity(
                context, 0, tapIntent(context),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val n = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_heart)
                .setContentTitle(context.getString(R.string.med_reminder_title))
                .setContentText(context.getString(R.string.med_reminder_body))
                .setContentIntent(open)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .build()
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIF_ID, n)
        }
    }

    /** The copy the notification carries — exposed so a test can pin that it is STATIC:
     *  whatever plan is stored, the payload cannot contain a medicine name, dose or count
     *  (AC-03). */
    fun notificationCopy(context: Context): Pair<String, String> =
        context.getString(R.string.med_reminder_title) to context.getString(R.string.med_reminder_body)

    private fun armedSet(context: Context): Set<String> =
        prefs(context).getStringSet(KEY_ARMED, emptySet()) ?: emptySet()

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Distinct PendingIntents per (medication, instant) — the data URI is what makes them
     *  distinct, so requestCode stays 0 (the GuidanceWakeup idiom). */
    private fun remindIntent(context: Context, medicationId: String, scheduledFor: Long): PendingIntent =
        PendingIntent.getBroadcast(
            context, 0,
            Intent(context, MedicationReceiver::class.java)
                .setAction(ACTION_REMIND)
                .setData(Uri.parse("mova://med-remind/$medicationId/$scheduledFor"))
                .putExtra("medicationId", medicationId)
                .putExtra("scheduledFor", scheduledFor),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    /** Tap-through: open the app on the Medications page (MainActivity reads [isTap]). */
    fun tapIntent(context: Context) = Intent(context, MainActivity::class.java)
        .setAction(ACTION_OPEN)
        .setData(Uri.parse("mova://medications"))
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)

    fun isTap(intent: Intent?): Boolean =
        intent?.action == ACTION_OPEN && intent.dataString == "mova://medications"

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        runCatching {
            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (mgr.getNotificationChannel(CHANNEL_ID) != null) return
            mgr.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Medication reminders", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "Reminders for the doses in your medication plan."
                },
            )
        }
    }
}

/** Receives one armed dose instant: materializes the dose, posts the generic reminder, and
 *  reschedules so the rolling horizon keeps moving. Not exported. */
class MedicationReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != MedicationReminders.ACTION_REMIND) return
        val medId = intent.getStringExtra("medicationId") ?: return
        val ts = intent.getLongExtra("scheduledFor", -1)
        if (ts <= 0) return
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                withTimeoutOrNull(8_000) {
                    MedicationReminders.onFired(context.applicationContext, medId, ts)
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Log.w("MedicationReminders", "Dose reminder failed", error)
            } finally {
                pending.finish()
            }
        }
    }
}

/** Re-arms the reminder set after reboot / time-set / timezone-change / app update — all four
 *  clear or invalidate wall-clock alarms (a moved timezone shifts every "08:00" instant). */
class MedicationBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> Unit
            else -> return
        }
        val pending = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                withTimeoutOrNull(8_000) {
                    MedicationReminders.reschedule(context.applicationContext)
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Log.w("MedicationReminders", "Re-arm failed", error)
            } finally {
                pending.finish()
            }
        }
    }
}
