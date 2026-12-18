#!/usr/bin/env bash
# App-store-compliance gate for MOVA builds (iOS, macOS, Android).
#
# Wraps the guard script from the app-store-compliance playbook
# (https://github.com/mjmirza/app-store-compliance) so every build can run the
# same pre-submission scan that blocks store uploads.
#
# Playbook location, checked in order:
#   1. $APP_STORE_COMPLIANCE_HOME
#   2. ~/repositories/app-store-compliance   (default clone location)
#   3. <repo>/../app-store-compliance        (sibling checkout)
# Install once with:
#   git clone https://github.com/mjmirza/app-store-compliance ~/repositories/app-store-compliance
#
# Modes:
#   default (advisory)  findings print, build continues.
#   strict              findings exit non-zero and fail the build. Auto-enabled
#                       when Xcode's CONFIGURATION=Release or when
#                       MOVA_COMPLIANCE_STRICT=1 is set (Gradle release wiring
#                       and the CI gate pass it).
#   APP_STORE_GUARD_OK=1   upstream override: criticals print, exit stays 0.
#
# A missing playbook is a skip, never a failure — clones and CI machines
# without it build normally.

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

GUARD=""
for d in \
    "${APP_STORE_COMPLIANCE_HOME:-}" \
    "$HOME/repositories/app-store-compliance" \
    "$ROOT/../app-store-compliance"
do
    if [ -n "$d" ] && [ -f "$d/agent-os/hooks/app-store-compliance-guard.sh" ]; then
        GUARD="$d/agent-os/hooks/app-store-compliance-guard.sh"
        break
    fi
done

if [ -z "$GUARD" ]; then
    echo "compliance-check: app-store-compliance playbook not found, skipping."
    echo "compliance-check: install with  git clone https://github.com/mjmirza/app-store-compliance ~/repositories/app-store-compliance"
    exit 0
fi

STRICT="${MOVA_COMPLIANCE_STRICT:-0}"
[ "${CONFIGURATION:-}" = "Release" ] && STRICT=1
[ "${1:-}" = "--enforce" ] && STRICT=1

bash "$GUARD" "$ROOT"
rc=$?

if [ "$rc" -ne 0 ] && [ "$STRICT" != "1" ]; then
    echo "compliance-check: findings are advisory for this build (Release builds and MOVA_COMPLIANCE_STRICT=1 enforce)."
    exit 0
fi
exit "$rc"
