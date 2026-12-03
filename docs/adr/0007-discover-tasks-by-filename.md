---
title: 0007 Discover tasks by filename
parent: Decisions
nav_order: 7
---

# 0007. Discover tasks by `Invoke-*.ps1` filename

**Status:** Accepted | **Date:** 2026-01-27 (PR #108, changelog 0.10.2)

## Context

Task discovery processed every `.ps1` in the task directory. Helper scripts such as `Create-Release.ps1`, `Download-Starter.ps1`, and `Get-PesterTests.ps1` triggered warnings, and users could not keep utilities next to their tasks.

## Decision

Only files matching `Invoke-*.ps1` are discovered as tasks. This applies to task discovery and to tab completion for the default `.build` directory, namespaced subdirectories, and custom task directories.

## Consequences

- Utility scripts can live beside tasks without warnings or accidental registration.
- A task whose file is not named `Invoke-*.ps1` is not discovered.

**Source:** `CHANGELOG.md` (0.10.2).
