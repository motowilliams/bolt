---
title: 0004 No automatic build caching
parent: Decisions
nav_order: 4
---

# 0004. No automatic build caching

**Status:** Accepted (permanent non-goal) | **Date:** Not recorded (predates this log)

## Context

Some build systems detect changed inputs and skip tasks whose inputs are unchanged.

## Decision

Bolt will not implement automatic caching or file change detection. Developers choose speed explicitly with the `-Only` flag, which skips dependencies.

## Rationale

- Caching needs accurate dependency tracking, which is extremely complex for arbitrary tasks.
- Incorrect invalidation produces stale builds, and a broken build is worse than a slow one.
- Each toolchain has its own caching needs, which are better handled in task scripts (for example the `go build` cache).
- There is no upfront analysis cost. Tasks start immediately.

## Consequences

- Every run without `-Only` runs every task fresh, with no hidden state.
- Tasks that want caching implement it themselves.

**Source:** `docs/architecture.md`, `PRD.md` section 4.1, `IMPLEMENTATION.md`, `.github/copilot-instructions.md`.
