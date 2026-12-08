---
title: 0008 One URL, one scripted installer
parent: Decisions
nav_order: 8
---

# 0008. One URL, one scripted installer

**Status:** Accepted | **Date:** 2026-12-07 (#143, #153)

## Context

Bolt used to have one scripted way in: `Download.ps1`, which listed every release, asked which one to take, and extracted the whole release zip. It had two bugs (#153):

- It reported failures with `Write-Error`, which does not stop a script. A failed checksum printed an error, then a success message, and the archive was extracted anyway.
- Its `-Latest` branch could never run, because the script has no top-level `param` block. If it had run, it would have picked the oldest stable release.

Under `irm | iex` a script runs in the caller's own session, so it cannot use `exit`, a `param` block, or a changed `$ErrorActionPreference`. Each remote-execution script is a second place to keep those rules. Meanwhile PowerShell users and curl or wget users need different installers, but should type one address.

## Decision

Install Bolt from one URL, `https://bolt.motowilliams.com`, with one scripted installer behind it.

- **`install.ps1`** puts `bolt.ps1` from the latest stable release in the current folder, checks its SHA256, asks no questions about versions, and stops with `throw` on any failure. It is the only installer.
- **`install.sh`** is a thin wrapper for curl and wget. It checks that `pwsh` exists, then runs `install.ps1` through it. It does not install anything itself.
- **A Cloudflare Worker (`worker/`)** answers the root URL by User-Agent: PowerShell or pwsh gets `install.ps1`, curl or wget gets `install.sh`, and everything else goes to the docs site. It only acts on `GET /`, and fetches the scripts from fixed raw GitHub URLs on `main`, never from request input.
- **`Download.ps1` is removed.** To get an older release, a prerelease or the full release zip (which holds `New-BoltModule.ps1`), download it from GitHub Releases and check the SHA256 file.

`Download-Starter.ps1`, which downloads starter packages, is unchanged. How the docs site is hosted (GitHub Pages, the custom domain, DNS) is not part of this record.

## Alternatives

- **Keep and fix `Download.ps1`.** Use `throw`, delete the dead branch, add tests. This keeps the picker, at the cost of a second remote-execution script.
- **Add version choice to `install.ps1`.** For example an environment variable, since `irm | iex` cannot take parameters. Not built. If people ask for it, write a new record that supersedes this one.
- **One script for every client.** A shell script cannot be piped into PowerShell and a PowerShell script cannot be piped into `sh`, so the Worker chooses.

## Consequences

- No script picks an older release or installs the module. Users do that by hand from GitHub Releases.
- The raw `Download.ps1` URL on `main` now returns a 404, so old links and bookmarks break. Release zips up to 0.15.0 still contain the file.
- The installers are served from `main`. A bad commit to `install.ps1` or `install.sh` is what everyone gets, after the Worker's five-minute cache. If the upstream fetch fails, the Worker returns a 502 with a plain-text message, so `curl | sh` fails loudly.
- User-Agent matching is a convenience, not a security control.
- The Worker's live tests look for marker text in the first lines of both installers. Rewording those headers means updating the markers in `worker/integration/live.integration.js` in the same change.

**Do not reintroduce** a second `irm | iex` installer. Extend `install.ps1`, or supersede this record first.

**Source:** #143 (Worker and installers), #153 (`Download.ps1`); `CHANGELOG.md` (Unreleased).
