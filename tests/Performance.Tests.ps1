#Requires -Version 7.0

<#
.SYNOPSIS
    Performance tests for Bolt build system
.DESCRIPTION
    Establishes performance baselines and tracks regression for:
    - Task discovery (Get-AllTasks)
    - Single task execution (Invoke-Task)
    - Full build pipeline (format → lint → build)

    These tests use the 'Perf' tag and can be run separately from functional tests.
.NOTES
    Run with: Invoke-Pester -Tag Perf
    Each test has a base limit in ms. Assert-PerfLimit (tests/PerfLimits.ps1) scales it with
    BOLT_PERF_SCALE or BOLT_PERF_SCALE_<OS> and logs "<name>: <time> ms (limit <limit> ms)".
    A missed limit only warns, unless BOLT_PERF_ENFORCE is 1 or true (issue #207).
#>

BeforeDiscovery {
    # -Skip conditions are evaluated during discovery, before any BeforeAll runs,
    # so the external-tool check must live here to be visible to them.
    # Example: Bicep CLI for the Bicep starter package
    $script:BicepAvailable = $null -ne (Get-Command bicep -ErrorAction SilentlyContinue)
}

BeforeAll {
    $script:BoltScriptPath = Join-Path $PSScriptRoot ".." "bolt.ps1"
    # TaskDirectory is relative to bolt.ps1 location, not current directory
    $script:FixturesPath = "tests/fixtures"
    $script:TestsRoot = $PSScriptRoot
    $script:BoltRoot = Split-Path $script:BoltScriptPath -Parent
    . (Join-Path -Path $PSScriptRoot -ChildPath 'PerfLimits.ps1')
}

Describe "Bolt Performance Baseline" -Tag "Perf" {

    Context "Task Discovery Performance" {
        It "Should discover all tasks within the limit (base 500 ms)" {
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

            # Source the bolt.ps1 script to access Get-AllTasks function
            . $script:BoltScriptPath

            # Measure task discovery from fixtures (using absolute path)
            $tasks = Get-AllTasks -TaskDirectory (Join-Path $script:TestsRoot "fixtures") -ScriptRoot $script:TestsRoot

            $stopwatch.Stop()
            $elapsedMs = $stopwatch.ElapsedMilliseconds

            # Baseline threshold: task discovery should be fast
            Assert-PerfLimit -Name "Task discovery" -ElapsedMs $elapsedMs -BaseMs 500

            # Verify we actually discovered tasks
            $tasks.Count | Should -BeGreaterThan 0
        }
    }

    Context "Single Task Execution Performance" {
        It "Should execute a simple task within the limit (base 3000 ms)" {
            Push-Location $script:BoltRoot
            try {
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

                # Execute a simple mock task
                & pwsh -File $script:BoltScriptPath "mock-simple" -TaskDirectory $script:FixturesPath
                $exitCode = $LASTEXITCODE

                $stopwatch.Stop()
                $elapsedMs = $stopwatch.ElapsedMilliseconds

                # Baseline threshold: simple task execution should be quick
                Assert-PerfLimit -Name "Single task execution" -ElapsedMs $elapsedMs -BaseMs 3000

                # Verify task succeeded
                $exitCode | Should -Be 0
            }
            finally {
                Pop-Location
            }
        }
    }

    Context "Build Pipeline Performance" {
        It "Should execute full build pipeline within the limit (base 5000 ms)" -Skip:(-not $script:BicepAvailable) {
            Push-Location $script:BoltRoot
            try {
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

                # Execute full build pipeline (format → lint → build)
                & pwsh -File $script:BoltScriptPath "build"
                $exitCode = $LASTEXITCODE

                $stopwatch.Stop()
                $elapsedMs = $stopwatch.ElapsedMilliseconds

                # Baseline threshold: full pipeline should complete reasonably fast
                # Note: This includes external tool execution (e.g., Bicep CLI) which may vary
                Assert-PerfLimit -Name "Full build pipeline" -ElapsedMs $elapsedMs -BaseMs 5000

                # Verify build succeeded
                $exitCode | Should -Be 0
            }
            finally {
                Pop-Location
            }
        }
    }

    Context "Task Dependency Resolution Performance" {
        It "Should resolve dependencies without significant overhead" {
            Push-Location $script:BoltRoot
            try {
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

                # Execute task with dependencies (mock-complex depends on mock-with-dep and mock-simple)
                & pwsh -File $script:BoltScriptPath "mock-complex" -TaskDirectory $script:FixturesPath
                $exitCode = $LASTEXITCODE

                $stopwatch.Stop()
                $elapsedMs = $stopwatch.ElapsedMilliseconds

                # Baseline threshold: dependency resolution overhead should be minimal
                Assert-PerfLimit -Name "Dependency resolution" -ElapsedMs $elapsedMs -BaseMs 3000

                # Verify task succeeded
                $exitCode | Should -Be 0
            }
            finally {
                Pop-Location
            }
        }
    }

    Context "Multiple Task Execution Performance" {
        It "Should execute multiple independent tasks efficiently" {
            Push-Location $script:BoltRoot
            try {
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

                # Execute multiple tasks without dependencies using -Only flag
                & pwsh -File $script:BoltScriptPath "mock-simple" "mock-with-dep" "mock-complex" -TaskDirectory $script:FixturesPath -Only
                $exitCode = $LASTEXITCODE

                $stopwatch.Stop()
                $elapsedMs = $stopwatch.ElapsedMilliseconds

                # Baseline threshold: multiple simple tasks should be fast
                Assert-PerfLimit -Name "Multiple task execution" -ElapsedMs $elapsedMs -BaseMs 3000

                # Verify tasks succeeded
                $exitCode | Should -Be 0
            }
            finally {
                Pop-Location
            }
        }
    }

    Context "Task Outline Performance" {
        It "Should generate task outline within the limit (base 2500 ms)" {
            Push-Location $script:BoltRoot
            try {
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

                # Generate task outline (no execution, just visualization)
                & pwsh -File $script:BoltScriptPath "mock-complex" -TaskDirectory $script:FixturesPath -Outline
                $exitCode = $LASTEXITCODE

                $stopwatch.Stop()
                $elapsedMs = $stopwatch.ElapsedMilliseconds

                # Baseline threshold: outline should be fast (includes pwsh startup overhead)
                Assert-PerfLimit -Name "Task outline generation" -ElapsedMs $elapsedMs -BaseMs 2500

                # Verify outline succeeded
                $exitCode | Should -Be 0
            }
            finally {
                Pop-Location
            }
        }
    }
}
