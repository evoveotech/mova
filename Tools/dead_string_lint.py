#!/usr/bin/env python3
r"""Catch string resources that nothing references.

A deleted call site leaves its string behind: the `Text("recovery_title")` is gone but
`recovery_title` still sits in the catalog, gets handed to translators, and ships in the
binary. The inverse mistake is worse — removing a key that IS still referenced breaks the
build — so unused strings never get cleaned by hand and the catalogs grow forever. (One
sweep of the Android catalog removed 211 of them.)

The check is dumb on purpose, because dumb is what survives an automated gate:

- Android: keys are the `name` attributes of `<string>`, `<plurals>` and `<string-array>`
  in `res/values/*.xml` (the unqualified dir is the definition; `values-XX/` are
  translations of those same keys). A key is used when `R.<kind>.<key>` or
  `@<kind>/<key>` appears in any Kotlin or XML file under `android/app/src` — tests
  included, because a string whose only reference is a test still breaks the suite if
  deleted.
- Apple: keys are the top-level entries of each `Localizable.xcstrings` catalog. A key
  is used when a Swift `"..."` literal in the app or package sources reduces to the same
  *skeleton*: Xcode's extractor turns `Text("Charge \\(x) of 100")` into the catalog key
  `Charge %lld of 100`, so both sides are normalized to `Charge ␀ of 100` — every
  `\(...)` interpolation in a literal and every printf-style specifier (`%@`, `%lld`,
  `%1$@`, `%.2f`, `%%` → `%`) in a key becomes one hole marker. That is exactly how
  SwiftUI/UIKit resolve `Text("key")`, `String(localized: "key")`,
  `NSLocalizedString("key")` and friends.

Known blind spots, and why they are acceptable: a key reached through a runtime-built
name (`Text("metric_\\(name)")`), a `String(format:)` indirection, or a `*+"`-style raw
literal reads as unused. Those are rare enough to grandfather in the baseline file
rather than teach the linter about string interpolation — and if a new one appears, the
failure message says to add it there.

Pre-existing dead keys are grandfathered in `Tools/dead_string_lint_baseline.txt` —
one `<catalog-path><TAB><key>` line per known-unused key, with the key escaped
(`\\n`, `\\t`) since a real key can span lines — so the gate starts green and
blocks only NEW dead strings. It ratchets DOWN: deleting a baselined key (or wiring it
back up) prints an IMPROVED line so the entry can be dropped. Do NOT add a new key to
the baseline to make the gate pass — either reference it, or delete it.

Usage:  python3 Tools/dead_string_lint.py
Exit 0 when no un-baselined key is unreferenced, 1 otherwise.
"""

from __future__ import annotations

import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

BASELINE = ROOT / "Tools/dead_string_lint_baseline.txt"

SKIP_PARTS = ("/.build/", "/build/", "/DerivedData/", "/.git/")

# Catalogs. The Android side keys off the unqualified `values/` directory only —
# `values-de/` and friends translate the same names, they do not define them.
ANDROID_VALUES = "android/app/src/main/res/values"
ANDROID_RESOURCE_KINDS = {"string": "string", "plurals": "plurals", "string-array": "array"}

# Reference corpora. Apple keys are resolved from Swift literals; Android keys from
# `R.<kind>.name` / `@<kind>/name` in Kotlin and any XML (layouts, manifests, values).
APPLE_SOURCE_GLOBS = ("Strand/**/*.swift", "StrandTests/**/*.swift", "StrandiOS/**/*.swift",
                      "StrandiOSShared/**/*.swift", "StrandiOSWidgets/**/*.swift",
                      "MOVAWatch/**/*.swift", "MOVAWatchComplications/**/*.swift",
                      "Packages/**/*.swift")
ANDROID_SOURCE_GLOBS = ("android/app/src/**/*.kt", "android/app/src/**/*.xml")

