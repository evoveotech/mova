package com.noop.server.config;

import com.noop.server.admin.service.AdminAuthService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.ApplicationRunner;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.scheduling.annotation.EnableAsync;

@Configuration
@EnableAsync
@RequiredArgsConstructor
@Slf4j
public class AdminBootstrapRunner {

    @Bean
    public ApplicationRunner bootstrapAdmin(
            @Value("${noop.admin.bootstrap-email:}") String email,
            @Value("${noop.admin.bootstrap-password:}") String password,
            @Value("${noop.admin.bootstrap-name:Super Admin}") String displayName,
            AdminAuthService adminAuthService) {
        return args -> {
            if (email != null && !email.isEmpty() && password != null && !password.isEmpty()) {
                try {
                    adminAuthService.bootstrapSuperAdmin(email, password, displayName);
                    log.info("Bootstrap: ensured super-admin account exists for {}", email);
                } catch (Exception e) {
                    log.error("Bootstrap: failed to create super-admin: {}", e.getMessage());
                }
            }
        };
    }
}
