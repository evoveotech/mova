#!/usr/bin/env bash
# One-time per-clone setup: point git at the versioned hooks in .githooks/ so
# the pre-push gate (Tools/check.sh) runs on every `git push`.
#
#   Tools/install-hooks.sh          install (set core.hooksPath)
#   Tools/install-hooks.sh --check  verify only
#
# Every contributor should run this once after cloning. The hooks live in the
# repo, so updates to .githooks/ reach everyone on the next pull.

set -eu
cd "$(dirname "$0")/.."

want=".githooks"
have="$(git config --local core.hooksPath || true)"

if [ "${1:-}" = "--check" ]; then
    [ "$have" = "$want" ] && { echo "hooks installed (core.hooksPath=$have)"; exit 0; }
    echo "hooks NOT installed — run Tools/install-hooks.sh"
    exit 1
fi

git config --local core.hooksPath "$want"
chmod +x .githooks/pre-push
echo "Installed: core.hooksPath=$want — pre-push now runs Tools/check.sh."
echo "Try it:    Tools/check.sh --quick"
