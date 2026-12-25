#!/usr/bin/env bash
# MOVA's local-first verification gate: the same checks CI runs, executed where
# the code is written, before a push ever leaves the machine. Shift-left by
# design — failures are caught at authoring time, not at merge time.
#
# What runs mirrors the workflow path filters: the cheap unfiltered gates
# always run (they read product source, so scoping them to their own paths
# would recreate the #1691/#1671 red-main traps their headers document), and
# the heavy gates run only when the diff touches what they cover.
#
# Usage:
#   Tools/check.sh              diff-scoped gate vs the merge-base with origin/main
#   Tools/check.sh --quick      only the always-on, seconds-fast gates
#   Tools/check.sh --all        every gate this machine can run, regardless of diff
#   Tools/check.sh --skip app,server   drop named legs (comma-separated)
#   Tools/check.sh --base REF   diff against REF instead of origin/main
#
# Exit 0 = every leg that ran passed. Legs the machine cannot run (e.g. the
# macOS app build on Linux) report SKIP; make them fatal with MOVA_CHECK_STRICT=1.
# Bypass for emergencies only: git push --no-verify.

set -u
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# Under `git push`, git exports GIT_* (GIT_DIR, GIT_INDEX_FILE, GIT_WORK_TREE,
# object/quarantine paths) into the hook environment — and this script is that
# hook's child. Any leg or test that shells out to `git` in a SCRATCH dir
# (e.g. the parity-governance fixtures' `git init`/`git commit` in temp dirs)
# would then silently operate on THIS repository: init marked .git bare, and
# "base"/"candidate"/"upstream" fixture commits landed on main twice. Scrub
# every GIT_* var so the only repo git ever sees is the one cwd resolves.
for _v in $(env | sed -n 's/^\(GIT_[A-Z_]*\)=.*/\1/p'); do unset "$_v"; done
unset _v

# ---------- args ----------
MODE=changed
SKIPS=""
BASE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --all)      MODE=all ;;
        --quick)    MODE=quick ;;
        --changed)  MODE=changed ;;
        --skip)     SKIPS="$SKIPS,$2"; shift ;;
        --base)     BASE="$2"; shift ;;
        -h|--help)  sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "check.sh: unknown flag '$1' (see --help)"; exit 2 ;;
    esac
    shift
done

skipped() { case ",$SKIPS," in *",$1,"*) return 0;; *) return 1;; esac; }
have()    { command -v "$1" >/dev/null 2>&1; }

# ---------- base + changed paths ----------
if [ -z "$BASE" ]; then
    if git rev-parse --verify --quiet origin/main >/dev/null; then
        BASE="$(git merge-base HEAD origin/main)"
        I18N_BASE="origin/main"
    elif git rev-parse --verify --quiet HEAD~1 >/dev/null; then
        BASE="HEAD~1"; I18N_BASE="HEAD~1"
    else
        BASE="HEAD"; I18N_BASE="HEAD"
    fi
else
    I18N_BASE="$BASE"
fi

if [ "$MODE" = changed ]; then
    # Committed + staged + unstaged + untracked paths vs the merge-base.
    CHANGED="$( { git diff --name-only "$BASE"; git ls-files --others --exclude-standard; } | sort -u )"
else
    CHANGED=""
fi
touched() { [ "$MODE" = all ] || printf '%s\n' "$CHANGED" | grep -qE "$1"; }

# ---------- gate bookkeeping ----------
RESULTS=""
LEG_START=0
begin()  { LEG_START=$SECONDS; printf '\n\033[1m== %s ==\033[0m\n' "$1"; }
pass()   { RESULTS="$RESULTS\nPASS  $1 (${2:-$((SECONDS-LEG_START))}s)"; }
fail()   { RESULTS="$RESULTS\nFAIL  $1"; FAILED=1; }
skip()   { RESULTS="$RESULTS\nSKIP  $1 — $2"; [ "${MOVA_CHECK_STRICT:-0}" = 1 ] && FAILED=1; }
FAILED=0

