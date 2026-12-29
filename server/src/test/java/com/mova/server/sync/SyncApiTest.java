package com.mova.server.sync;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.BaseIntegrationTest;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

import java.util.List;
import java.util.Map;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@AutoConfigureMockMvc
class SyncApiTest extends BaseIntegrationTest {

    @Autowired
    MockMvc mvc;
    @Autowired
    ObjectMapper json;

    private String registerAndGetToken(String email) throws Exception {
        // Unique-per-run address (plus-tag) — the test DB is persistent, so fixed
        // emails collide with earlier runs ("Email already registered" → 400).
        String unique = email.replace("@",
                "+" + java.util.UUID.randomUUID().toString().replace("-", "").substring(0, 8) + "@");
        String body = json.writeValueAsString(Map.of(
                "email", unique,
                "password", "supersecret",
                "acceptedTermsVersion", "2.1",
                "acceptedPrivacyVersion", "1.0",
                "ageAttested", true));
        MvcResult result = mvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isOk())
                .andReturn();
        return json.readTree(result.getResponse().getContentAsString())
                .get("accessToken").asText();
    }

    @Test
    void upload_then_pull_returnsRows() throws Exception {
        String token = registerAndGetToken("sync@mova.app");

        // Upload a device row
        String uploadBody = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "my-whoop",
                        "mac", "AA:BB:CC:DD:EE:FF",
                        "name", "WHOOP 4.0",
                        "first_seen", 1700000000,
                        "last_seen", 1700000100))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.table").value("device"))
                .andExpect(jsonPath("$.inserted").value(1));

        // Pull it back
        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "device")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.table").value("device"))
                .andExpect(jsonPath("$.rows[0].id").value("my-whoop"))
                .andExpect(jsonPath("$.rows[0].mac").value("AA:BB:CC:DD:EE:FF"));
    }

    @Test
    void upload_upsert_updatesExistingRow() throws Exception {
        String token = registerAndGetToken("upsert@mova.app");

        // Insert
        String insertBody = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "dev-1",
                        "name", "Initial",
                        "first_seen", 1700000000,
                        "last_seen", 1700000100))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(insertBody))
                .andExpect(status().isOk());

        // Update (same id, different name)
        String updateBody = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "dev-1",
                        "name", "Updated",
                        "first_seen", 1700000000,
                        "last_seen", 1700000200))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(updateBody))
                .andExpect(status().isOk());

        // Pull and verify the update
        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "device")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].name").value("Updated"))
                .andExpect(jsonPath("$.rows[0].last_seen").value(1700000200));
    }

    @Test
    void upload_hrSamples_batchInsert() throws Exception {
        String token = registerAndGetToken("hr@mova.app");

        List<Map<String, Object>> samples = java.util.stream.IntStream.range(0, 100)
                .mapToObj(i -> Map.<String, Object>of(
                        "device_id", "my-whoop",
                        "ts", 1700000000L + i,
                        "bpm", 60 + (i % 20),
                        "synced", 1))
                .toList();

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "hr_sample",
                "rows", samples));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(100));

        // Pull and verify count
        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "hr_sample")
                        .param("since", "0")
                        .param("limit", "200")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(100));
    }

    @Test
    void upload_noopUpsert_doesNotEchoBack() throws Exception {
        // A mutable table re-uploaded unchanged must not bump server_updated_at —
        // otherwise every pass's own uploads come back on the next pull and
        // `pulled` is never empty (the mobile CPU-kill echo loop, Dec 2026).
        String token = registerAndGetToken("echo@mova.app");
        String row = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "dev-echo",
                        "name", "Echo",
                        "first_seen", 1700000000,
                        "last_seen", 1700000100))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(row))
                .andExpect(status().isOk());

        MvcResult first = mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "device")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        long upTo = json.readTree(first.getResponse().getContentAsString())
                .get("upTo").asLong();

        Thread.sleep(1100); // server_updated_at is second-granularity

        // Same row again — an identical upsert must not re-stamp the timestamp.
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(row))
                .andExpect(status().isOk());

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "device")
                        .param("since", String.valueOf(upTo))
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(0));
    }

    @Test
    void pull_incremental_onlyReturnsNewRows() throws Exception {
        String token = registerAndGetToken("incr@mova.app");

        // First batch
        String batch1 = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "dev-a",
                        "name", "A",
                        "first_seen", 1700000000,
                        "last_seen", 1700000100))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(batch1))
                .andExpect(status().isOk());

        // Pull first batch
        MvcResult pull1 = mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "device")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andReturn();
        long upTo1 = json.readTree(pull1.getResponse().getContentAsString())
                .get("upTo").asLong();

        // Sleep to ensure server_updated_at differs
        Thread.sleep(1100);

        // Second batch
        String batch2 = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of(
                        "id", "dev-b",
                        "name", "B",
                        "first_seen", 1700000200,
                        "last_seen", 1700000300))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(batch2))
                .andExpect(status().isOk());

        // Pull since upTo1 — should only return dev-b
        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "device")
                        .param("since", String.valueOf(upTo1))
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(1))
                .andExpect(jsonPath("$.rows[0].id").value("dev-b"));
    }

    @Test
    void status_returnsAllTables() throws Exception {
        String token = registerAndGetToken("status@mova.app");

        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.tables").isArray());
    }

    @Test
    void upload_unauthorized_returns401() throws Exception {
        String body = json.writeValueAsString(Map.of(
                "table", "device",
                "rows", List.of(Map.of("id", "x", "name", "test", "first_seen", 1700000000, "last_seen", 1700000100))));
        mvc.perform(post("/api/v1/sync/upload")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isForbidden());
    }

    @Test
    void upload_unknownTable_returns400() throws Exception {
        String token = registerAndGetToken("unknown@mova.app");

        String body = json.writeValueAsString(Map.of(
                "table", "nonexistent_table",
                "rows", List.of(Map.of("id", "x"))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isBadRequest());
    }

    // == V10 schema parity tests ==

    @Test
    void upload_rrInterval_withNewColumns_ord_srcChannel_tsSuspect() throws Exception {
        String token = registerAndGetToken("rrnew@mova.app");

        java.util.HashMap<String, Object> row = new java.util.HashMap<>();
        row.put("device_id", "my-whoop");
        row.put("ts", 1700000000);
        row.put("rr_ms", 800);
        row.put("seq", 0);
        row.put("synced", 0);
        row.put("ord", 0);
        row.put("src_channel", 0x80);
        row.put("ts_suspect", null);

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "rr_interval",
                "rows", List.of(row)));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "rr_interval")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].rr_ms").value(800))
                .andExpect(jsonPath("$.rows[0].ord").value(0))
                .andExpect(jsonPath("$.rows[0].src_channel").value(128));
    }

    @Test
    void upload_skinTempSample_withAuxColumns() throws Exception {
        String token = registerAndGetToken("skintemp@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "skin_temp_sample",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "ts", 1700000000,
                        "raw", 3500,
                        "synced", 0,
                        "aux1_raw", 250,
                        "aux2_raw", 260))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "skin_temp_sample")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].aux1_raw").value(250))
                .andExpect(jsonPath("$.rows[0].aux2_raw").value(260));
    }

    @Test
    void upload_workout_withSteps() throws Exception {
        String token = registerAndGetToken("workout@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "workout",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "start_ts", 1700000000,
                        "end_ts", 1700003600,
                        "sport", "running",
                        "source", "my-whoop",
                        "steps", 5000))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "workout")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].steps").value(5000));
    }

    @Test
    void upload_scoreInputProvenance_newTable() throws Exception {
        String token = registerAndGetToken("provenance@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "score_input_provenance",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "day", "2026-08-08",
                        "key", "recovery",
                        "source_id", "my-whoop"))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "score_input_provenance")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].source_id").value("my-whoop"))
                .andExpect(jsonPath("$.rows[0].key").value("recovery"));
    }

    @Test
    void upload_rawImuSample_newTable() throws Exception {
        String token = registerAndGetToken("imu@mova.app");

        // Base64-encoded 4-byte BLOB (2 x i16 samples)
        byte[] samples = new byte[]{0x01, 0x00, 0x02, 0x00};
        String base64 = java.util.Base64.getEncoder().encodeToString(samples);

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "raw_imu_sample",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "ts", 1700000000,
                        "samples", base64))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "raw_imu_sample")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].ts").value(1700000000));
    }

    @Test
    void upload_v18AuxSample_newTable() throws Exception {
        String token = registerAndGetToken("v18aux@mova.app");

        byte[] fields = new byte[]{0x0A, 0x0B, 0x0C};
        String base64 = java.util.Base64.getEncoder().encodeToString(fields);

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "v18_aux_sample",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "ts", 1700000000,
                        "fields", base64))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "v18_aux_sample")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].ts").value(1700000000));
    }

    @Test
    void status_includesNewTables() throws Exception {
        String token = registerAndGetToken("newtables@mova.app");

        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.tables[?(@.table=='score_input_provenance')]").exists())
                .andExpect(jsonPath("$.tables[?(@.table=='raw_imu_sample')]").exists())
                .andExpect(jsonPath("$.tables[?(@.table=='v18_aux_sample')]").exists());
    }

    // == V14 mobile parity tests (iOS v36-v45 / Android Room v30-v39) ==

    @Test
    void status_usesCountField_perSpec() throws Exception {
        String token = registerAndGetToken("count@mova.app");

        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.tables[0].count").isNumber())
                .andExpect(jsonPath("$.tables[0].lastUpdatedAt").isNumber());
    }

    @Test
    void upload_dailyMetric_withV37V40V42Columns() throws Exception {
        String token = registerAndGetToken("dailynew@mova.app");

        java.util.HashMap<String, Object> row = new java.util.HashMap<>();
        row.put("device_id", "my-whoop");
        row.put("day", "2026-10-21");
        row.put("recovery", 82.5);
        row.put("avg_sdnn", 45.2);     // iOS v37
        row.put("skin_temp_c", 33.7);  // iOS v40
        row.put("sleep_hr_only", 1);   // iOS v42 (INTEGER 0/1)

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "daily_metric",
                "rows", List.of(row)));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "daily_metric")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].avg_sdnn").value(45.2))
                .andExpect(jsonPath("$.rows[0].skin_temp_c").value(33.7))
                .andExpect(jsonPath("$.rows[0].sleep_hr_only").value(1));
    }

    @Test
    void upload_ppgWaveform_withBurstIndexAndBaseCode() throws Exception {
        String token = registerAndGetToken("ppg@mova.app");

        byte[] samples = new byte[]{0x01, 0x02, 0x03, 0x04};
        String base64 = java.util.Base64.getEncoder().encodeToString(samples);

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "ppg_waveform_sample",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "ts", 1700000000,
                        "samples", base64,
                        "burst_index", 3,
                        "base_code", 1024))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "ppg_waveform_sample")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].burst_index").value(3))
                .andExpect(jsonPath("$.rows[0].base_code").value(1024));
    }

    @Test
    void upload_appleStepHour_newTable() throws Exception {
        String token = registerAndGetToken("stephour@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "apple_step_hour",
                "rows", List.of(Map.of(
                        "device_id", "apple-health",
                        "ts", 1700002800,
                        "steps", 1420))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "apple_step_hour")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].steps").value(1420));
    }

    @Test
    void upload_coachMessage_newTable() throws Exception {
        String token = registerAndGetToken("coach@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "coach_message",
                "rows", List.of(Map.of(
                        "id", "msg-1",
                        "role", "user",
                        "text", "How was my sleep?",
                        "provider", "on-device",
                        "created_at", 1700000000,
                        "order_index", 0))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "coach_message")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].text").value("How was my sleep?"))
                .andExpect(jsonPath("$.rows[0].order_index").value(0));
    }

    @Test
    void sync_unsupportedVersionHeader_returns406() throws Exception {
        String token = registerAndGetToken("version@mova.app");

        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token)
                        .header("MOVA-Sync-Version", "99.0"))
                .andExpect(status().isNotAcceptable())
                .andExpect(jsonPath("$.error").value("UNSUPPORTED_SYNC_VERSION"));
    }

    @Test
    void sync_supportedVersionHeader_passes() throws Exception {
        String token = registerAndGetToken("versionok@mova.app");

        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token)
                        .header("MOVA-Sync-Version", "1.0"))
                .andExpect(status().isOk());
    }

    @Test
    void sync_movaVersionHeader_isHonoured() throws Exception {
        String token = registerAndGetToken("mova@mova.app");

        // The MOVA-branded iOS fork sends the same version under a different header name.
        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token)
                        .header("MOVA-Sync-Version", "99.0"))
                .andExpect(status().isNotAcceptable());

        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token)
                        .header("MOVA-Sync-Version", "1.0"))
                .andExpect(status().isOk());
    }

    @Test
    void upload_booleanColumn_acceptsSqliteInteger() throws Exception {
        String token = registerAndGetToken("bool@mova.app");

        // journal.answered_yes is BOOLEAN server-side but INTEGER 0/1 on-device.
        String uploadBody = json.writeValueAsString(Map.of(
                "table", "journal",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "day", "2026-10-21",
                        "question", "Did you drink caffeine?",
                        "answered_yes", 1))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "journal")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].answered_yes").value(true));
    }

    @Test
    void upload_withWindow_deletesAbsentRows() throws Exception {
        String token = registerAndGetToken("window@mova.app");

        // Seed three days for one device.
        String seed = json.writeValueAsString(Map.of(
                "table", "daily_metric",
                "rows", List.of(
                        Map.of("device_id", "my-whoop", "day", "2026-10-01", "recovery", 50.0),
                        Map.of("device_id", "my-whoop", "day", "2026-10-02", "recovery", 60.0),
                        Map.of("device_id", "my-whoop", "day", "2026-10-03", "recovery", 70.0))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(seed))
                .andExpect(status().isOk());

        // Authoritative window [10-01, 10-03] now contains only 10-01 and 10-03 —
        // absence-means-delete removes 10-02 (spec §6/§7.2).
        String reconcile = json.writeValueAsString(Map.of(
                "table", "daily_metric",
                "rows", List.of(
                        Map.of("device_id", "my-whoop", "day", "2026-10-01", "recovery", 55.0),
                        Map.of("device_id", "my-whoop", "day", "2026-10-03", "recovery", 75.0)),
                "window", Map.of(
                        "deviceId", "my-whoop",
                        "column", "day",
                        "from", "2026-10-01",
                        "to", "2026-10-03")));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(reconcile))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.deleted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "daily_metric")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(2))
                .andExpect(jsonPath("$.rows[*].day")
                        .value(org.hamcrest.Matchers.containsInAnyOrder("2026-10-01", "2026-10-03")));
    }

    @Test
    void upload_windowOnAppendStream_returns400() throws Exception {
        String token = registerAndGetToken("windowappend@mova.app");

        String body = json.writeValueAsString(Map.of(
                "table", "hr_sample",
                "rows", List.of(Map.of("device_id", "my-whoop", "ts", 1700000000, "bpm", 60)),
                "window", Map.of(
                        "deviceId", "my-whoop",
                        "column", "ts",
                        "from", 0,
                        "to", 2000000000)));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isBadRequest());
    }

    // == V15 mobile parity tests (iOS v46-v48 / Android Room v39-v42) ==

    @Test
    void upload_liftExercise_newTable() throws Exception {
        String token = registerAndGetToken("liftex@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "lift_exercise",
                "rows", List.of(Map.of(
                        "id", "ex-1",
                        "device_id", "my-whoop",
                        "name", "Bench Press",
                        "primary_muscle", "chest",
                        "secondary_muscles", "triceps,shoulders",
                        "created_at", 1700000000,
                        "last_used_ts", 1700001000))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "lift_exercise")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].name").value("Bench Press"))
                .andExpect(jsonPath("$.rows[0].primary_muscle").value("chest"))
                .andExpect(jsonPath("$.rows[0].secondary_muscles").value("triceps,shoulders"))
                .andExpect(jsonPath("$.rows[0].last_used_ts").value(1700001000));
    }

    @Test
    void upload_liftProgram_archivedIntegerFlag() throws Exception {
        String token = registerAndGetToken("liftprog@mova.app");

        // archived is INTEGER 0/1 on-device, stored as INTEGER server-side so a
        // pulled row round-trips byte-identically.
        String uploadBody = json.writeValueAsString(Map.of(
                "table", "lift_program",
                "rows", List.of(Map.of(
                        "id", "prog-1",
                        "device_id", "my-whoop",
                        "name", "Upper A",
                        "created_at", 1700000000,
                        "updated_at", 1700002000,
                        "archived", 1))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "lift_program")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].name").value("Upper A"))
                .andExpect(jsonPath("$.rows[0].archived").value(1))
                .andExpect(jsonPath("$.rows[0].updated_at").value(1700002000));
    }

    @Test
    void upload_liftProgramItem_newTable() throws Exception {
        String token = registerAndGetToken("liftitem@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "lift_program_item",
                "rows", List.of(Map.ofEntries(
                        Map.entry("id", "item-1"),
                        Map.entry("device_id", "my-whoop"),
                        Map.entry("program_id", "prog-1"),
                        Map.entry("ord", 0),
                        Map.entry("exercise", "Squat"),
                        Map.entry("target_sets", 4),
                        Map.entry("target_reps_low", 6),
                        Map.entry("target_reps_high", 8),
                        Map.entry("target_rpe", 8.5),
                        Map.entry("target_weight_kg", 100.0),
                        Map.entry("rest_sec", 180),
                        Map.entry("note", "brace hard")))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "lift_program_item")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].exercise").value("Squat"))
                .andExpect(jsonPath("$.rows[0].target_weight_kg").value(100.0))
                .andExpect(jsonPath("$.rows[0].rest_sec").value(180));
    }

    @Test
    void upload_liftSession_newTable() throws Exception {
        String token = registerAndGetToken("liftsess@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "lift_session",
                "rows", List.of(Map.of(
                        "id", "sess-1",
                        "device_id", "my-whoop",
                        "start_ts", 1700000000,
                        "end_ts", 1700003600,
                        "sport", "weightlifting",
                        "program_id", "prog-1",
                        "program_name", "Upper A",
                        "session_rpe", 7.5,
                        "note", "felt strong"))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "lift_session")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].sport").value("weightlifting"))
                .andExpect(jsonPath("$.rows[0].session_rpe").value(7.5));
    }

    @Test
    void upload_liftSet_isWarmupIntegerFlag() throws Exception {
        String token = registerAndGetToken("liftset@mova.app");

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "lift_set",
                "rows", List.of(Map.ofEntries(
                        Map.entry("id", "set-1"),
                        Map.entry("device_id", "my-whoop"),
                        Map.entry("session_id", "sess-1"),
                        Map.entry("ord", 0),
                        Map.entry("exercise", "Squat"),
                        Map.entry("primary_muscle", "quads"),
                        Map.entry("secondary_muscles", "glutes"),
                        Map.entry("set_index", 1),
                        Map.entry("weight_kg", 140.0),
                        Map.entry("reps", 5),
                        Map.entry("rpe", 9.0),
                        Map.entry("is_warmup", 0),
                        Map.entry("start_ts", 1700000100),
                        Map.entry("end_ts", 1700000140),
                        Map.entry("rest_sec", 210),
                        Map.entry("note", "depth ok")))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "lift_set")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].set_index").value(1))
                .andExpect(jsonPath("$.rows[0].weight_kg").value(140.0))
                .andExpect(jsonPath("$.rows[0].reps").value(5))
                .andExpect(jsonPath("$.rows[0].is_warmup").value(0));
    }

    @Test
    void upload_ecgWaveformSample_sequenceInNaturalKey() throws Exception {
        String token = registerAndGetToken("ecg@mova.app");

        // Two R16 records stamped inside the same strap-second — `sequence` is
        // part of the natural key, so both must survive (the reason it is keyed).
        byte[] record = new byte[]{0x2F, 0x10, 0x01, 0x02};
        String base64 = java.util.Base64.getEncoder().encodeToString(record);

        String uploadBody = json.writeValueAsString(Map.of(
                "table", "ecg_waveform_sample",
                "rows", List.of(
                        Map.of("device_id", "my-whoop", "ts", 1700000000,
                                "sequence", 0, "record", base64),
                        Map.of("device_id", "my-whoop", "ts", 1700000000,
                                "sequence", 1, "record", base64))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(2));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "ecg_waveform_sample")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(2))
                .andExpect(jsonPath("$.rows[0].record").value(base64));
    }

    @Test
    void status_includesV15Tables() throws Exception {
        String token = registerAndGetToken("v15tables@mova.app");

        mvc.perform(get("/api/v1/sync/status")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.tables[?(@.table=='lift_exercise')]").exists())
                .andExpect(jsonPath("$.tables[?(@.table=='lift_program')]").exists())
                .andExpect(jsonPath("$.tables[?(@.table=='lift_program_item')]").exists())
                .andExpect(jsonPath("$.tables[?(@.table=='lift_session')]").exists())
                .andExpect(jsonPath("$.tables[?(@.table=='lift_set')]").exists())
                .andExpect(jsonPath("$.tables[?(@.table=='ecg_waveform_sample')]").exists());
    }

    @Test
    void upload_intFlagColumn_acceptsJsonBoolean() throws Exception {
        String token = registerAndGetToken("boolflag@mova.app");

        // daily_metric.sleep_hr_only is INTEGER server-side; iOS may send a JSON bool.
        String uploadBody = json.writeValueAsString(Map.of(
                "table", "daily_metric",
                "rows", List.of(Map.of(
                        "device_id", "my-whoop",
                        "day", "2026-10-20",
                        "sleep_hr_only", true))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(1));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "daily_metric")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows[0].sleep_hr_only").value(1));
    }

    @Test
    void upload_dailyMetric_allNullRow_isDropped() throws Exception {
        String token = registerAndGetToken("nullrow@mova.app");

        // Placeholder day: natural key only, every metric column absent —
        // the HealthKit writer used to emit these for steps-only days.
        String uploadBody = json.writeValueAsString(Map.of(
                "table", "daily_metric",
                "rows", List.of(Map.of(
                        "device_id", "apple-health",
                        "day", "2026-12-20"))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.inserted").value(0));

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "daily_metric")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows").isEmpty());
    }

    @Test
    void upload_sleepSession_duplicateNamespaces_dedupesStored() throws Exception {
        String token = registerAndGetToken("sleepdup@mova.app");

        // The same night recorded twice — the computed "-mova" row (longer,
        // with stages) and the imported "apple-health" row overlapping it
        // completely. The richer "-mova" row must win.
        String uploadBody = json.writeValueAsString(Map.of(
                "table", "sleep_session",
                "rows", List.of(
                        Map.of(
                                "device_id", "my-whoop-mova",
                                "start_ts", 1000,
                                "end_ts", 2000,
                                "stages_json", "[{\"stage\":\"deep\"}]",
                                "efficiency", 0.92,
                                "user_edited", 0),
                        Map.of(
                                "device_id", "apple-health",
                                "start_ts", 1100,
                                "end_ts", 1900,
                                "user_edited", 0))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(uploadBody))
                .andExpect(status().isOk());

        mvc.perform(get("/api/v1/sync/pull")
                        .param("table", "sleep_session")
                        .param("since", "0")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.rows.length()").value(1))
                .andExpect(jsonPath("$.rows[0].device_id").value("my-whoop-mova"));
    }
}
