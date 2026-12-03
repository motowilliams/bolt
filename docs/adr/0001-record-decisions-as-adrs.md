---
title: 0001 Record decisions as ADRs
parent: Decisions
nav_order: 1
---

# 0001. Record decisions as ADRs

**Status:** Accepted | **Date:** 2026-12-03

## Context

Design decisions were spread across `docs/architecture.md`, `PRD.md`, `IMPLEMENTATION.md`, `.github/copilot-instructions.md`, and the changelog. The same rationale was often repeated in several places, and none of it was dated. `docs/REFACTORING_SUMMARY.md` recorded what moved in one refactor but not why.

## Decision

Record significant design decisions as short ADRs in `docs/adr/`, numbered in order and never deleted. The index in [Decisions](index.md) is the decision log.

## Consequences

- There is one place to look for why Bolt works the way it does.
- Reversing a decision means writing a new record that supersedes the old one, which makes regressions deliberate.
- The older documents still hold their own copies of some rationale. Those copies are not yet removed, so they can drift from the records.
