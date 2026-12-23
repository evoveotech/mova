package com.mova.server.profile.service;

import com.mova.server.profile.dto.ProfileDocument;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Pure per-field last-write-wins merge for the unified profile document
 * (docs/proposals/unified-profile-sync.md §3.3 — identical rule on Java,
 * Swift and Kotlin; the §5.1 matrix is the parity contract):
 *
 * <pre>
 *   remoteTs &gt; localTs → take remote value + remoteTs
 *   else                → keep local  value + localTs   (ties keep local)
 * </pre>
 *
 * An absent <em>value</em> means the side never had the field: a remote value
 * always fills a field the local side never set (row 5 — required for
 * first-device bootstrap, where a client PUTs fields with no timestamps and
 * the store is empty), and an absent remote value never erases a local one
 * (row 6). From the server's perspective "local" is the stored document and
 * "remote" the incoming PUT body.
 *
 * <p>Arrays and strings merge as whole-field values, never element-wise
 * (row 9: a remote empty array is a real value that wins on a newer
 * timestamp). The returned {@code fieldTimestamps} carry the winning side's
 * timestamp per present field; {@code updatedAt} is their max (0 when the
 * document has no fields).
 *
 * <p>No Spring dependencies — the §5.1 matrix unit test runs this standalone.
 */
public final class ProfileMerger {

    /** The eight syncable profile fields, in canonical document order. */
    public static final List<String> KNOWN_FIELDS = List.of(
            "dateOfBirth", "sex", "weightKg", "heightCm", "waistCm",
            "hrMaxOverride", "hrZoneThresholds", "stepsManualCoefficient", "dayCycleMode");

    private ProfileMerger() {}

    /**
     * Merges {@code remote} into {@code local} per field. {@code local} may be
     * null (no stored document); {@code remote} is a validated document.
     */
    public static ProfileDocument merge(ProfileDocument local, ProfileDocument remote) {
        Map<String, Object> fields = new LinkedHashMap<>();
        Map<String, Long> timestamps = new LinkedHashMap<>();
        for (String field : KNOWN_FIELDS) {
            boolean localHas = local != null && local.fields() != null
                    && local.fields().containsKey(field);
            boolean remoteHas = remote != null && remote.fields() != null
                    && remote.fields().containsKey(field);
            if (!remoteHas) {
                // Remote never had the field — local keeps whatever it has.
                if (localHas) {
                    fields.put(field, local.fields().get(field));
                    timestamps.put(field, tsOf(local, field));
                }
                continue;
            }
            long localTs = tsOf(local, field);
            long remoteTs = tsOf(remote, field);
            if (!localHas || remoteTs > localTs) {
                fields.put(field, remote.fields().get(field));
                timestamps.put(field, remoteTs);
            } else {
                fields.put(field, local.fields().get(field));
                timestamps.put(field, localTs);
            }
        }
        long updatedAt = timestamps.values().stream()
                .mapToLong(Long::longValue).max().orElse(0L);
        return new ProfileDocument(fields, timestamps, updatedAt);
    }

    private static long tsOf(ProfileDocument doc, String field) {
        if (doc == null || doc.fieldTimestamps() == null) return 0L;
        return doc.fieldTimestamps().getOrDefault(field, 0L);
    }
}
