---
title: 0004 No automatic build caching
parent: Decisions
nav_order: 4
---

# 0004. No automatic build caching

**Status:** Accepted (permanent non-goal) | **Date:** 2026-01-12 (#90)

## Context

Some build systems detect changed inputs and skip tasks whose inputs are unchanged.

## Decision

Bolt will not implement automatic caching or file change detection. Developers choose speed explicitly with the `-Only` flag, which skips dependencies.

## Rationale

- Caching needs accurate dependency tracking, which is extremely complex for arbitrary tasks.
- Incorrect invalidation produces stale builds, and a broken build is worse than a slow one.
- Each toolchain has its own caching needs, which are better handled in task scripts (for example the `go build` cache).
- There is no upfront analysis cost. Tasks start immediately.

## Alternatives

- Task-level caching, implemented inside a task script.
- Tool-specific caching, such as the `go build` cache.
- The `-Only` flag, for explicit fast iteration.

## Do not reintroduce

Do not add input tracking, change detection, or skip-if-unchanged logic to the orchestrator. If someone asks for faster builds, point them to the alternatives above.

## Consequences

- Every run without `-Only` runs every task fresh, with no hidden state.
- Tasks that want caching implement it themselves.

**Source:** `docs/architecture.md`, the former `PRD.md` section 4.1 (since removed), `IMPLEMENTATION.md`, `.github/copilot-instructions.md`.
