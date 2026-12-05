---
title: 0006 No task arguments via the CLI
parent: Decisions
nav_order: 6
---

# 0006. No task argument passing via the CLI

**Status:** Accepted (permanent non-goal) | **Date:** 2026-01-12 (#90), expanded 2026-01-14 (#93)

## Context

Users want to run something like `.\bolt.ps1 deploy -Environment prod` and have `-Environment` reach the task.

## Decision

Bolt does not pass named arguments from its command line to tasks. Project settings are declarative instead: a `bolt.settings.json` file injected into every task as `$BoltConfig`, plus environment variables for dynamic values.

## Rationale

- With several tasks (`format lint deploy -Environment prod`), there is no way to tell which task receives which argument.
- Task arguments would collide with Bolt's own parameters (`-Task`, `-Only`, `-Outline`, `-TaskDirectory`).
- Separating Bolt's parameters from a task's would need complex argument parsing.
- Calling a task script directly still accepts parameters, but it skips dependency resolution and receives no `$BoltConfig`, helper functions or shared modules.

## Alternatives

- `bolt.settings.json`, injected as `$BoltConfig` (preferred).
- Environment variables, for dynamic or runtime values.
- Invoking the task script directly (for example `.\Invoke-Deploy.ps1 -Environment prod`), which skips dependency resolution and Bolt's injected context, so it only suits self-contained tasks.

## Do not reintroduce

Do not add pass-through parameters from `bolt.ps1` to tasks. If someone asks for them, explain the ambiguity and collision problems above and point them to the alternatives.

## Consequences

- Configuration is declarative and the same for every task. `bolt.settings.schema.json` gives editors IntelliSense, and `-ValidateTasks`, `-ListVariables`, `-AddVariable` and `-RemoveVariable` check the file against it. Running a task does not.
- A one-off value needs an environment variable or a settings edit.

**Source:** `docs/architecture.md`, the former `PRD.md` section 4.3 (since removed), `IMPLEMENTATION.md`, `.github/copilot-instructions.md`.
