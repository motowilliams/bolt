---
title: 0009 Auto-import shared modules
parent: Decisions
nav_order: 9
---

# 0009. Auto-import shared modules

**Status:** Accepted | **Date:** 2026-12-03 (PR #127)

## Context

Tasks that share helper code each needed their own `Import-Module` call, with paths that were easy to get wrong.

## Decision

Before a task runs, Bolt imports every `*.psm1` in that task's own directory, in name order. Modules that resolve outside the project root are skipped with a warning. Namespaced subdirectories use only their own modules.

## Consequences

- Tasks share helpers without `Import-Module`.
- Every module in the directory is imported for every task there, including ones a given task does not use.
- The project-root check keeps module loading inside the same boundary as task scripts.

**Source:** `CHANGELOG.md` (Unreleased), `docs/usage.md`.
