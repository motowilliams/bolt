# CI Workflow Documentation

This document explains why `.github/workflows/ci.yml` is set up the way it is, which repository variables control it, and how to maintain it. For the full list of test files and local test commands, see [docs/testing.md](../../docs/testing.md).

## Triggers

The workflow runs on:
- Every push to any branch (`'**'`)
- Pull requests targeting `main`
- Manual dispatch (`workflow_dispatch`)

`ci.yml` has no `concurrency` block. When a branch has an open pull request targeting `main`, a push to that branch runs both the `push` build and the `pull_request` build (two runs per platform).

## Platform Strategy

The `test` job runs a matrix with `fail-fast: false` so all platforms finish even if one fails:
- `ubuntu-latest` (Linux)
- `windows-latest` (Windows)
- `macos-latest` (macOS, arm64)

**Cost rule**: These are standard GitHub-hosted runners, which are free for public repositories. Do not switch the matrix to a larger runner label without approval.

**macOS details**:
- Only the `macos-latest` (arm64) runner is tested; the Intel Mac runner is not tested.
- The macOS runner image already includes the Bicep CLI, so there is no Bicep install step on macOS.
- The macOS runner image does not include Terraform, so `Install Terraform CLI (macOS)` installs `hashicorp/tap/terraform` with Homebrew; without it, Terraform integration tests fail instead of skipping.
- The macOS runner image does not include Go, so `Install Go (macOS)` installs Go with Homebrew; without it, Golang integration tests are skipped. The Ubuntu and Windows images ship with Go.

## Permissions and Pinned Actions

- **Permissions**: The workflow token is read-only (`contents: read`), so any job that needs more must ask for it.
- **Pinned actions**: Every GitHub Action in `.github/workflows/` is pinned to a full 40-character lowercase hex commit SHA with a version comment (such as `# v7.0.1`), and the actions listed in `tests/ActionPinning.Tests.ps1` stay on Node 24 majors.
- **Dependabot**: `.github/dependabot.yml` opens weekly pull requests to update pinned GitHub Actions. Check each Dependabot PR against the upstream tag before merging.

## Caches and Dependencies

- **Cache keys**: `Cache PowerShell Modules` and `Cache Bicep CLI (Ubuntu)` / `Cache Bicep CLI (Windows)` key on `hashFiles('**/ci.yml')` (with OS-prefix `restore-keys`). Any edit to `ci.yml` refreshes the cache key automatically, so no manual cache-key change is needed.
- **Pester**: `Install Pester` checks for Pester 5.0.0 or later and skips installation when a cached copy is already present.
- **Bicep and Terraform**: Used only to test the starter packages, not Bolt's core orchestrator. `ci.yml` does not pin a fixed Bicep version (Ubuntu installs Azure CLI via `aka.ms/InstallAzureCLIDeb`, Windows installs `Microsoft.Bicep` via `winget`, and macOS uses the preinstalled CLI).
- **Shellcheck**: `Lint install.sh (Ubuntu)` runs `shellcheck install.sh` on Linux only; any finding fails the job.

## What CI Runs

1. `Run Core Tests (Fast)`: runs `Invoke-Pester -Tag Core`.
2. `Run Bicep Tasks Tests (Requires Bicep)`: runs `Invoke-Pester -Tag Bicep-Tasks`.
3. `Run All Tests with NUnit XML Report`: runs Pester across `tests`, `packages/.build-bicep/tests`, `packages/.build-golang/tests`, and `packages/.build-terraform/tests`, writing `TestResults-{os}.xml`. Tests under `packages/.build-dotnet`, `packages/.build-python`, and `packages/.build-typescript` are not in the CI run path.
4. `Upload Test Results`: uploads `TestResults-{os}.xml` as `test-results-{os}` with `if: always()` and 30-day retention.
5. `Run Build Pipeline`: runs `pwsh -File bolt.ps1 build`. The repo's `.build/Invoke-Build.ps1`, `.build/Invoke-Format.ps1`, and `.build/Invoke-Lint.ps1` are placeholder TODO stubs, so this step does not compile Bicep or generate ARM JSON.
6. `Verify Build Artifacts`: checks that compiled `.json` files exist under `packages/.build-bicep/tests/iac/` (created by the Bicep test steps).
7. `Test Manifest Generation`: creates a temporary sample module, runs `infra/generate-manifest.ps1`, validates the generated `.psd1` with `Test-ModuleManifest`, and removes the temporary folder.

