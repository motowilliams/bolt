---
title: 0012 Publish docs on GitHub Pages
parent: Decisions
nav_order: 12
---

# 0012. Publish docs on GitHub Pages from `/docs`

**Status:** Accepted | **Date:** 2026-12-03 (PRs #129, #130)

## Context

The guides under `docs/` were only readable as raw Markdown on GitHub, and there was no landing page, navigation, or search.

## Decision

Publish `docs/` with GitHub Pages, deployed from the `main` branch's `/docs` folder, using the `just-the-docs` remote theme. Add a landing page (`docs/index.md`) and front matter for navigation. Exclude `REFACTORING_SUMMARY.md` from the site. Link to files outside `docs/` with absolute GitHub URLs, because the site cannot serve them.

## Consequences

- The site lives at https://motowilliams.github.io/bolt/ and is rebuilt by GitHub's "pages build and deployment" run after changes land on `main`.
- No build workflow is needed. GitHub builds the site, with no local build step.
- The guides should keep their front matter and avoid relative links that leave `docs/`.

**Source:** PRs #129 and #130.
