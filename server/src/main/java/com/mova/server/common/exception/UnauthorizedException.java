package com.noop.server.common.exception;

/**
 * Authentication failure that must surface as HTTP 401 (not 400). Used for
 * invalid credentials, expired/revoked/reused refresh tokens, and malformed
 * JWTs. Per docs/SYNC_PROTOCOL.md §1.2 a 401 triggers a single client-side
 * refresh, and a second 401 forces re-authentication — so these failures must
 * not come back as 400 (which the client treats as a fatal request error).
 */
public class UnauthorizedException extends RuntimeException {
    public UnauthorizedException(String message) {
        super(message);
    }
}
