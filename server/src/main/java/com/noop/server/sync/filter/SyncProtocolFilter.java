package com.noop.server.sync.filter;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.List;
import java.util.Set;

/**
 * Sync-protocol contract gate for {@code /api/v1/sync/**} (docs/SYNC_PROTOCOL.md).
 *
 * <ul>
 *   <li><b>Version negotiation (§9):</b> clients send {@code NOOP-Sync-Version: 1.0}
 *       on every sync request. The MOVA-branded iOS fork sends the same value under
 *       {@code MOVA-Sync-Version}; both header names are honoured. A request that
 *       presents a version the server does not support fails {@code 406} before any
 *       health data is read. A request with no version header is allowed through
 *       (backward compatibility — version negotiation is only enforced when the
 *       client opts into it).</li>
 *   <li><b>Upload size cap (§3):</b> an upload request is at most 4 MiB of decoded
 *       JSON. Enforced via {@code Content-Length}; requests without a declared
 *       length are bounded only by the 5,000-row cap in {@code SyncService}.</li>
 * </ul>
 */
@Component
public class SyncProtocolFilter extends OncePerRequestFilter {

    public static final String SYNC_VERSION_HEADER = "NOOP-Sync-Version";
    public static final String MOVA_VERSION_HEADER = "MOVA-Sync-Version";

    @Value("${noop.sync.supported-versions:1.0}")
    private List<String> supportedVersions;

    @Value("${noop.sync.max-upload-bytes:4194304}")
    private long maxUploadBytes;

    @Override
    protected boolean shouldNotFilter(HttpServletRequest request) {
        String path = request.getRequestURI();
        return path == null || !path.startsWith("/api/v1/sync/");
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        // Version negotiation: reject an explicitly-unsupported protocol version.
        String version = request.getHeader(SYNC_VERSION_HEADER);
        if (version == null) {
            version = request.getHeader(MOVA_VERSION_HEADER);
        }
        if (version != null && !supportedVersions.contains(version.trim())) {
            response.setStatus(HttpServletResponse.SC_NOT_ACCEPTABLE);
            response.setContentType(MediaType.APPLICATION_JSON_VALUE);
            response.getWriter().write(
                    "{\"error\":\"UNSUPPORTED_SYNC_VERSION\",\"supported\":"
                            + toJsonArray(supportedVersions) + "}");
            return;
        }

        // Upload body-size cap (spec §3: 4 MiB decoded JSON).
        if ("POST".equalsIgnoreCase(request.getMethod())
                && request.getRequestURI().endsWith("/sync/upload")) {
            long contentLength = request.getContentLengthLong();
            if (contentLength > maxUploadBytes) {
                response.setStatus(HttpServletResponse.SC_BAD_REQUEST);
                response.setContentType(MediaType.APPLICATION_JSON_VALUE);
                response.getWriter().write(
                        "{\"error\":\"PAYLOAD_TOO_LARGE\",\"message\":\"Upload exceeds "
                                + maxUploadBytes + " bytes\"}");
                return;
            }
        }

        filterChain.doFilter(request, response);
    }

    private static String toJsonArray(List<String> values) {
        StringBuilder sb = new StringBuilder("[");
        for (int i = 0; i < values.size(); i++) {
            if (i > 0) sb.append(',');
            sb.append('"').append(values.get(i)).append('"');
        }
        return sb.append(']').toString();
    }
}
