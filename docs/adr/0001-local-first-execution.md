---
title: 0001 Local-first execution
parent: Decisions
nav_order: 1
---

# 0001. Local-first: same commands locally and in CI

**Status:** Accepted | **Date:** 2025-10-17 (`318fb66`)

## Context

Builds that behave differently in CI than on a developer machine are hard to debug and waste time.

## Decision

Tasks should run identically locally and in CI (the "90/10 rule"). Use the same commands, avoid `if ($env:CI)` branches unless absolutely necessary, use the same tool versions, and keep behavior deterministic. Bolt is pipeline-agnostic and works with GitHub Actions, Azure DevOps, GitLab CI, and others.

## Consequences

- CI runs the same command developers run (the architecture guide's GitHub Actions example is `pwsh -File bolt.ps1 build`).
- Task authors take on the discipline of avoiding CI-only branches.

**Source:** `docs/architecture.md` (Philosophy), the former `PRD.md` (since removed), and `.github/copilot-instructions.md`, where the 90/10 rule first appears (commit `318fb66`, under the project's old name).
