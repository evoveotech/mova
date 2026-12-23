package com.mova.server.profile.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.mova.server.profile.dto.ProfileDocument;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Strict validation of an inbound {@code PUT /api/v1/profile} body into a
 * canonical {@link ProfileDocument}. Every violation throws
 * {@link IllegalArgumentException}, which {@code GlobalExceptionHandler}
 * maps to 400.
 *
 * <p>Enforces the spec §3.2 contract: only the three known top-level keys;
 * {@code fields} may contain only the eight known fields; {@code sex} ∈
 * male/female/nonbinary; {@code dateOfBirth} is an ISO {@code YYYY-MM-DD}
 * calendar date; numeric bounds include the native metric and imperial pickers.
 * The manual steps coefficient is finite and non-negative; its slider scales
 * with the fitted coefficient. {@code hrZoneThresholds}
 * is empty or exactly 5 integers in [30, 250]; {@code fieldTimestamps} keys
 * are known fields with non-negative epoch-ms values; {@code updatedAt} is a
 * non-negative long.
 */
public final class ProfileDocumentValidator {

    private static final Set<String> TOP_LEVEL_KEYS =
            Set.of("fields", "fieldTimestamps", "updatedAt");
    private static final Set<String> SEXES = Set.of("male", "female", "nonbinary");
    private static final Pattern DOB_SHAPE = Pattern.compile("\\d{4}-\\d{2}-\\d{2}");

    private ProfileDocumentValidator() {}

    public static ProfileDocument validate(JsonNode body) {
        if (body == null || !body.isObject()) {
            throw new IllegalArgumentException("profile document must be a JSON object");
        }
        body.fieldNames().forEachRemaining(key -> {
            if (!TOP_LEVEL_KEYS.contains(key)) {
                throw new IllegalArgumentException("unknown profile document key: '" + key + "'");
            }
        });

        JsonNode fieldsNode = body.get("fields");
        if (fieldsNode == null || !fieldsNode.isObject()) {
            throw new IllegalArgumentException("profile document requires a 'fields' object");
        }
        Map<String, Object> fields = new LinkedHashMap<>();
        fieldsNode.fields().forEachRemaining(e ->
                fields.put(e.getKey(), validateField(e.getKey(), e.getValue())));

        Map<String, Long> fieldTimestamps = new LinkedHashMap<>();
        JsonNode tsNode = body.get("fieldTimestamps");
        if (tsNode != null) {
            if (!tsNode.isObject()) {
                throw new IllegalArgumentException("'fieldTimestamps' must be an object");
            }
            tsNode.fields().forEachRemaining(e -> {
                if (!ProfileMerger.KNOWN_FIELDS.contains(e.getKey())) {
                    throw new IllegalArgumentException(
                            "unknown fieldTimestamps key: '" + e.getKey() + "'");
                }
                fieldTimestamps.put(e.getKey(),
                        nonNegativeLong(e.getValue(), "fieldTimestamps." + e.getKey()));
            });
        }

        long updatedAt = 0L;
        JsonNode updatedAtNode = body.get("updatedAt");
        if (updatedAtNode != null) {
            updatedAt = nonNegativeLong(updatedAtNode, "updatedAt");
        }

        return new ProfileDocument(fields, fieldTimestamps, updatedAt);
    }

    private static Object validateField(String name, JsonNode v) {
        if (!ProfileMerger.KNOWN_FIELDS.contains(name)) {
            throw new IllegalArgumentException("unknown profile field: '" + name + "'");
        }
        if (v == null || v.isNull()) {
            throw new IllegalArgumentException("profile field '" + name + "' must not be null");
        }
        return switch (name) {
            case "dateOfBirth" -> validateDateOfBirth(v);
            case "sex" -> validateSex(v);
            case "dayCycleMode" -> {
                if (!v.isTextual() || !Set.of("sleep_onset", "midnight").contains(v.textValue())) {
                    throw new IllegalArgumentException("unsupported dayCycleMode");
                }
                yield v.textValue();
            }
            case "weightKg" -> numeric(v, name, 29.93, 250);  // 66 lb lower picker stop
            case "heightCm" -> numeric(v, name, 47 * 2.54, 91 * 2.54);
            case "waistCm" -> numeric(v, name, 0, 200);
            case "hrMaxOverride" -> numeric(v, name, 0, 230);
            case "stepsManualCoefficient" -> numeric(v, name, 0, Double.MAX_VALUE);
            case "hrZoneThresholds" -> validateZoneThresholds(v);
            default -> throw new IllegalArgumentException("unknown profile field: '" + name + "'");
        };
    }

    private static String validateDateOfBirth(JsonNode v) {
        if (!v.isTextual()) {
            throw new IllegalArgumentException("dateOfBirth must be an ISO 'YYYY-MM-DD' string");
        }
        String s = v.asText();
        if (!DOB_SHAPE.matcher(s).matches()) {
            throw new IllegalArgumentException("dateOfBirth must match 'YYYY-MM-DD', got: '" + s + "'");
        }
        try {
            LocalDate.parse(s); // rejects impossible dates like 1990-02-30
        } catch (Exception e) {
            throw new IllegalArgumentException("dateOfBirth is not a valid calendar date: '" + s + "'");
        }
        return s;
    }

    private static String validateSex(JsonNode v) {
        if (!v.isTextual() || !SEXES.contains(v.asText())) {
            throw new IllegalArgumentException("sex must be one of " + SEXES);
        }
        return v.asText();
    }

    /** Keeps the client's numeric type (int stays int, double stays double). */
    private static Number numeric(JsonNode v, String name, double min, double max) {
        if (!v.isNumber()) {
            throw new IllegalArgumentException(name + " must be a number");
        }
        double d = v.doubleValue();
        if (!Double.isFinite(d) || d < min || d > max) {
            throw new IllegalArgumentException(
                    name + " out of range [" + min + ", " + max + "]: " + d);
        }
        return v.numberValue();
    }

    private static List<Integer> validateZoneThresholds(JsonNode v) {
        if (!v.isArray()) {
            throw new IllegalArgumentException("hrZoneThresholds must be an array");
        }
        if (v.size() != 0 && v.size() != 5) {
            throw new IllegalArgumentException(
                    "hrZoneThresholds must have 0 or 5 entries, got " + v.size());
        }
        List<Integer> out = new ArrayList<>(v.size());
        for (JsonNode e : v) {
            if (!e.isIntegralNumber() || !e.canConvertToInt() || e.intValue() < 30 || e.intValue() > 250) {
                throw new IllegalArgumentException(
                        "hrZoneThresholds entries must be integers in [30, 250]");
            }
            out.add(e.intValue());
        }
        return out;
    }

    private static long nonNegativeLong(JsonNode v, String name) {
        if (v == null || !v.isIntegralNumber() || !v.canConvertToLong() || v.longValue() < 0) {
            throw new IllegalArgumentException(name + " must be a non-negative integer (epoch ms)");
        }
        return v.longValue();
    }
}
