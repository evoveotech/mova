#!/usr/bin/env python3
"""Devin CLI/Desktop PreToolUse -> app-store-compliance-guard adapter.

Devin's hook payload names the shell tool "exec", which the upstream guard's
parser does not recognize (it knows Bash/shell/run_shell_command/...). This shim
re-emits the command in the Windsurf/Cascade payload shape the guard already
understands and propagates the guard's exit code: 2 blocks the command.

Hook wiring: .devin/hooks.v1.json (project) and the "hooks" key in
%APPDATA%/devin/config.json (user-level, all projects).

Never blocks on infrastructure failure: a missing playbook or interpreter lets
the command through, matching the guard's own default policy.
"""
import json
import os
import shutil
import subprocess
import sys

GUARD = os.path.expanduser("~/.codeium/windsurf/hooks/app-store-compliance-guard.sh")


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
    if not os.path.isfile(GUARD):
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
            [bash, GUARD.replace(os.sep, "/")],
            input=payload.encode(),
            timeout=180,
        )
    except Exception:
        return 0
    return r.returncode


if __name__ == "__main__":
    sys.exit(main())
