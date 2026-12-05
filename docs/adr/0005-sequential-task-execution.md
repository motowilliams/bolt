---
title: 0005 Sequential task execution
parent: Decisions
nav_order: 5
---

# 0005. Sequential task execution

**Status:** Accepted (permanent non-goal) | **Date:** 2026-01-12 (#90)

## Context

Running independent tasks in parallel can make builds faster.

## Decision

Bolt runs tasks one at a time, in dependency order. It will not run tasks in parallel. A task may use parallelism internally, for example `ForEach-Object -Parallel` over many files.

## Rationale

- Tasks often touch the same files. Format and lint, for example, can modify the same source, so parallel runs race.
- Parallel runs cause non-deterministic failures and interleaved output that is hard to debug.
- Sequential order makes CI results repeatable: a build fails or passes for the same reason every time.

## Alternatives

- Parallelism inside a single task, for example `ForEach-Object -Parallel` over many files, while the orchestrator stays sequential.

## Do not reintroduce

Do not run tasks concurrently in the orchestrator, including "safe" subsets of tasks. If someone asks for speed, point them to in-task parallelism.

## Consequences

- Reliability and debuggability take priority over orchestration-level speed.
- Speed-sensitive work is parallelized inside a task while the orchestrator stays sequential.

**Source:** `docs/architecture.md`, the former `PRD.md` section 4.2 (since removed), `.github/copilot-instructions.md`.
