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
| [0008](0008-readme-overview-docs-detail.md) | README is an overview, detail lives in `docs/` | Accepted | 2026-02-01 | #117 |
| [0009](0009-auto-import-shared-modules.md) | Auto-import shared modules | Accepted | 2026-12-03 | #127 |
| [0010](0010-default-settings-file-name.md) | Default settings file is `bolt.settings.json` | Accepted | 2026-12-03 | #128 |
| [0011](0011-publish-docs-on-github-pages.md) | Publish docs on GitHub Pages from `/docs` | Accepted | 2026-12-03 | #129, #130 |

## Adding a decision

Copy the newest record, take the next number, and fill in Status, Date, Context, Decision, and Consequences. Add a row to the table above. If a decision replaces an older one, set the old record's status to `Superseded by NNNN` instead of editing its text.
