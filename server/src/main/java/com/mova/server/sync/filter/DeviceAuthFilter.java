package com.mova.server.sync.filter;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;

/**
 * Device-scoping filter for sync endpoints. The hosted-backend sync model is
 * user-authenticated (the {@code JwtAuthFilter} establishes the user id); a
 * client MAY send an {@code X-Device-Id} header so the server can scope a
 * request to a single strap. This filter is a pass-through that records the
 * header as a request attribute for downstream scoping — it does not replace
 * user authentication. Per-user row-level isolation is enforced in
 * {@code SyncService} via the authenticated user id.
 */
@Component
public class DeviceAuthFilter extends OncePerRequestFilter {

    public static final String DEVICE_ID_ATTR = "mova.device-id";
    public static final String SOURCE_ID_ATTR = "mova.source-id";

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        String deviceId = request.getHeader("X-Device-Id");
        if (deviceId != null && !deviceId.isBlank()) {
            request.setAttribute(DEVICE_ID_ATTR, deviceId);
        }
        // Spec §2: the client MAY send its per-install sourceId as X-Source-Id
        // for diagnostics. It is not part of any primary key — record-only.
        String sourceId = request.getHeader("X-Source-Id");
        if (sourceId != null && !sourceId.isBlank()) {
            request.setAttribute(SOURCE_ID_ATTR, sourceId);
        }
        filterChain.doFilter(request, response);
    }
}
