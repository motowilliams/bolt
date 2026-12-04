---
title: 0003 Namespace-aware dependencies
parent: Decisions
nav_order: 3
---

# 0003. Namespace-aware dependency resolution

**Status:** Accepted | **Date:** 2026-01-06 (`55d1d2b`; released as 0.7.0 on 2026-01-07, a breaking change)

## Context

Package starters install into subdirectories such as `.build/golang/`, so their tasks become namespaced (`golang-build`). When such a task declared `format, lint, test` as dependencies, resolution picked up root-level tasks with those names instead of the starter's own.

## Decision

A namespaced task resolves each dependency by looking first for a namespace-prefixed task (`golang-format`) and then falling back to a root-level task (`format`).

## Consequences

- Starter packages use their own tasks by default.
- Projects that had a root task and a namespaced task with the same name saw behavior change. The migration is to copy the root task into the namespace directory.
- `-Outline` and the execution-order logic use the same namespace-aware resolution so previews match execution.
- Shared modules follow the same boundary: a namespaced directory uses its own modules (see [Shared Modules](../usage.md#shared-modules)).

**Source:** `CHANGELOG.md` (0.7.0), `docs/architecture.md`.