# run_floor <suite-label> <minimum> <unittest args...>
# Mirrors the CI floors: `unittest` exits 0 having discovered NOTHING, so the
# count check is what stops a silent zero-test green.
run_floor() {
    label="$1"; floor="$2"; shift 2
    out="$({ "$@"; } 2>&1)"; rc=$?
    if [ "$rc" -ne 0 ]; then
        # Full output on failure — the failing-test list is the diagnosis.
        printf '%s\n' "$out"
        echo "::error::$label failed"; return 1
    fi
    printf '%s\n' "$out" | tail -8
    ran="$(printf '%s\n' "$out" | grep -oE 'Ran [0-9]+ test' | grep -oE '[0-9]+' | head -1)"
    if [ "${ran:-0}" -lt "$floor" ]; then
        echo "::error::expected at least $floor $label tests, collected ${ran:-0} — discovery is broken, not the suite"
        return 1
    fi
    echo "collected $ran $label tests (floor $floor)"
}

# =====================================================================
# ALWAYS-ON GATES — the unfiltered workflows. Seconds, pure python3+git.
# =====================================================================

if ! skipped source-hygiene; then
    begin "source-hygiene (doc comments + protocol doc checks)"
    if python3 Tools/doc_comment_lint.py \
        && python3 docs/protocol-examples/validate_examples.py \
        && python3 docs/protocol-examples/check_source_references.py; then
        pass source-hygiene
    else fail source-hygiene; fi
fi

if ! skipped i18n; then
    begin "i18n-coverage (regression gate vs $I18N_BASE)"
    if python3 Tools/i18n_audit.py --ci "$I18N_BASE"; then
        pass i18n-coverage
    else fail i18n-coverage; fi
fi

if ! skipped tools-python; then
    begin "tools-python (linux-capture + core Tools suites)"
    ok=1
    (cd Tools/linux-capture && run_floor "linux-capture" 200 \
        python3 -m unittest discover -p "test_*.py" -v) || ok=0
    (cd Tools && {
        mods=""; for f in test_*.py; do mods="$mods ${f%.py}"; done
        # shellcheck disable=SC2086
        run_floor "core Tools" 114 python3 -m unittest -v $mods; }) || ok=0
    (cd Tools && run_floor "parity-acceptance" 36 \
        python3 -m unittest -v tests.test_parity_governance_acceptance) || ok=0
    (cd Tools && run_floor "rr-contract" 2 \
        python3 -m unittest -v tests.test_rr_legacy_preservation_contract) || ok=0
    [ "$ok" = 1 ] && pass tools-python || fail tools-python
fi

if [ "$MODE" = quick ]; then
    printf '\n%b\n' "$(printf '%s' "$RESULTS" | sed '/^$/d')"
    [ "$FAILED" = 0 ] && echo "QUICK GATE: all always-on checks passed." || { echo "QUICK GATE: FAILED"; exit 1; }
    exit 0
fi

# =====================================================================
# DIFF-SCOPED GATES — mirror each workflow's path filter.
# =====================================================================

# ---- swift-packages.yml ----
if ! skipped swift && touched '^(Packages/|Tools/(SleepBench|SleepPSG|Backfill)/|android/app/src/test/resources/|Strand/Liquid/LiquidCore\.swift|\.github/workflows/swift-packages\.yml)'; then
    begin "swift-packages (build + test)"
    if ! have swift; then skip swift "no swift toolchain"; else
        PKGS="WhoopProtocol OuraProtocol PolarProtocol WhoopStore StrandAnalytics StrandImport StrandDesign MovaLocalAccess"
        if [ "$(uname)" != Darwin ]; then
            # GRDB-linked and SwiftUI packages need the snapshot-enabled SQLite
            # (docs/BUILD.md) or macOS. The pure ones build anywhere.
            PKGS="WhoopProtocol OuraProtocol PolarProtocol StrandAnalytics"
            echo "non-macOS host: GRDB/SwiftUI packages skipped (WhoopStore, StrandImport, StrandDesign, MovaLocalAccess)"
        fi
        ok=1
        for p in $PKGS; do
            echo "-- Packages/$p"
            (cd "Packages/$p" && swift build && swift test) || { ok=0; break; }
        done
        if [ "$ok" = 1 ] && [ "$(uname)" = Darwin ]; then
            for t in SleepBench SleepPSG Backfill; do
                echo "-- Tools/$t"
                (cd "Tools/$t" && swift build && { [ -d Tests ] && swift test || true; }) || { ok=0; break; }
            done
        fi
        [ "$ok" = 1 ] && pass swift-packages || fail swift-packages
    fi
fi

