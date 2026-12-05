---
title: 0002 Zero-dependency orchestration
parent: Decisions
nav_order: 2
---

# 0002. Zero-dependency orchestration

**Status:** Accepted | **Date:** 2025-10-17 (`300df27`)

## Context

Build tools that bundle their own runtimes or toolchains tie users to specific tool versions and add install steps. Bolt's users already have the tools their projects need, such as Python, Go, Terraform, or Bicep.

## Decision

Bolt itself requires only PowerShell 7.0+. It bundles no tools or frameworks. Tasks use whatever toolchain is already in the environment.

## Consequences

- Install is a script download. It runs on Windows, Linux, and macOS.
- Tasks must find their own tools. Package starters therefore support configured tool paths (`*ToolPath`, added in 0.12.0) and, for some toolchains, a Docker fallback when the CLI is missing.
- Bolt cannot guarantee tool versions. Teams manage that in their own environment.

**Source:** `README.md` (the first README says "No external dependencies"; the phrase "zero dependency" appears later, in #119), the former `PRD.md` (risk mitigation; since removed).
