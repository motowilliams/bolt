---
title: Decisions
nav_order: 7
has_children: true
permalink: /adr/
---

# Decision log

Architecture decision records (ADRs) for Bolt. Each record captures one decision: the context, what was decided, and the consequences. Newer records can supersede older ones, but old records stay so the reasoning is never lost.

Records are numbered in the order their decisions landed on `main`. The date on each record is that landing date, taken from git history, with the commit or pull request that introduced it. Most of these decisions were first written down in `architecture.md`, `PRD.md`, `IMPLEMENTATION.md`, or the changelog, and the records carry that original rationale.

| # | Decision | Status | Landed | Commit / PR |
|:--|:---------|:-------|:-------|:------------|
| [0001](0001-local-first-execution.md) | Local-first: same commands locally and in CI | Accepted | 2025-10-17 | `318fb66` |
| [0002](0002-zero-dependency-orchestration.md) | Zero-dependency orchestration | Accepted | 2025-10-17 | `300df27` |
| [0003](0003-namespace-aware-dependencies.md) | Namespace-aware dependency resolution | Accepted | 2026-01-06 | `55d1d2b` |
| [0004](0004-no-automatic-build-caching.md) | No automatic build caching | Accepted | 2026-01-12 | #90 |
| [0005](0005-sequential-task-execution.md) | Sequential task execution | Accepted | 2026-01-12 | #90 |
| [0006](0006-no-task-arguments-via-cli.md) | No task argument passing via the CLI | Accepted | 2026-01-12 | #90, #93 |
| [0007](0007-discover-tasks-by-filename.md) | Discover tasks by `Invoke-*.ps1` filename | Accepted | 2026-01-27 | #108 |

## When to add a record

Add a record only for a decision that meets all three:
- it is about how Bolt itself behaves or is built (not the documentation site or its hosting),
- it is hard to reverse or affects users or contributors, and
- someone could plausibly undo it by accident.

Features, renames, and bug fixes belong in the changelog and the usage guide, not here. Not every change needs a record.

## How to add one

Copy the newest record, take the next number, and fill in Status, Date, Context, Decision, and Consequences. Add **Alternatives** (what else was considered, or what to do instead) whenever there are real ones, and a **Do not reintroduce** line when the decision exists to stop something from coming back. Add a row to the table above.

If a decision is replaced, set the old record's status to `Superseded by NNNN` instead of editing its text. If a proposal is turned down, record it with status `Rejected` so it is not proposed again.
