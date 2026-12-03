---
title: 0008 README overview, docs detail
parent: Decisions
nav_order: 8
---

# 0008. README is an overview, detail lives in `docs/`

**Status:** Accepted | **Date:** 2026-02-01 (#117)

## Context

The README had grown to 2,287 lines (78 KB). It mixed a high-level overview with deep technical detail, which made it hard to navigate and overwhelming for new users.

## Decision

Keep the root `README.md` as a short overview: the pitch, a quick start, a feature summary, and links. Put detailed content in separate guides under `docs/`: usage, architecture, testing, ecosystem, and security.

## Consequences

- New users get a short path to a first build, and reference detail is easy to find.
- Detail should not be piled back into the README. Add it to the matching guide.
- Each guide needs a way back to the overview and links that work from both GitHub and the published site.

**Source:** commit `b6f2658` (#117) and the `docs/REFACTORING_SUMMARY.md` it added. That summary has since been removed. Its before-and-after line counts and section-by-section mapping remain in git history.
