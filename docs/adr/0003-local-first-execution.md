---
title: 0003 Local-first execution
parent: Decisions
nav_order: 3
---

# 0003. Local-first: same commands locally and in CI

**Status:** Accepted | **Date:** Not recorded (predates this log)

## Context

Builds that behave differently in CI than on a developer machine are hard to debug and waste time.

## Decision

Tasks should run identically locally and in CI (the "90/10 rule"). Use the same commands, avoid `if ($env:CI)` branches unless absolutely necessary, use the same tool versions, and keep behavior deterministic. Bolt is pipeline-agnostic and works with GitHub Actions, Azure DevOps, GitLab CI, and others.

## Consequences

- CI configuration reduces to `pwsh -File bolt.ps1 build`.
- Task authors take on the discipline of avoiding CI-only branches.

**Source:** `docs/architecture.md` (Philosophy), `PRD.md`.