## Performance Limits

`Run All Tests with NUnit XML Report` passes five repository variables (the `vars` context, set in **Settings > Secrets and variables > Actions > Variables**) to `tests/Performance.Tests.ps1` as environment variables:

| Variable | Effect |
|----------|--------|
| `BOLT_PERF_SCALE_WINDOWS`, `BOLT_PERF_SCALE_LINUX`, `BOLT_PERF_SCALE_MACOS` | Factor for the limits on that OS only. It wins over `BOLT_PERF_SCALE` |
| `BOLT_PERF_SCALE` | Factor for every OS that has no factor of its own |
| `BOLT_PERF_ENFORCE` | `1` or `true` (case-insensitive): a missed limit fails the test and the CI job. Unset (the default) or anything else: it only writes a warning |

- Each test logs `<name>: <time> ms (limit <limit> ms)`.
- An unset variable reaches the step as an empty value, which counts as unset: factor 1.0 (the base limits in the test file), and a missed limit only warns.
- A scale value that is not a finite number greater than 0 and at most 1000 is ignored with a warning, and `tests/PerfLimits.ps1` falls back to the next variable, or 1.0. The warning names the variable and the length of the value, not the value.
- Change a variable in the repository settings to tune the limits, with no commit.

## Test Tags

Common Pester tags used in CI and the test suite (see [docs/testing.md](../../docs/testing.md) for every test file and how to run them locally):
- `Core`: fast tests with no external tool dependencies
- `Bicep-Tasks`: Bicep starter package and Bicep integration tests (requires Bicep CLI)
- `Golang-Tasks`: Golang starter package tests (requires Go)
- `Terraform-Tasks`: Terraform starter package tests (requires Terraform)
- `Security`: input and path validation, git output sanitization, atomic file creation, and execution policy tests (`tests/security/Security.Tests.ps1`)
- `Perf` / `PerfLimits`: performance baselines and limit-helper tests
- `Workflow`: workflow permissions, action pinning, and Dependabot config tests (`tests/WorkflowPermissions.Tests.ps1`, `tests/ActionPinning.Tests.ps1`)

## Maintenance

- **Updating Pester or Bicep steps**: edit `ci.yml` and test locally. Because the cache keys hash `**/ci.yml`, editing `ci.yml` refreshes the caches automatically.
- **Updating GitHub Actions**: review weekly Dependabot pull requests from `.github/dependabot.yml`, verify each pinned commit SHA against the upstream tag, and keep every `uses:` line pinned to a 40-character lowercase hex SHA with a version comment (enforced by `tests/ActionPinning.Tests.ps1`).
- **Adding a platform**: add a standard runner label to the matrix (cost rule above), verify how Pester, Bicep, Terraform, and Go are provided on that runner, and check the PowerShell module cache path in `Cache PowerShell Modules`.

## Related Documentation

- [ci.yml](ci.yml) - CI workflow definition
- [dependabot.yml](../dependabot.yml) - Weekly GitHub Actions update config
- [docs/testing.md](../../docs/testing.md) - Test files, tags, and local test commands
- [CONTRIBUTING.md](../../CONTRIBUTING.md) - Contribution guidelines and development workflow
- [README.md](../../README.md) - Project overview and quick start
- [IMPLEMENTATION.md](../../IMPLEMENTATION.md) - Architecture and task system notes
