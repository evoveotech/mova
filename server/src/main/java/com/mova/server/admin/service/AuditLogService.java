package com.mova.server.admin.service;

import com.mova.server.admin.entity.AuditLogEntry;
import com.mova.server.admin.repository.AuditLogRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.Map;
import java.util.UUID;

@Service
@RequiredArgsConstructor
public class AuditLogService {

    private final AuditLogRepository auditRepo;

    /**
     * Log an admin action asynchronously (does not block the request).
     * Uses a new transaction so the audit entry is persisted even if the
     * calling transaction rolls back.
     */
    @Async
    @Transactional(propagation = org.springframework.transaction.annotation.Propagation.REQUIRES_NEW)
    public void logAdminAction(UUID adminId, String adminEmail, String action,
                               String targetType, String targetId,
                               Map<String, Object> metadata,
                               String ipAddress, String userAgent) {
        AuditLogEntry entry = AuditLogEntry.builder()
                .actorType("ADMIN")
                .actorId(adminId)
                .actorEmail(adminEmail)
                .action(action)
                .targetType(targetType)
                .targetId(targetId)
                .metadata(metadata != null ? metadata : Map.of())
                .ipAddress(ipAddress)
                .userAgent(userAgent)
                .createdAt(Instant.now())
                .build();
        auditRepo.save(entry);
    }

    /**
     * Synchronous log for critical actions where we must confirm the log
     * is written before returning to the caller (e.g. user deletion).
     */
    @Transactional(propagation = org.springframework.transaction.annotation.Propagation.REQUIRES_NEW)
    public void logAdminActionSync(UUID adminId, String adminEmail, String action,
                                   String targetType, String targetId,
                                   Map<String, Object> metadata,
                                   String ipAddress, String userAgent) {
        AuditLogEntry entry = AuditLogEntry.builder()
                .actorType("ADMIN")
                .actorId(adminId)
                .actorEmail(adminEmail)
                .action(action)
                .targetType(targetType)
                .targetId(targetId)
                .metadata(metadata != null ? metadata : Map.of())
                .ipAddress(ipAddress)
                .userAgent(userAgent)
                .createdAt(Instant.now())
                .build();
        auditRepo.save(entry);
    }

    public Page<AuditLogEntry> getAuditLog(Pageable pageable) {
        return auditRepo.findAllByOrderByCreatedAtDesc(pageable);
    }

    public Page<AuditLogEntry> getAuditLogByActor(UUID adminId, Pageable pageable) {
        return auditRepo.findByActorIdOrderByCreatedAtDesc(adminId, pageable);
    }

    public Page<AuditLogEntry> getAuditLogByAction(String action, Pageable pageable) {
        return auditRepo.findByActionOrderByCreatedAtDesc(action, pageable);
    }

    public Page<AuditLogEntry> getAuditLogByTarget(String targetType, String targetId, Pageable pageable) {
        return auditRepo.findByTargetTypeAndTargetIdOrderByCreatedAtDesc(targetType, targetId, pageable);
    }
}