SWIFT_LITERAL = re.compile(r'"((?:[^"\\]|\\.)*)"')
SWIFT_MULTILINE = re.compile(r'"""(.*?)"""', re.DOTALL)
ANDROID_REF = re.compile(r'\bR\.(string|plurals|array)\.([A-Za-z_][A-Za-z0-9_]*)'
                         r'|@(string|plurals|array)/([A-Za-z_][A-Za-z0-9_]*)')

# What `"a\nb"` stores vs what the catalog key holds: the source keeps the escape,
# the key keeps the real character, so literals must be unescaped before comparing.
SWIFT_ESCAPES = {'n': '\n', 'r': '\r', 't': '\t', '0': '\0', '\\': '\\', '"': '"', "'": "'"}

# A printf-style conversion in an xcstrings key: %@, %lld, %1$@, %2$lld, %.2f, %5$.0f, …
# (`%%` is handled separately — it means a literal percent sign, not a hole.)
FMT_SPEC = re.compile(r'%(?:\d+\$)?[-+#0 ]*\d*(?:\.\d+)?(?:hh|ll|l|q|z|t|j)?[@diuoxXfFeEgGaAcCsSp]')

HOLE = "\x00"  # never occurs in real text; marks one interpolation/specifier slot


def skeletonize_key(key: str) -> str:
    """Normalize a catalog key: every format specifier becomes one hole, `%%` → `%`."""
    return FMT_SPEC.sub(HOLE, key.replace("%%", "%"))


def skeletonize_literal(lit: str) -> str:
    """Normalize a Swift literal: every `\\(…)` interpolation becomes one hole.

    Scans by hand rather than regex so `\\(` (an escaped backslash, not an
    interpolation) and nested parens inside `\\(…)` are handled correctly.
    """
    out: list[str] = []
    i, n = 0, len(lit)
    while i < n:
        if lit[i] == "\\" and i + 1 < n:
            if lit[i + 1] == "(":
                depth = 1
                i += 2
                while i < n and depth:
                    if lit[i] == "\\":
                        i += 1
                    elif lit[i] == "(":
                        depth += 1
                    elif lit[i] == ")":
                        depth -= 1
                    i += 1
                out.append(HOLE)
                continue
            if lit.startswith("\\u{", i):
                end = lit.find("}", i + 3)
                if end != -1:
                    try:
                        out.append(chr(int(lit[i + 3:end], 16)))
                        i = end + 1
                        continue
                    except ValueError:
                        pass
            esc = lit[i + 1]
            out.append(SWIFT_ESCAPES.get(esc, "\\" + esc))
            i += 2
            continue
        out.append(lit[i])
        i += 1
    return "".join(out)


def _iter_files(root: Path, globs: tuple[str, ...]) -> list[Path]:
    out: list[Path] = []
    for glob in globs:
        for path in sorted(root.glob(glob)):
            if any(p in path.as_posix() for p in SKIP_PARTS):
                continue
            out.append(path)
    return out


def android_catalog(root: Path) -> dict[str, str]:
    """name -> resource kind, for every string/plurals/string-array in res/values/."""
    out: dict[str, str] = {}
    values = root / ANDROID_VALUES
    if not values.is_dir():
        return out
    for path in sorted(values.glob("*.xml")):
        try:
            tree = ET.parse(path)
        except ET.ParseError:
            continue  # malformed XML is a build failure, not this tool's business
        for elem in tree.getroot():
            name = elem.attrib.get("name")
            kind = ANDROID_RESOURCE_KINDS.get(elem.tag)
            if name and kind:
                out[name] = kind
    return out


def apple_catalog(root: Path) -> dict[str, str]:
    """key -> catalog relpath, for every Localizable.xcstrings on disk."""
    out: dict[str, str] = {}
    for path in sorted(root.rglob("*.xcstrings")):
        if any(p in path.as_posix() for p in SKIP_PARTS):
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        rel = path.relative_to(root).as_posix()
        for key in data.get("strings", {}):
            out[key] = rel
    return out


