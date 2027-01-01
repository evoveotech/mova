package com.mova.sync

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Spec-035 parity oracle: the EXPECTED literal below is verbatim stdout of
 * `Tools/SyncStatusOracle/main.swift` compiled against the Swift twin
 * (`Strand/Sync/SyncStreamStatus.swift`):
 *
 *     swiftc -O Strand/Sync/SyncStreamStatus.swift Tools/SyncStatusOracle/main.swift \
 *         -o /tmp/sync-status-oracle && /tmp/sync-status-oracle
 *
 * Regenerate the literal, never edit it to make this pass. The mirror test
 * guarding the other direction is `StrandTests/SyncStreamStatusTests`.
 */
class SyncStreamSwiftOracleTest {

    @Test
    fun `catalog and classifier match the Swift oracle byte-identically`() {
        val lines = mutableListOf<String>()

        for (stream in SyncStreamCatalog.all) {
            lines += "catalog:${stream.id}=${stream.tables.joinToString(",")}"
        }
        lines += "tables=" + SyncStreamCatalog.all.flatMap { it.tables }.sorted()
            .joinToString(",")

        for (entry in listOf(
            "upload:hr_sample:HTTP 429",
            "pull:sleep_session:timeout",
            "hot-pull:workout:HTTP 500",
            "bare message",
            "upload:",
            "upload::x",
            "nocolon",
            "pull:metric_series:quota exceeded: retry later",
        )) {
            lines += "err:$entry=${SyncStreamClassifier.errorTable(entry) ?: "nil"}"
        }

        fun line(id: String, i: SyncStreamInputs) {
            val s = SyncStreamClassifier.classify(id, i)
            val reason = s.pendingReason?.let {
                when (it) {
                    SyncStreamPendingReason.SERVER_NEWER -> "serverNewer"
                    SyncStreamPendingReason.LOCAL_NEWER -> "localNewer"
                }
            } ?: "-"
            val rows = s.serverRows?.toString() ?: "nil"
            val state = when (s.state) {
                SyncStreamState.SYNCED -> "synced"
                SyncStreamState.PENDING -> "pending"
                SyncStreamState.ATTENTION -> "attention"
                SyncStreamState.NEVER_SYNCED -> "neverSynced"
            }
            lines += "case:$id=$state:$reason:$rows:${s.lastPulledAt}:${s.error ?: "nil"}"
        }

        line("heart", SyncStreamInputs(pullHighwater = 100, everSynced = true,
            serverRows = 5, serverUpdatedAt = 90, hasPendingUpload = false,
            error = "upload:hr_sample:HTTP 429"))
        line("sleep", SyncStreamInputs(pullHighwater = 100, everSynced = true,
            serverRows = 12, serverUpdatedAt = 200, hasPendingUpload = false, error = null))
        line("body", SyncStreamInputs(pullHighwater = 100, everSynced = true,
            serverRows = 3, serverUpdatedAt = 100, hasPendingUpload = true, error = null))
        line("vitals", SyncStreamInputs(pullHighwater = 0, everSynced = false,
            serverRows = 7, serverUpdatedAt = 50, hasPendingUpload = true,
            error = "pull:battery:HTTP 500"))
        line("scores", SyncStreamInputs(pullHighwater = 10, everSynced = true,
            serverRows = null, serverUpdatedAt = 20, hasPendingUpload = true, error = null))
        line("lift", SyncStreamInputs(pullHighwater = 0, everSynced = false,
            serverRows = 0, serverUpdatedAt = null, hasPendingUpload = false, error = null))
        line("journal", SyncStreamInputs(pullHighwater = 0, everSynced = false,
            serverRows = null, serverUpdatedAt = null, hasPendingUpload = false, error = null))
        line("body", SyncStreamInputs(pullHighwater = 0, everSynced = false,
            serverRows = 0, serverUpdatedAt = null, hasPendingUpload = true, error = null))
        line("activity", SyncStreamInputs(pullHighwater = 300, everSynced = true,
            serverRows = 42, serverUpdatedAt = 300, hasPendingUpload = false, error = null))
        line("devices", SyncStreamInputs(pullHighwater = 0, everSynced = true,
            serverRows = null, serverUpdatedAt = null, hasPendingUpload = false, error = null))
        line("workouts", SyncStreamInputs(pullHighwater = 500, everSynced = true,
            serverRows = 9, serverUpdatedAt = 500, hasPendingUpload = false, error = null))
        line("system", SyncStreamInputs(pullHighwater = 0, everSynced = false,
            serverRows = 2, serverUpdatedAt = 42, hasPendingUpload = false, error = null))

        assertEquals(EXPECTED, lines.joinToString("\n"))
    }

    private companion object {
        const val EXPECTED = """catalog:heart=hr_sample,rr_interval,ppg_hr_sample,ppg_waveform_sample,ecg_waveform_sample
catalog:sleep=sleep_session,sleep_state_sample,dismissed_sleep
catalog:workouts=workout,live_session,dismissed_workout
catalog:activity=step_sample,apple_step_hour,apple_daily,gravity_sample
catalog:vitals=spo2_sample,skin_temp_sample,resp_sample,battery,v18_aux_sample,raw_imu_sample,raw_batch
catalog:scores=daily_metric,metric_series,score_input_provenance
catalog:body=body_weight_entry,food_entry,fasting_window,medication,medication_dose
catalog:lift=lift_exercise,lift_program,lift_program_item,lift_session,lift_set
catalog:devices=device,paired_device,day_ownership,oura_raw
catalog:journal=journal,lab_marker,coach_message
catalog:system=event,cursors
tables=apple_daily,apple_step_hour,battery,body_weight_entry,coach_message,cursors,daily_metric,day_ownership,device,dismissed_sleep,dismissed_workout,ecg_waveform_sample,event,fasting_window,food_entry,gravity_sample,hr_sample,journal,lab_marker,lift_exercise,lift_program,lift_program_item,lift_session,lift_set,live_session,medication,medication_dose,metric_series,oura_raw,paired_device,ppg_hr_sample,ppg_waveform_sample,raw_batch,raw_imu_sample,resp_sample,rr_interval,score_input_provenance,skin_temp_sample,sleep_session,sleep_state_sample,spo2_sample,step_sample,v18_aux_sample,workout
err:upload:hr_sample:HTTP 429=hr_sample
err:pull:sleep_session:timeout=sleep_session
err:hot-pull:workout:HTTP 500=workout
err:bare message=nil
err:upload:=nil
err:upload::x=nil
err:nocolon=nil
err:pull:metric_series:quota exceeded: retry later=metric_series
case:heart=attention:-:5:100:upload:hr_sample:HTTP 429
case:sleep=pending:serverNewer:12:100:nil
case:body=pending:localNewer:3:100:nil
case:vitals=attention:-:7:0:pull:battery:HTTP 500
case:scores=pending:serverNewer:nil:10:nil
case:lift=neverSynced:-:0:0:nil
case:journal=neverSynced:-:nil:0:nil
case:body=pending:localNewer:0:0:nil
case:activity=synced:-:42:300:nil
case:devices=synced:-:nil:0:nil
case:workouts=synced:-:9:500:nil
case:system=pending:serverNewer:2:0:nil"""
    }
}
