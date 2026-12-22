package com.mova.server.profile;

import com.mova.server.profile.dto.ProfileDocument;
import com.mova.server.profile.service.ProfileMerger;
import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;

/**
 * The §5.1 fixed merge case matrix from
 * {@code docs/proposals/unified-profile-sync.md} — the parity contract shared
 * with the Swift and Kotlin implementations. From the server's perspective
 * "local" is the stored document and "remote" the incoming PUT body.
 * {@code weightKg} is the worked example; all eight fields share the rule.
 */
class ProfileMergerTest {

    private static ProfileDocument doc(Map<String, Object> fields, Map<String, Long> ts) {
        return new ProfileDocument(fields, ts,
                ts.values().stream().mapToLong(Long::longValue).max().orElse(0L));
    }

    // == §5.1 rows 1–4: both sides present — timestamps decide ==

    @Test
    void row1_remoteNewer_wins() {
        var m = ProfileMerger.merge(
                doc(Map.of("weightKg", 70.0), Map.of("weightKg", 100L)),
                doc(Map.of("weightKg", 75.0), Map.of("weightKg", 200L)));
        assertEquals(75.0, m.fields().get("weightKg"));
        assertEquals(200L, m.fieldTimestamps().get("weightKg"));
    }

    @Test
    void row2_localNewer_wins() {
        var m = ProfileMerger.merge(
                doc(Map.of("weightKg", 70.0), Map.of("weightKg", 200L)),
                doc(Map.of("weightKg", 75.0), Map.of("weightKg", 100L)));
        assertEquals(70.0, m.fields().get("weightKg"));
        assertEquals(200L, m.fieldTimestamps().get("weightKg"));
    }

    @Test
    void row3_tie_keepsLocal() {
        var m = ProfileMerger.merge(
                doc(Map.of("weightKg", 70.0), Map.of("weightKg", 150L)),
                doc(Map.of("weightKg", 75.0), Map.of("weightKg", 150L)));
        assertEquals(70.0, m.fields().get("weightKg"));
        assertEquals(150L, m.fieldTimestamps().get("weightKg"));
    }

    @Test
    void row4_bothUntimestamped_keepsLocal() {
        var m = ProfileMerger.merge(
                doc(Map.of("weightKg", 70.0), Map.of()),
                doc(Map.of("weightKg", 75.0), Map.of()));
        assertEquals(70.0, m.fields().get("weightKg"));
        assertEquals(0L, m.fieldTimestamps().get("weightKg"));
    }

    // == §5.1 rows 5–7: absent values ==

    @Test
    void row5_remoteFillsFieldLocalNeverHad() {
        var m = ProfileMerger.merge(
                doc(Map.of(), Map.of()),
                doc(Map.of("weightKg", 75.0), Map.of("weightKg", 200L)));
        assertEquals(75.0, m.fields().get("weightKg"));
        assertEquals(200L, m.fieldTimestamps().get("weightKg"));
    }

    @Test
    void row6_remoteAbsent_keepsLocal() {
        var m = ProfileMerger.merge(
                doc(Map.of("weightKg", 70.0), Map.of("weightKg", 100L)),
                doc(Map.of(), Map.of()));
        assertEquals(70.0, m.fields().get("weightKg"));
        assertEquals(100L, m.fieldTimestamps().get("weightKg"));
    }

    @Test
    void row7_bothAbsent_staysAbsent() {
        var m = ProfileMerger.merge(
                doc(Map.of(), Map.of()),
                doc(Map.of(), Map.of()));
        assertFalse(m.fields().containsKey("weightKg"));
        assertTrue(m.fields().isEmpty());
    }

    // == §5.1 rows 8–9: values never decide; arrays merge whole-field ==

    @Test
    void row8_timestampsDecide_neverTheValue() {
        var m = ProfileMerger.merge(
                doc(Map.of("dateOfBirth", "1990-05-12"), Map.of("dateOfBirth", 100L)),
                doc(Map.of("dateOfBirth", "1985-01-01"), Map.of("dateOfBirth", 50L)));
        assertEquals("1990-05-12", m.fields().get("dateOfBirth"));
        assertEquals(100L, m.fieldTimestamps().get("dateOfBirth"));
    }

    @Test
    void row9_emptyArrayIsARealValue_wholeFieldWin() {
        var m = ProfileMerger.merge(
                doc(Map.of("hrZoneThresholds", List.of(180, 170, 160, 150, 140)),
                        Map.of("hrZoneThresholds", 100L)),
                doc(Map.of("hrZoneThresholds", List.of()),
                        Map.of("hrZoneThresholds", 200L)));
        assertEquals(List.of(), m.fields().get("hrZoneThresholds"));
        assertEquals(200L, m.fieldTimestamps().get("hrZoneThresholds"));
    }

    // == Semantics around the matrix ==

    @Test
    void updatedAt_isMaxOfMergedFieldTimestamps() {
        var m = ProfileMerger.merge(
                doc(Map.of("weightKg", 70.0, "sex", "male"),
                        Map.of("weightKg", 100L, "sex", 400L)),
                doc(Map.of("weightKg", 75.0), Map.of("weightKg", 300L)));
        assertEquals(75.0, m.fields().get("weightKg"));   // remote 300 > 100
        assertEquals("male", m.fields().get("sex"));      // remote absent → local keeps
        assertEquals(400L, m.updatedAt());                // max(300, 400)
    }

    @Test
    void mergeIsPerField_staleRemoteDoesNotClobberUnrelatedNewerLocalFields() {
        // A stale remote document must not roll back unrelated newer fields —
        // the reason whole-document LWW is not used (spec §3.3).
        var local = doc(
                Map.of("weightKg", 80.0, "heightCm", 180.0, "sex", "female"),
                Map.of("weightKg", 900L, "heightCm", 900L, "sex", 900L));
        var remote = doc(
                Map.of("weightKg", 75.0, "waistCm", 90.0),
                Map.of("weightKg", 950L, "waistCm", 50L));
        var m = ProfileMerger.merge(local, remote);
        assertEquals(75.0, m.fields().get("weightKg"));   // remote newer
        assertEquals(180.0, m.fields().get("heightCm"));  // untouched local
        assertEquals("female", m.fields().get("sex"));    // untouched local
        assertEquals(90.0, m.fields().get("waistCm"));    // remote fills despite OLDER ts
        assertEquals(50L, m.fieldTimestamps().get("waistCm"));
        assertEquals(950L, m.updatedAt());
    }

    @Test
    void remoteUntimestampedValue_fillsAbsentLocal_firstDeviceBootstrap() {
        // A client PUTting fields with no fieldTimestamps on a fresh account
        // must still store them — absent local value means remote fills it.
        var m = ProfileMerger.merge(
                null,
                doc(Map.of("weightKg", 75.0), Map.of()));
        assertEquals(75.0, m.fields().get("weightKg"));
        assertEquals(0L, m.fieldTimestamps().get("weightKg"));
        assertEquals(0L, m.updatedAt());
    }

    @Test
    void nullLocal_remoteFillsAllPresentFields() {
        var remote = doc(
                Map.of("dateOfBirth", "1990-05-12", "sex", "male", "weightKg", 75.5),
                Map.of("dateOfBirth", 10L, "sex", 20L, "weightKg", 30L));
        var m = ProfileMerger.merge(null, remote);
        assertEquals(remote.fields(), m.fields());
        assertEquals(remote.fieldTimestamps(), m.fieldTimestamps());
        assertEquals(30L, m.updatedAt());
    }
}
