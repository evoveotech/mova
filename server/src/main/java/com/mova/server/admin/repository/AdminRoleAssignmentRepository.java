package com.noop.server.admin.repository;

import com.noop.server.admin.entity.AdminRoleAssignment;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import java.util.List;
import java.util.UUID;

public interface AdminRoleAssignmentRepository extends JpaRepository<AdminRoleAssignment, UUID> {

    @Query("SELECT r.roleName FROM AdminRoleAssignment r WHERE r.adminId = :adminId")
    List<String> findRoleNamesByAdminId(UUID adminId);

    List<AdminRoleAssignment> findByAdminId(UUID adminId);
}