def apple_literals(root: Path) -> set[str]:
    """Skeletons of every quoted string literal across the Apple source corpus."""
    out: set[str] = set()
    for path in _iter_files(root, APPLE_SOURCE_GLOBS):
        text = path.read_text(encoding="utf-8", errors="ignore")
        for lit in SWIFT_LITERAL.findall(text):
            out.add(skeletonize_literal(lit))
        for lit in SWIFT_MULTILINE.findall(text):
            # """ bodies start and end on their own lines. Xcode's extractor sometimes
            # keeps the framing newline in the catalog key and sometimes drops it —
            # index both skeletons rather than guess which habit the file has.
            out.add(skeletonize_literal(lit))
            out.add(skeletonize_literal(lit.strip("\n")))
    return out


def android_refs(root: Path) -> set[tuple[str, str]]:
    """Every (kind, name) pair referenced as R.<kind>.name or @<kind>/name."""
    out: set[tuple[str, str]] = set()
    for path in _iter_files(root, ANDROID_SOURCE_GLOBS):
        for match in ANDROID_REF.finditer(path.read_text(encoding="utf-8", errors="ignore")):
            kind, name = match.group(1) or match.group(3), match.group(2) or match.group(4)
            out.add((kind, name))
    return out


def escape_key(key: str) -> str:
    """One-line form of a catalog key for output and the baseline file."""
    return key.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t")


def unescape_key(text: str) -> str:
    out: list[str] = []
    i, n = 0, len(text)
    while i < n:
        if text[i] == "\\" and i + 1 < n:
            ch = text[i + 1]
            out.append({"n": "\n", "t": "\t", "\\": "\\"}.get(ch, "\\" + ch))
            i += 2
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def findings(root: Path) -> list[tuple[str, str]]:
    """(catalog relpath, key) for every catalog entry nothing references."""
    dead: list[tuple[str, str]] = []

    lit = apple_literals(root)
    for key, rel in apple_catalog(root).items():
        if skeletonize_key(key) not in lit:
            dead.append((rel, key))

    refs = android_refs(root)
    for name, kind in android_catalog(root).items():
        if (kind, name) not in refs:
            dead.append((f"{ANDROID_VALUES}/*.xml", name))

    return sorted(dead)


def read_baseline() -> set[tuple[str, str]]:
    """The set of (path, key) pairs grandfathered as known-unused.

    Lines are `<catalog-path><TAB><key>`; full-line `#` comments and blank lines are
    skipped (a key may itself contain `#`, so inline comments are not a thing here).
    Keys are stored ESCAPED (`\\n`, `\\t`, `\\\\`) because a real key can span lines.
    Key-level lines rather than per-file counts because a count can't say WHICH
    string is allowed to be dead, and "which" is the whole point of the review.
    """
    out: set[tuple[str, str]] = set()
    if not BASELINE.exists():
        return out
    for raw in BASELINE.read_text().splitlines():
        if not raw.strip() or raw.lstrip().startswith("#") or "\t" not in raw:
            continue
        path, key = raw.split("\t", 1)
        out.add((path.strip(), unescape_key(key.rstrip())))
    return out


def main() -> int:
    dead = findings(ROOT)
    baseline = read_baseline()

    regressions = [f"{rel}\t{escape_key(key)}" for rel, key in dead if (rel, key) not in baseline]
    improved = sorted(baseline.difference(dead))

    for rel, key in improved:
        print(f"IMPROVED {rel}: '{escape_key(key)}' is referenced or gone. Drop its line from {BASELINE.name}.")

    if regressions:
        print(f"\nFAIL {len(regressions)} unreferenced string(s) beyond the baseline:\n")
        for line in regressions:
            print(f"  {line}")
        print(
            "\nA string nobody references still gets translated, reviewed and shipped.\n"
            "Reference it, or delete the entry (and its translations). If it is reached\n"
            f"through a runtime-built name the linter cannot see, add it to {BASELINE.name}\n"
            "with a comment explaining where it is used — do not baseline a genuinely\n"
            "dead string to make this pass."
        )
        return 1

    total = len(dead)
    print(f"OK no NEW unreferenced strings ({total} baselined entr{'y' if total == 1 else 'ies'} remaining)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
