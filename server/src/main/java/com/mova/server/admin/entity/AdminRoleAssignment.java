package com.mova.server.admin.entity;

import jakarta.persistence.*;
import lombok.*;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "admin_role_assignment")
@Getter @Setter
@NoArgsConstructor @AllArgsConstructor
@Builder
public class AdminRoleAssignment {

    @Id
    @GeneratedValue
    private UUID id;

    @Column(name = "admin_id", nullable = false)
    private UUID adminId;

    @Column(name = "role_name", nullable = false)
    private String roleName;

    @Column(name = "granted_by")
    private UUID grantedBy;

    @Column(name = "granted_at", updatable = false)
    private Instant grantedAt;

    @PrePersist
    void prePersist() {
        grantedAt = Instant.now();
    }
}
