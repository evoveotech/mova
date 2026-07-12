package com.noop.server.admin.entity;

import jakarta.persistence.*;
import lombok.*;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;
import java.time.Instant;
import java.util.Map;
import java.util.UUID;

@Entity
@Table(name = "audit_log")
@Getter @Setter
@NoArgsConstructor @AllArgsConstructor
@Builder
public class AuditLogEntry {

    @Id
    @GeneratedValue(strategy = GenerationType.SEQUENCE, generator = "audit_log_seq_gen")
    @SequenceGenerator(name = "audit_log_seq_gen", sequenceName = "audit_log_id_seq", allocationSize = 1)
    private Long id;

    @Column(name = "actor_type", nullable = false)
    private String actorType;  // ADMIN, USER, SYSTEM

    @Column(name = "actor_id")
    private UUID actorId;

    @Column(name = "actor_email")
    private String actorEmail;

    @Column(nullable = false)
    private String action;  // e.g. user.suspend, user.delete, data.export

    @Column(name = "target_type")
    private String targetType;  // USER, ADMIN, TABLE, SYSTEM

    @Column(name = "target_id")
    private String targetId;

    @JdbcTypeCode(SqlTypes.JSON)
    @Column(columnDefinition = "jsonb", nullable = false)
    @Builder.Default
    private Map<String, Object> metadata = Map.of();

    @Column(name = "ip_address")
    private String ipAddress;

    @Column(name = "user_agent", columnDefinition = "text")
    private String userAgent;

    @Column(name = "created_at", updatable = false)
    private Instant createdAt;

    // No @PrePersist — createdAt is set in the builder/service to ensure it's
    // included in the INSERT, not a subsequent UPDATE (the audit_log trigger
    // blocks UPDATE and DELETE for tamper-evidence).
}
