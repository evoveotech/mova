package com.mova.server.sync.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Min;
import java.util.List;

/**
 * Wire DTOs for the E2E ciphertext channel (spec 010). All binary fields
 * (salt, wrapped DEK, blind keys, row ciphertext) cross as base64 strings —
 * the server never decrypts or inspects them.
 */
public final class E2eDtos {
    private E2eDtos() {}

    public record E2eBundleRequest(
            @NotBlank String salt,          // base64, 16 bytes
            @NotBlank String wrappedDek,    // base64, nonce||ct||tag
            @Min(1000) int iterations,
            @Min(1) int keyVersion
    ) {}

    public record E2eBundleResponse(
            String salt,
            String wrappedDek,
            int iterations,
            int keyVersion,
            long updatedAt                  // epoch millis
    ) {}

    /** One encrypted row: {@code k} = base64 blind key, {@code d} = base64
     *  nonce||ciphertext||tag. */
    public record E2eRow(@NotBlank String k, @NotBlank String d) {}

    public record E2eUploadRequest(
            @NotBlank String table,
            @NotEmpty List<E2eRow> rows
    ) {}

    public record E2eUploadResponse(String table, int inserted) {}

    /** Same cursor semantics as {@link SyncPullResponse}: {@code upTo} is the
     *  next `since` (asc) or the next `before` (desc); `hasMore` signals a
     *  truncated page. */
    public record E2ePullResponse(
            String table,
            long since,
            long upTo,
            List<E2eRow> rows,
            boolean hasMore
    ) {}

    public record E2eTableStatus(String table, long lastUpdatedAt, long count) {}

    public record E2eStatusResponse(@NotNull List<E2eTableStatus> tables) {}
}
