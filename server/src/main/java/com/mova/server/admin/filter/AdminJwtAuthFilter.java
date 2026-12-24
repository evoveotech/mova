package com.mova.server.admin.filter;

import com.mova.server.admin.service.AdminJwtService;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.RequiredArgsConstructor;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.List;
import java.util.UUID;

/**
 * Validates admin JWT tokens on /api/v1/admin/** endpoints (except /admin/auth/login).
 * Sets the adminId as principal and roles as authorities in the SecurityContext.
 * If no valid admin JWT is present on a protected admin endpoint, the request
 * reaches the controller layer with no authentication, and Spring Security's
 * authorizeHttpRequests returns 401.
 */
@Component
@RequiredArgsConstructor
public class AdminJwtAuthFilter extends OncePerRequestFilter {

    private final AdminJwtService adminJwtService;

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        String path = request.getRequestURI();

        // Only process admin endpoints (but not the login endpoint, which is public)
        if (path.startsWith("/api/v1/admin/") && !path.equals("/api/v1/admin/auth/login")) {
            String header = request.getHeader("Authorization");
            if (header != null && header.startsWith("Bearer ")) {
                String token = header.substring(7);
                try {
                    if (adminJwtService.isAdminToken(token)) {
                        UUID adminId = adminJwtService.extractAdminId(token);
                        List<String> roles = adminJwtService.extractRoles(token);
                        List<SimpleGrantedAuthority> authorities = roles.stream()
                                .map(r -> new SimpleGrantedAuthority("ROLE_" + r))
                                .toList();
                        var auth = new UsernamePasswordAuthenticationToken(adminId, null, authorities);
                        SecurityContextHolder.getContext().setAuthentication(auth);
                    }
                } catch (Exception e) {
                    response.setStatus(HttpServletResponse.SC_UNAUTHORIZED);
                    response.setContentType("application/json");
                    response.getWriter().write("{\"error\":\"Invalid or expired admin token\"}");
                    return;
                }
            }
        }
        filterChain.doFilter(request, response);
    }
}
