#Requires -Version 7.0

# Tests for the performance limit helpers (issue #207).
#
# tests/PerfLimits.ps1 holds the helpers that tests/Performance.Tests.ps1 uses. This file is the
# contract for them. The environment variables:
#
#   BOLT_PERF_SCALE          one factor for all limits (the shared factor)
#   BOLT_PERF_SCALE_WINDOWS  factor used on Windows only
#   BOLT_PERF_SCALE_LINUX    factor used on Linux only
#   BOLT_PERF_SCALE_MACOS    factor used on macOS only
#   BOLT_PERF_ENFORCE        1 or true: a missed limit fails the test. Anything else: it only warns.
#
# The helpers:
#
#   Get-PerfScale [-Platform Windows|Linux|macOS]
#       Returns the factor as a [double]. The platform defaults to the running OS. Order: the
#       variable of that OS, then BOLT_PERF_SCALE, then 1.0. An empty variable counts as unset.
#       A value that is not a number, is zero or negative, or is NaN or infinite gets a warning
#       (the warning stream) and is skipped, so the next step in the order is used.
#   Get-PerfLimit -BaseMs <int> [-Platform ...]
#       Returns the effective limit in ms: BaseMs times the factor, rounded up to a whole number.
#   Assert-PerfLimit -Name <string> -ElapsedMs <long> -BaseMs <int> [-Platform ...]
#       Logs "<Name>: <elapsed> ms (limit <limit> ms)" with Write-Host, always. When the elapsed
#       time is not below the limit (the same as Should -BeLessThan), it writes a warning that
#       holds the name, the elapsed time and the limit, and returns. With BOLT_PERF_ENFORCE it
#       throws instead, with the same text.
#
# Pester 5 reminder: these tests are fast and Core. The end-to-end context at the bottom runs
# Performance.Tests.ps1 in a child pwsh and is tagged Perf only.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:HelperFile = Join-Path -Path $PSScriptRoot -ChildPath 'PerfLimits.ps1'
    $script:PerfFile = Join-Path -Path $PSScriptRoot -ChildPath 'Performance.Tests.ps1'
    $script:PerfVars = @('BOLT_PERF_SCALE', 'BOLT_PERF_SCALE_WINDOWS', 'BOLT_PERF_SCALE_LINUX', 'BOLT_PERF_SCALE_MACOS', 'BOLT_PERF_ENFORCE')

    if (Test-Path -Path $script:HelperFile) {
        . $script:HelperFile
    }

    $script:CurrentPlatform = if ($IsWindows) { 'Windows' } elseif ($IsMacOS) { 'macOS' } else { 'Linux' }

    # Runs a script block and returns everything it wrote to the warning and information streams as text
    function Get-StreamText {
        param([scriptblock]$Block)
        (& $Block 3>&1 6>&1 | ForEach-Object { "$_" }) -join "`n"
    }
}

