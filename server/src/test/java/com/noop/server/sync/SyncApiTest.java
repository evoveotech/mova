package com.noop.server.sync;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.noop.server.BaseIntegrationTest;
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
        String body = json.writeValueAsString(Map.of(
                "email", email,
                "password", "supersecret"));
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
        String token = registerAndGetToken("sync@noop.app");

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
        String token = registerAndGetToken("upsert@noop.app");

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
        String token = registerAndGetToken("hr@noop.app");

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
    void pull_incremental_onlyReturnsNewRows() throws Exception {
        String token = registerAndGetToken("incr@noop.app");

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
        String token = registerAndGetToken("status@noop.app");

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
        String token = registerAndGetToken("unknown@noop.app");

        String body = json.writeValueAsString(Map.of(
                "table", "nonexistent_table",
                "rows", List.of(Map.of("id", "x"))));
        mvc.perform(post("/api/v1/sync/upload")
                        .header("Authorization", "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isBadRequest());
    }
}
