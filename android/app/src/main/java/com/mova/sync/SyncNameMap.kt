package com.mova.sync

/**
 * Name translation between the server's snake_case table/column names
 * (`hr_sample`, `device_id`, `start_ts`) and the on-device camelCase schema
 * (`hrSample`, `deviceId`, `startTs`). Byte-for-byte mirror of iOS
 * `SyncNameMap` — keep the two in sync.
 */
object SyncNameMap {

    fun wireTable(mobileTable: String): String = camelToSnake(mobileTable)
    fun mobileTable(wireTable: String): String = snakeToCamel(wireTable)

    /** "deviceId" → "device_id", "rrMs" → "rr_ms", "ts" → "ts".
     * Handles digit runs Apple's schema uses ("v18AuxSample" → "v18_aux_sample",
     * "aux1Raw" → "aux1_raw") and acronym runs ("URLValue" → "url_value"). */
    fun camelToSnake(name: String): String {
        val out = StringBuilder(name.length + 4)
        for (i in name.indices) {
            val c = name[i]
            if (c.isUpperCase()) {
                val prevIsLowerOrDigit = i > 0 && (name[i - 1].isLowerCase() || name[i - 1].isDigit())
                val acronymTail = i > 0 && name[i - 1].isUpperCase() &&
                    i + 1 < name.length && name[i + 1].isLowerCase()
                if (prevIsLowerOrDigit || acronymTail) out.append('_')
                out.append(c.lowercaseChar())
            } else {
                out.append(c)
            }
        }
        return out.toString()
    }

    /** "device_id" → "deviceId", "v18_aux_sample" → "v18AuxSample". */
    fun snakeToCamel(name: String): String {
        val out = StringBuilder(name.length)
        var capitalizeNext = false
        for (c in name) {
            when {
                c == '_' -> capitalizeNext = true
                capitalizeNext -> { out.append(c.uppercaseChar()); capitalizeNext = false }
                else -> out.append(c)
            }
        }
        return out.toString()
    }

    /** Server-managed columns the client must never write or expect on pull:
     * identity comes from the JWT, `server_updated_at` drives the highwater,
     * `synced` is a server bookkeeping flag (absent on-device). */
    private val serverManagedColumns = setOf("user_id", "server_updated_at")

    /** Converts a local row (camelCase keys) into the wire shape (snake_case).
     * BYTEA columns cross the wire base64 — the server decodes to byte[] and
     * envelope-encrypts before storage (`java.util.Base64`, JVM-testable). */
    fun toWireRow(row: Map<String, Any?>): Map<String, Any?> =
        row.entries
            .mapNotNull { (k, v) ->
                val wire = camelToSnake(k)
                if (wire in serverManagedColumns) null
                else wire to (if (v is ByteArray) java.util.Base64.getEncoder().encodeToString(v) else v)
            }
            .toMap()

    /** Converts a pulled row (snake_case keys) into local shape (camelCase). */
    fun toLocalRow(row: Map<String, Any?>): Map<String, Any?> =
        row.entries
            .filter { it.key !in serverManagedColumns }
            .associate { snakeToCamel(it.key) to it.value }
}