Describe "Performance limit helpers" -Tag "Core", "PerfLimits" {

    BeforeEach {
        # GitHub Actions may set these. Clear them all, and put the caller's values back after.
        $script:SavedPerfVars = @{}
        foreach ($name in $script:PerfVars) {
            $script:SavedPerfVars[$name] = [Environment]::GetEnvironmentVariable($name)
            [Environment]::SetEnvironmentVariable($name, $null)
        }
    }

    AfterEach {
        foreach ($name in $script:PerfVars) {
            [Environment]::SetEnvironmentVariable($name, $script:SavedPerfVars[$name])
        }
    }

    It "has the helper file" {
        $script:HelperFile | Should -Exist
    }

    Context "Get-PerfScale and Get-PerfLimit with nothing set" {
        It "uses factor 1.0 on <_>" -ForEach @('Windows', 'Linux', 'macOS') {
            Get-PerfScale -Platform $_ | Should -Be 1.0
        }

        It "gives the base limit unchanged" {
            Get-PerfLimit -BaseMs 500 | Should -Be 500
            Get-PerfLimit -BaseMs 3000 | Should -Be 3000
        }

        It "treats empty variables as unset" {
            $env:BOLT_PERF_SCALE = ''
            $env:BOLT_PERF_SCALE_LINUX = ''
            Get-PerfScale -Platform Linux | Should -Be 1.0
        }

        It "gives no warning" {
            Get-StreamText { $null = Get-PerfScale -Platform Linux } | Should -BeNullOrEmpty
        }
    }

    Context "The shared factor" {
        It "scales every limit" {
            $env:BOLT_PERF_SCALE = '2'
            Get-PerfLimit -BaseMs 500 -Platform Linux | Should -Be 1000
            Get-PerfLimit -BaseMs 3000 -Platform Linux | Should -Be 6000
        }

        It "accepts a decimal point whatever the culture" {
            $env:BOLT_PERF_SCALE = '1.5'
            Get-PerfScale -Platform Linux | Should -Be 1.5
            Get-PerfLimit -BaseMs 500 -Platform Linux | Should -Be 750
        }

        It "can shrink limits" {
            $env:BOLT_PERF_SCALE = '0.5'
            Get-PerfLimit -BaseMs 3000 -Platform Linux | Should -Be 1500
        }

        It "rounds up to a whole millisecond" {
            $env:BOLT_PERF_SCALE = '1.001'
            Get-PerfLimit -BaseMs 500 -Platform Linux | Should -Be 501
        }

        It "applies on <_>" -ForEach @('Windows', 'Linux', 'macOS') {
            $env:BOLT_PERF_SCALE = '2'
            Get-PerfScale -Platform $_ | Should -Be 2
        }
    }

    Context "The per-OS factors" {
        It "uses <Var> on <Platform> only" -ForEach @(
            @{ Var = 'BOLT_PERF_SCALE_WINDOWS'; Platform = 'Windows'; Others = @('Linux', 'macOS') }
            @{ Var = 'BOLT_PERF_SCALE_LINUX'; Platform = 'Linux'; Others = @('Windows', 'macOS') }
            @{ Var = 'BOLT_PERF_SCALE_MACOS'; Platform = 'macOS'; Others = @('Windows', 'Linux') }
        ) {
            [Environment]::SetEnvironmentVariable($Var, '3')

            Get-PerfScale -Platform $Platform | Should -Be 3
            Get-PerfLimit -BaseMs 500 -Platform $Platform | Should -Be 1500
            foreach ($other in $Others) {
                Get-PerfScale -Platform $other | Should -Be 1.0
            }
        }

        It "ignores the other two OS variables on <Platform>" -ForEach @(
            @{ Platform = 'Windows'; Mine = 'BOLT_PERF_SCALE_WINDOWS' }
            @{ Platform = 'Linux'; Mine = 'BOLT_PERF_SCALE_LINUX' }
            @{ Platform = 'macOS'; Mine = 'BOLT_PERF_SCALE_MACOS' }
        ) {
            $env:BOLT_PERF_SCALE_WINDOWS = '5'
            $env:BOLT_PERF_SCALE_LINUX = '6'
            $env:BOLT_PERF_SCALE_MACOS = '7'
            $expected = [double][Environment]::GetEnvironmentVariable($Mine)

            Get-PerfScale -Platform $Platform | Should -Be $expected
        }

        It "beats the shared factor" {
            $env:BOLT_PERF_SCALE = '2'
            $env:BOLT_PERF_SCALE_MACOS = '4'

            Get-PerfScale -Platform macOS | Should -Be 4
            # The other platforms have no variable of their own, so they use the shared one
            Get-PerfScale -Platform Linux | Should -Be 2
            Get-PerfScale -Platform Windows | Should -Be 2
        }

        It "beats the shared factor even when it is smaller" {
            $env:BOLT_PERF_SCALE = '5'
            $env:BOLT_PERF_SCALE_LINUX = '0.5'

            Get-PerfScale -Platform Linux | Should -Be 0.5
        }

        It "picks the variable of the running OS when no platform is given" {
            $env:BOLT_PERF_SCALE = '2'
            [Environment]::SetEnvironmentVariable("BOLT_PERF_SCALE_$($script:CurrentPlatform.ToUpperInvariant())", '9')

            Get-PerfScale | Should -Be 9
        }
    }

    Context "Fallback order" {
        It "goes per-OS, then shared, then 1.0" {
            Get-PerfScale -Platform Linux | Should -Be 1.0
            $env:BOLT_PERF_SCALE = '2'
            Get-PerfScale -Platform Linux | Should -Be 2
            $env:BOLT_PERF_SCALE_LINUX = '3'
            Get-PerfScale -Platform Linux | Should -Be 3
        }

        It "skips a bad per-OS value ('<Bad>') and uses the shared factor, with a warning" -ForEach @(
            @{ Bad = 'abc' }
            @{ Bad = '0' }
            @{ Bad = '-2' }
        ) {
            $env:BOLT_PERF_SCALE = '2'
            $env:BOLT_PERF_SCALE_LINUX = $Bad
            $result = $null
            $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

            $script:result | Should -Be 2
            $text | Should -Match 'BOLT_PERF_SCALE_LINUX'
        }

        It "skips a bad per-OS value and the shared factor is unset: 1.0" {
            $env:BOLT_PERF_SCALE_WINDOWS = 'fast'
            Get-PerfScale -Platform Windows 3>$null | Should -Be 1.0
        }
    }

    Context "Bad factors" {
        It "falls back to 1.0 with a warning that names the variable and the value for '<Bad>'" -ForEach @(
            @{ Bad = 'abc' }
            @{ Bad = '1,5x' }
            @{ Bad = '0' }
            @{ Bad = '0.0' }
            @{ Bad = '-1' }
            @{ Bad = '-0.5' }
            @{ Bad = 'NaN' }
            @{ Bad = 'Infinity' }
        ) {
            $env:BOLT_PERF_SCALE = $Bad
            $script:result = $null
            $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

            $script:result | Should -Be 1.0
            $text | Should -Match 'BOLT_PERF_SCALE'
            $text | Should -Match ([regex]::Escape($Bad))
        }

        It "never throws for a bad factor" {
            $env:BOLT_PERF_SCALE = 'abc'
            { Get-PerfScale -Platform Linux 3>$null } | Should -Not -Throw
            { Get-PerfLimit -BaseMs 500 -Platform Linux 3>$null } | Should -Not -Throw
            Get-PerfLimit -BaseMs 500 -Platform Linux 3>$null | Should -Be 500
        }
    }

    Context "Assert-PerfLimit" {
        It "logs the measured time and the effective limit when it passes" {
            $env:BOLT_PERF_SCALE = '2'
            $text = Get-StreamText { Assert-PerfLimit -Name 'Task discovery' -ElapsedMs 120 -BaseMs 500 -Platform Linux }

            $text | Should -Match 'Task discovery: 120 ms \(limit 1000 ms\)'
        }

        It "logs the measured time and the effective limit when it misses" {
            $text = Get-StreamText { Assert-PerfLimit -Name 'Single task' -ElapsedMs 3934 -BaseMs 3000 -Platform Linux }

            $text | Should -Match 'Single task: 3934 ms \(limit 3000 ms\)'
        }

        It "does not warn when the time is under the limit" {
            $text = Get-StreamText { Assert-PerfLimit -Name 'X' -ElapsedMs 499 -BaseMs 500 -Platform Linux }

            $text | Should -Not -Match 'WARNING'
            $text | Should -Not -Match 'exceed|missed|over'
        }

        It "only warns by default when the limit is missed, and does not throw" {
            { Assert-PerfLimit -Name 'Single task' -ElapsedMs 3934 -BaseMs 3000 -Platform Linux 3>$null 6>$null } | Should -Not -Throw

            $warnings = @(Assert-PerfLimit -Name 'Single task' -ElapsedMs 3934 -BaseMs 3000 -Platform Linux 3>&1 6>$null | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
            $warnings.Count | Should -Be 1
            $warnings[0].Message | Should -Match 'Single task'
            $warnings[0].Message | Should -Match '3934'
            $warnings[0].Message | Should -Match '3000'
        }

        It "counts a time equal to the limit as a miss, like -BeLessThan" {
            $warnings = @(Assert-PerfLimit -Name 'X' -ElapsedMs 500 -BaseMs 500 -Platform Linux 3>&1 6>$null | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
            $warnings.Count | Should -Be 1
        }

        It "warns against the scaled limit, not the base limit" {
            $env:BOLT_PERF_SCALE = '2'
            # 3934 is over the base 3000 but under the scaled 6000
            $warnings = @(Assert-PerfLimit -Name 'X' -ElapsedMs 3934 -BaseMs 3000 -Platform Linux 3>&1 6>$null | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
            $warnings.Count | Should -Be 0
        }

        Context "with BOLT_PERF_ENFORCE" {
            It "throws a message with the name, the time and the limit when '<Value>' and the limit is missed" -ForEach @(
                @{ Value = '1' }
                @{ Value = 'true' }
                @{ Value = 'TRUE' }
            ) {
                $env:BOLT_PERF_ENFORCE = $Value

                { Assert-PerfLimit -Name 'Single task' -ElapsedMs 3934 -BaseMs 3000 -Platform Linux 6>$null } |
                    Should -Throw -ExpectedMessage '*Single task*3934*3000*'
            }

            It "does not throw when the time is under the limit" {
                $env:BOLT_PERF_ENFORCE = '1'

                { Assert-PerfLimit -Name 'X' -ElapsedMs 100 -BaseMs 500 -Platform Linux 6>$null } | Should -Not -Throw
            }

            It "uses the scaled limit" {
                $env:BOLT_PERF_ENFORCE = '1'
                $env:BOLT_PERF_SCALE_LINUX = '2'

                { Assert-PerfLimit -Name 'X' -ElapsedMs 3934 -BaseMs 3000 -Platform Linux 6>$null } | Should -Not -Throw
                { Assert-PerfLimit -Name 'X' -ElapsedMs 6000 -BaseMs 3000 -Platform Linux 6>$null } | Should -Throw
            }

            It "still logs the time and the limit before it throws" {
                $env:BOLT_PERF_ENFORCE = '1'
                $text = Get-StreamText { try { Assert-PerfLimit -Name 'Z' -ElapsedMs 900 -BaseMs 500 -Platform Linux } catch { } }

                $text | Should -Match 'Z: 900 ms \(limit 500 ms\)'
            }

            It "only warns when the value is '<Value>'" -ForEach @(
                @{ Value = '0' }
                @{ Value = 'false' }
                @{ Value = '' }
                @{ Value = 'no' }
            ) {
                $env:BOLT_PERF_ENFORCE = $Value

                { Assert-PerfLimit -Name 'X' -ElapsedMs 900 -BaseMs 500 -Platform Linux 3>$null 6>$null } | Should -Not -Throw
            }
        }
    }
}

# End to end: run the real Performance.Tests.ps1 in a child pwsh with different variables. This runs
# the perf tests for real (a few seconds each), so it is tagged Perf and not Core.
Describe "Performance tests read their limits from the environment" -Tag "Perf", "PerfLimits" {

    BeforeAll {
        $script:SavedPerfVars = @{}
        foreach ($name in $script:PerfVars) {
            $script:SavedPerfVars[$name] = [Environment]::GetEnvironmentVariable($name)
        }

        # Runs the perf tests with only the given variables set. Returns the failed count and the output.
        function Invoke-PerfFile {
            param([hashtable]$Environment)

            foreach ($name in $script:PerfVars) { [Environment]::SetEnvironmentVariable($name, $null) }
            foreach ($key in $Environment.Keys) { [Environment]::SetEnvironmentVariable($key, $Environment[$key]) }
            try {
                $command = "`$r = Invoke-Pester -Path '$($script:PerfFile)' -PassThru -Output None; Write-Host ('FAILED=' + `$r.FailedCount)"
                $output = (& pwsh -NoProfile -Command $command 2>&1 | ForEach-Object { "$_" }) -join "`n"
            } finally {
                foreach ($name in $script:PerfVars) {
                    [Environment]::SetEnvironmentVariable($name, $script:SavedPerfVars[$name])
                }
            }
            [PSCustomObject]@{
                Failed = if ($output -match 'FAILED=(\d+)') { [int]$Matches[1] } else { -1 }
                Output = $output
            }
        }
    }

    AfterAll {
        foreach ($name in $script:PerfVars) {
            [Environment]::SetEnvironmentVariable($name, $script:SavedPerfVars[$name])
        }
    }

    # An impossible limit (factor 0.0001) makes every test miss. By default that must not fail the run.
    It "only warns when a limit is missed and BOLT_PERF_ENFORCE is not set" {
        $r = Invoke-PerfFile -Environment @{ BOLT_PERF_SCALE = '0.0001' }

        $r.Failed | Should -Be 0
        $r.Output | Should -Match 'WARNING'
    }

    It "fails the run when a limit is missed and BOLT_PERF_ENFORCE is 1" {
        $r = Invoke-PerfFile -Environment @{ BOLT_PERF_SCALE = '0.0001'; BOLT_PERF_ENFORCE = '1' }

        $r.Failed | Should -BeGreaterThan 0
    }

    It "logs the measured time and the effective limit of every test with the base limits when nothing is set" {
        $r = Invoke-PerfFile -Environment @{}

        $r.Output | Should -Match '\d+ ms \(limit 500 ms\)'
        $r.Output | Should -Match '\d+ ms \(limit 2500 ms\)'
        @([regex]::Matches($r.Output, '\d+ ms \(limit 3000 ms\)')).Count | Should -Be 3
    }

    It "scales every logged limit with BOLT_PERF_SCALE" {
        $r = Invoke-PerfFile -Environment @{ BOLT_PERF_SCALE = '2' }

        $r.Output | Should -Match '\d+ ms \(limit 1000 ms\)'
        $r.Output | Should -Match '\d+ ms \(limit 5000 ms\)'
        @([regex]::Matches($r.Output, '\d+ ms \(limit 6000 ms\)')).Count | Should -Be 3
    }

    It "uses the variable of the running OS before the shared one" {
        $own = "BOLT_PERF_SCALE_$($script:CurrentPlatform.ToUpperInvariant())"
        $r = Invoke-PerfFile -Environment @{ BOLT_PERF_SCALE = '2'; $own = '4' }

        $r.Output | Should -Match '\d+ ms \(limit 2000 ms\)'
    }
}
