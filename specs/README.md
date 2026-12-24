# specs/ — numbered feature specifications

One file per feature: `NNN-short-name.md`, numbered in dependency order (`001` first).
Copy [`000-template.md`](000-template.md) for a new spec. A spec is a **contract**, not a
design essay: every functional requirement (`FR-NN`) and acceptance criterion (`AC-NN`)
carries a stable ID so implementation, tests, and review can point at exactly one clause.

Lifecycle (the full loop is in [`docs/DEVELOPMENT.md`](../docs/DEVELOPMENT.md)):

1. Draft the spec from [`docs/ROADMAP.md`](../docs/ROADMAP.md) and the relevant proposal /
   design doc. Record dependencies and scope; ask before deciding product-level questions.
2. Implement it on `devin/<NNN>-<short-name>` branched from `main` (or the noted integration
   base), one feature at a time.
3. Verify per the spec's own test + manual-validation sections; record evidence in
   [`docs/PROGRESS.md`](../docs/PROGRESS.md`).
4. Review the actual diff against the spec and the repo contracts in `AGENTS.md` /
   `docs/CONTRIBUTING.md`; mark the feature accepted in PROGRESS.md only with evidence.

Hard rules that bind every spec: the cross-platform **parity contract** (byte-identical
stored values, oracle-tested), the **BLE safety contract** (no destructive commands),
the **design-system tokens only** rule, and the **offline / account-optional** scope
limits in [`docs/SCOPE.md`](../docs/SCOPE.md).