# ---- android.yml (dispatch-only in CI; here it is diff-scoped) ----
if ! skipped android && touched '^android/'; then
    begin "android (assembleFullDebug + testFullDebugUnitTest)"
    if ! have java || [ ! -f android/gradlew ]; then
        skip android "no JDK/Gradle wrapper"
    elif [ -z "${ANDROID_HOME:-}" ] && [ ! -f android/local.properties ]; then
        skip android "no Android SDK (set ANDROID_HOME or android/local.properties)"
    else
        (cd android && ./gradlew assembleFullDebug testFullDebugUnitTest) \
            && pass android || fail android
    fi
fi

# ---- app-build.yml (disabled in CI — this leg is the ONLY coverage) ----
if ! skipped app && touched '^(Strand/|StrandiOS/|StrandiOSShared/|StrandiOSWidgets/|MOVAWatch|project\.yml|Config/|\.github/workflows/app-build\.yml)'; then
    begin "app-build (xcodegen + Strand build & StrandTests)"
    if [ "$(uname)" != Darwin ] || ! have xcodebuild; then
        skip app "app targets need Xcode on macOS — nothing else compiles them"
    else
        xcodegen generate \
            && xcodebuild -project Strand.xcodeproj -scheme Strand \
                -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test \
            && pass app-build || fail app-build
    fi
fi

# ---- parity-governance.yml ----
if ! skipped parity && touched '^(Tools/issue_ref\.py|Tools/parity_.*\.(py|json)|Tools/tests/|\.github/workflows/parity-governance\.yml)'; then
    begin "parity-governance (scanner test suite)"
    (cd Tools && run_floor "parity-governance" 103 \
        python3 -m unittest discover -s tests -p "test_*.py" -v) \
        && pass parity-governance || fail parity-governance
fi

# ---- compliance-guard.yml ----
if ! skipped compliance && touched '^(android/|Strand/|StrandiOS/|StrandiOSShared/|StrandiOSWidgets/|MOVAWatch|Packages/|project\.yml|Tools/compliance-check\.sh|\.github/workflows/compliance-guard\.yml)'; then
    begin "compliance-guard (app-store playbook, enforce)"
    bash Tools/compliance-check.sh --enforce && pass compliance-guard || fail compliance-guard
fi

# ---- server.yml ----
if ! skipped server && touched '^(server/|\.github/workflows/server\.yml|\.github/workflows/deploy-oracle\.yml)'; then
    begin "server (mvn verify against ephemeral Postgres 16)"
    if ! have mvn; then skip server "no maven"; elif ! have docker; then
        skip server "no docker for the test Postgres"
    else
        PG=mova-check-pg-$$
        docker rm -f "$PG" >/dev/null 2>&1
        if docker run -d --name "$PG" -e POSTGRES_DB=mova -e POSTGRES_USER=mova \
            -e POSTGRES_PASSWORD=mova -p 15432:5432 postgres:16 >/dev/null; then
            for _ in $(seq 1 30); do
                docker exec "$PG" pg_isready -U mova -d mova >/dev/null 2>&1 && break; sleep 1
            done
            (cd server && env \
                JWT_SECRET=ci-test-secret-key-at-least-256-bits-long-for-HS256 \
                ADMIN_BOOTSTRAP_EMAIL=ci-admin@mova.test \
                ADMIN_BOOTSTRAP_PASSWORD=ci-bootstrap-password-not-real \
                MOVA_ENCRYPTION_MASTER_KEY=ci-test-master-key-for-envelope-encryption \
                TEST_DB_URL=jdbc:postgresql://localhost:15432/mova \
                TEST_DB_USERNAME=mova TEST_DB_PASSWORD=mova \
                mvn -B verify); rc=$?
            docker rm -f "$PG" >/dev/null 2>&1
            [ "$rc" = 0 ] && pass server || fail server
        else
            echo "::error::could not start ephemeral postgres:16 container"
            fail server
        fi
    fi
fi

# Advisory: the tools-python Windows leg (legacy console encodings) can only
# run on Windows; it stays a CI/on-demand check and is noted, not gated.
if touched '^Tools/linux-capture/'; then
    echo
    echo "note: Tools/linux-capture changed — the legacy-Windows-encoding leg"
    echo "      (tools-python-windows.yml) has no local equivalent."
fi

# ---------- summary ----------
printf '\n\033[1m======== check.sh summary ========\033[0m\n%b\n' "$(printf '%s' "$RESULTS" | sed '/^$/d')"
if [ "$FAILED" = 0 ]; then
    echo "ALL GATES PASSED — safe to push."
else
    echo "GATE FAILED — fix the red leg(s) before pushing (or re-run with --skip <leg> only if the leg genuinely cannot run on this machine)."
    exit 1
fi
