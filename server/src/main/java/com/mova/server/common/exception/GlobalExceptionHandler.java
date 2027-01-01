package com.mova.server.common.exception;

import com.mova.server.sync.registry.TableValidator;
import com.mova.server.sync.service.BackupService;
import com.mova.server.sync.service.QuotaService.QuotaExceededException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

import java.util.List;
import java.util.Map;

@RestControllerAdvice
public class GlobalExceptionHandler {

    @ExceptionHandler(UnauthorizedException.class)
    public ResponseEntity<Map<String, String>> handleUnauthorized(UnauthorizedException e) {
        return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(Map.of("error", e.getMessage()));
    }

    @ExceptionHandler(io.jsonwebtoken.JwtException.class)
    public ResponseEntity<Map<String, String>> handleJwtException(io.jsonwebtoken.JwtException e) {
        // Malformed/expired JWT presented to an auth endpoint (e.g. /auth/refresh
        // with an out-of-date token) — surfaces as 401 so the client re-authenticates.
        return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(Map.of("error", "Invalid token"));
    }

    @ExceptionHandler(IllegalArgumentException.class)
    public ResponseEntity<Map<String, String>> handleBadRequest(IllegalArgumentException e) {
        return ResponseEntity.badRequest().body(Map.of("error", e.getMessage()));
    }

    @ExceptionHandler(IllegalStateException.class)
    public ResponseEntity<Map<String, String>> handleConflict(IllegalStateException e) {
        return ResponseEntity.status(HttpStatus.CONFLICT).body(Map.of("error", e.getMessage()));
    }

    @ExceptionHandler(TableValidator.ValidationException.class)
    public ResponseEntity<Map<String, Object>> handleValidationException(TableValidator.ValidationException e) {
        return ResponseEntity.badRequest().body(Map.of(
                "error", "VALIDATION_ERROR",
                "message", e.getMessage(),
                "details", e.getErrors()
        ));
    }

    @ExceptionHandler(QuotaExceededException.class)
    public ResponseEntity<Map<String, String>> handleQuotaExceeded(QuotaExceededException e) {
        return ResponseEntity.status(HttpStatus.PAYLOAD_TOO_LARGE).body(Map.of(
                "error", "QUOTA_EXCEEDED",
                "message", e.getMessage()
        ));
    }

    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ResponseEntity<Map<String, Object>> handleValidationErrors(MethodArgumentNotValidException e) {
        List<Map<String, String>> fieldErrors = e.getBindingResult().getFieldErrors().stream()
                .map(fe -> Map.of("field", fe.getField(), "message", fe.getDefaultMessage() != null ? fe.getDefaultMessage() : "invalid"))
                .toList();
        return ResponseEntity.badRequest().body(Map.of(
                "error", "VALIDATION_ERROR",
                "message", "Request validation failed",
                "fields", fieldErrors
        ));
    }

    // == Server backup slot (spec 038) ==

    @ExceptionHandler(BackupService.ShaMismatchException.class)
    public ResponseEntity<Map<String, String>> handleShaMismatch(BackupService.ShaMismatchException e) {
        return ResponseEntity.unprocessableEntity().body(Map.of(
                "error", "SHA_MISMATCH",
                "message", e.getMessage()));
    }

    @ExceptionHandler(BackupService.BackupTooLargeException.class)
    public ResponseEntity<Map<String, String>> handleBackupTooLarge(BackupService.BackupTooLargeException e) {
        return ResponseEntity.status(HttpStatus.PAYLOAD_TOO_LARGE).body(Map.of(
                "error", "BACKUP_TOO_LARGE",
                "message", e.getMessage()));
    }

    @ExceptionHandler(BackupService.NoBackupException.class)
    public ResponseEntity<Map<String, String>> handleNoBackup(BackupService.NoBackupException e) {
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(Map.of(
                "error", "NO_BACKUP",
                "message", e.getMessage()));
    }

    @ExceptionHandler(com.mova.server.share.service.ShareService.ShareNotFoundException.class)
    public ResponseEntity<Map<String, String>> handleShareNotFound(
            com.mova.server.share.service.ShareService.ShareNotFoundException e) {
        return ResponseEntity.status(HttpStatus.NOT_FOUND).body(Map.of(
                "error", "NO_SUCH_SHARE",
                "message", e.getMessage()));
    }

    @ExceptionHandler(com.mova.server.share.service.ShareService.ShareGoneException.class)
    public ResponseEntity<Map<String, String>> handleShareGone(
            com.mova.server.share.service.ShareService.ShareGoneException e) {
        return ResponseEntity.status(HttpStatus.GONE).body(Map.of(
                "error", "SHARE_GONE",
                "message", e.getMessage()));
    }
}
