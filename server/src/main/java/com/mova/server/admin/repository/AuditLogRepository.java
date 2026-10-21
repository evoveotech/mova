package com.mova.server.admin.repository;

import com.mova.server.admin.entity.AuditLogEntry;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.UUID;

public interface AuditLogRepository extends JpaRepository<AuditLogEntry, Long> {
    Page<AuditLogEntry> findAllByOrderByCreatedAtDesc(Pageable pageable);
    Page<AuditLogEntry> findByActorIdOrderByCreatedAtDesc(UUID actorId, Pageable pageable);
    Page<AuditLogEntry> findByActionOrderByCreatedAtDesc(String action, Pageable pageable);
    Page<AuditLogEntry> findByTargetTypeAndTargetIdOrderByCreatedAtDesc(String targetType, String targetId, Pageable pageable);
}
