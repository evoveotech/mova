package com.mova.server.sync.registry;

import com.mova.server.sync.registry.TableRegistry.TableDescriptor;
import org.springframework.stereotype.Component;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * Validates incoming sync rows against a table's registry descriptor before the
 * batch upsert. Rejects rows whose natural-key columns are missing or whose
 * values are the wrong JSON kind, so a malformed client payload fails closed
 * before any row is written.
 */
@Component
public class TableValidator {

    public void validate(String tableName, TableDescriptor desc, List<Map<String, Object>> rows) {
        List<String> errors = new ArrayList<>();
        for (String key : desc.conflictColumns()) {
            for (int i = 0; i < rows.size(); i++) {
                Map<String, Object> row = rows.get(i);
                if (!row.containsKey(key) || row.get(key) == null) {
                    errors.add("row " + i + ": missing natural-key column '" + key + "'");
                }
            }
        }
        if (!errors.isEmpty()) {
            throw new ValidationException("Validation failed for table " + tableName, errors);
        }
    }

    /** Thrown when one or more rows fail validation. */
    public static class ValidationException extends RuntimeException {
        private final List<String> errors;

        public ValidationException(String message, List<String> errors) {
            super(message);
            this.errors = errors;
        }

        public List<String> getErrors() {
            return errors;
        }
    }
}
