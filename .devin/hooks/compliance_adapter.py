#!/usr/bin/env python3
"""Devin CLI/Desktop PreToolUse -> app-store-compliance-guard adapter.

Devin's hook payload names the shell tool "exec", which the upstream guard's
parser does not recognize (it knows Bash/shell/run_shell_command/...). This shim
re-emits the command in the Windsurf/Cascade payload shape the guard already
understands and propagates the guard's exit code: 2 blocks the command.

Playbook location, same search order as Tools/compliance-check.sh:
  1. $APP_STORE_COMPLIANCE_HOME
  2. ~/repositories/app-store-compliance   (default clone location)
  3. <repo>/../app-store-compliance        (sibling checkout)
  4. <repo>/.devin/app-store-compliance    (vendored copy, if present)
  5. ~/.codeium/windsurf/hooks/app-store-compliance-guard.sh (legacy)

Install once with:
  git clone https://github.com/mjmirza/app-store-compliance ~/repositories/app-store-compliance

Waivers: <repo>/compliance-waivers.txt lists pattern ids that must not block a
submit — one id per line, "#" comments, matching the evoveotech fork's format.
Waived findings still print in the report, tagged [WAIVED]. The guard exits 2
only when an unwaived critical finding stands. The fork implements this
natively; this adapter applies the same rule as a fallback when the resolved
playbook is plain upstream.

Never blocks on infrastructure failure: a missing playbook or interpreter lets
the command through, matching the guard's own default policy.
"""
import json
import os
import re
import shutil
import subprocess
import sys

# A full scan of this repo takes ~3 minutes; keep headroom under the 300s hook
# budget in hooks.v1.json. A timeout warns and lets the command through (the
# build-time and CI gates still enforce), matching the guard's own default.
HOOK_TIMEOUT = 285

FINDING_RE = re.compile(r"^\s*\[(CRITICAL|HIGH|MEDIUM|WAIVED)\]\s+([A-Z0-9][A-Z0-9._-]*)")
FILE_RE = re.compile(r"^\s*file\.\s+(\S+)")


def project_root():
    return os.environ.get("DEVIN_PROJECT_DIR") or os.getcwd()


def find_guard(root):
    """Resolve the playbook guard script, same order as Tools/compliance-check.sh."""
    candidates = [
        os.environ.get("APP_STORE_COMPLIANCE_HOME"),
        os.path.expanduser("~/repositories/app-store-compliance"),
        os.path.join(root, "..", "app-store-compliance"),
        os.path.join(root, ".devin", "app-store-compliance"),
    ]
    for d in candidates:
        if not d:
            continue
        p = os.path.join(d, "agent-os", "hooks", "app-store-compliance-guard.sh")
        if os.path.isfile(p):
            return p
    legacy = os.path.expanduser("~/.codeium/windsurf/hooks/app-store-compliance-guard.sh")
    return legacy if os.path.isfile(legacy) else ""


def load_waivers(root):
    """Return waiver ids from compliance-waivers.txt, same format as the fork:
    strip "#" comments, the whole remaining line is one id."""
    ids = set()
    path = os.path.join(root, "compliance-waivers.txt")
    try:
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                fid = line.split("#", 1)[0].strip()
                if fid:
                    ids.add(fid)
    except OSError:
        pass
    return ids


def parse_findings(text):
    """Group report lines into findings: [(severity, id, [file-lines])]."""
    findings = []
    for line in text.splitlines():
        m = FINDING_RE.match(line)
        if m:
            findings.append([m.group(1), m.group(2), []])
            continue
        f = FILE_RE.match(line)
        if f and findings:
            findings[-1][2].append(f.group(1))
    return findings


def apply_waivers(text, ids):
    """Downgrade [CRITICAL] -> [WAIVED] where waived. Returns (report, unwaived_criticals)."""
    findings = parse_findings(text)
    unwaived = [fid for sev, fid, _ in findings if sev == "CRITICAL" and fid not in ids]
    if not unwaived:
        return text.replace("[CRITICAL]", "[WAIVED] "), []
    return text, unwaived


def git_bash():
    for var in ("ProgramFiles", "ProgramFiles(x86)"):
        base = os.environ.get(var)
        if not base:
            continue
        for sub in ("bin", os.path.join("usr", "bin")):
            p = os.path.join(base, "Git", sub, "bash.exe")
            if os.path.isfile(p):
                return p
    return shutil.which("bash")


def main():
    raw = sys.stdin.buffer.read()
    try:
        data = json.loads(raw.decode("utf-8-sig") or "{}")
    except Exception:
        return 0
    ti = data.get("tool_input") if isinstance(data, dict) else None
    cmd = ti.get("command") if isinstance(ti, dict) else None
    if not isinstance(cmd, str) or not cmd.strip():
        return 0

    root = project_root()
    guard = find_guard(root)
    if not guard:
        return 0
    bash = git_bash()
    if not bash:
        return 0

    payload = json.dumps(
        {
            "agent_action_name": "pre_run_command",
            "tool_info": {"command_line": cmd, "cwd": os.getcwd()},
        }
    )
    try:
        r = subprocess.run(
            [bash, guard.replace(os.sep, "/")],
            input=payload.encode(),
            capture_output=True,
            timeout=HOOK_TIMEOUT,
        )
    except subprocess.TimeoutExpired:
        sys.stderr.write(
            "compliance_adapter: compliance scan did not finish within %ds; "
            "submit allowed unscanned. Run `bash Tools/compliance-check.sh` for the full report.\n"
            % HOOK_TIMEOUT
        )
        return 0
    except Exception:
        return 0

    report = (r.stdout + r.stderr).decode("utf-8", "replace")
    if r.returncode != 2:
        sys.stderr.write(report)
        return r.returncode

    report, unwaived = apply_waivers(report, load_waivers(root))
    sys.stderr.write(report)
    if not unwaived:
        sys.stderr.write(
            "\ncompliance-waivers.txt: every critical finding above is waived "
            "(see the file for the reasons). Submit allowed.\n"
        )
        return 0
    sys.stderr.write(
        "\ncompliance-waivers.txt: unwaived critical finding(s): %s\n"
        % ", ".join(sorted(set(unwaived)))
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
