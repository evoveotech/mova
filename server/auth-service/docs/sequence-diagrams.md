# Sequence Diagrams

## Login Flow

```
Client          AuthController       AuthService          UserRepository       JwtTokenProvider      RefreshTokenRepo      AuditService
  │                  │                    │                    │                    │                    │                    │
  │ POST /login      │                    │                    │                    │                    │                    │
  │ {email,password} │                    │                    │                    │                    │                    │
  │─────────────────►│                    │                    │                    │                    │                    │
  │                  │ login(req)         │                    │                    │                    │                    │
  │                  │───────────────────►│                    │                    │                    │                    │
  │                  │                    │ rateLimiter.check  │                    │                    │                    │
  │                  │                    │──────┐             │                    │                    │                    │
  │                  │                    │◄─────┘             │                    │                    │                    │
  │                  │                    │ findByEmail        │                    │                    │                    │
  │                  │                    │───────────────────►│                    │                    │                    │
  │                  │                    │◄───────────────────│                    │                    │                    │
  │                  │                    │                    │                    │                    │                    │
  │                  │                    │ check status (not DISABLED/LOCKED)        │                    │                    │
  │                  │                    │ passwordEncoder.matches()                │                    │                    │
  │                  │                    │                    │                    │                    │                    │
  │                  │                    │ [success] get roles                    │                    │                    │
  │                  │                    │ generateAccessToken │                    │                    │                    │
  │                  │                    │──────────────────────────────────────►│                    │                    │
  │                  │                    │◄──────────────────────────────────────│                    │                    │
  │                  │                    │ generateRefreshToken                    │                    │                    │
  │                  │                    │──────────────────────────────────────►│                    │                    │
  │                  │                    │◄──────────────────────────────────────│                    │                    │
  │                  │                    │ hash + save refresh token               │                    │                    │
  │                  │                    │──────────────────────────────────────────────────────────►│                    │
  │                  │                    │◄──────────────────────────────────────────────────────────│                    │
  │                  │                    │ audit LOGIN                                                                              │
  │                  │                    │──────────────────────────────────────────────────────────────────────────────────────►│
  │                  │                    │                    │                    │                    │                    │
  │                  │ 200 OK             │                    │                    │                    │                    │
  │ {accessToken,    │◄───────────────────│                    │                    │                    │                    │
  │  refreshToken,   │                    │                    │                    │                    │                    │
  │  expTime}        │                    │                    │                    │                    │                    │
  │◄─────────────────│                    │                    │                    │                    │                    │
```

## Refresh Token Flow (with rotation + reuse detection)

```
Client          AuthController       AuthService          JwtTokenProvider      RefreshTokenRepo      AuditService
  │                  │                    │                    │                    │                    │
  │ POST /refresh    │                    │                    │                    │                    │
  │ {refreshToken}   │                    │                    │                    │                    │
  │─────────────────►│                    │                    │                    │                    │
  │                  │ refresh(req)       │                    │                    │                    │
  │                  │───────────────────►│                    │                    │                    │
  │                  │                    │ validate JWT       │                    │                    │
  │                  │                    │──────────────────►│                    │                    │
  │                  │                    │◄──────────────────│                    │                    │
  │                  │                    │                    │                    │                    │
  │                  │                    │ hash token, find ACTIVE token            │                    │
  │                  │                    │──────────────────────────────────────►│                    │
  │                  │                    │◄──────────────────────────────────────│                    │
  │                  │                    │                    │                    │                    │
  │                  │                    │ [token is REVOKED] → REUSE DETECTED     │                    │
  │                  │                    │ revoke ALL active tokens for user       │                    │
  │                  │                    │──────────────────────────────────────►│                    │
  │                  │                    │ audit TOKEN_REUSE_DETECTED              │                    │
  │                  │                    │──────────────────────────────────────────────────────────►│
  │                  │                    │ throw RefreshTokenReuseException        │                    │
  │                  │ 403 Forbidden      │                    │                    │                    │
  │◄─────────────────│                    │                    │                    │                    │
  │                  │                    │                    │                    │                    │
  │                  │                    │ [token is ACTIVE & valid]               │                    │
  │                  │                    │ revoke old token, set revokedAt         │                    │
  │                  │                    │ generate new access + refresh tokens    │                    │
  │                  │                    │ save new refresh token                  │                    │
  │                  │                    │ update old token.replacedBy             │                    │
  │                  │                    │ audit TOKEN_REFRESHED                   │                    │
  │                  │ 200 OK             │                    │                    │                    │
  │ {new access,     │◄───────────────────│                    │                    │                    │
  │  new refresh}    │                    │                    │                    │                    │
  │◄─────────────────│                    │                    │                    │                    │
```

## Logout Flow

```
Client          AuthController       AuthService          RefreshTokenRepo      AuditService
  │                  │                    │                    │                    │
  │ POST /logout     │                    │                    │                    │
  │ Bearer: <token>  │                    │                    │                    │
  │ {refreshToken}   │                    │                    │                    │
  │─────────────────►│                    │                    │                    │
  │                  │ logout(req)        │                    │                    │
  │                  │───────────────────►│                    │                    │
  │                  │                    │ hash token, find ACTIVE                 │                    │
  │                  │                    │──────────────────►│                    │                    │
  │                  │                    │◄──────────────────│                    │                    │
  │                  │                    │ set status=REVOKED, revokedAt=now()     │                    │
  │                  │                    │──────────────────►│                    │                    │
  │                  │                    │ audit LOGOUT       │                    │                    │
  │                  │                    │──────────────────────────────────────►│
  │                  │ 204 No Content     │                    │                    │
  │◄─────────────────│                    │                    │                    │
```
