---
title: 0010 Default settings file name
parent: Decisions
nav_order: 10
---

# 0010. Default settings file is `bolt.settings.json`

**Status:** Accepted | **Date:** 2026-12-03 (PR #128)

## Context

With the old name, `bolt.config.json`, typing `bo<Tab>` in a project root completed to the config file before `bolt.ps1`.

## Decision

The default project settings file is `bolt.settings.json`. It sorts after `bolt.ps1`, so tab completion lands on the script. The old name is still read, and is still the save target when a project already uses it. If both exist, `bolt.settings.json` wins.

## Consequences

- Documentation, examples, schema, and starter configs use `bolt.settings.json`.
- Existing projects keep working without changes.

**Source:** `CHANGELOG.md` (Unreleased).
