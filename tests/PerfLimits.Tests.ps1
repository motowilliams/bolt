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
#                            The value is trimmed and compared without regard to case ("TRUE" works).
#
# The helpers:
#
#   Get-PerfScale [-Platform Windows|Linux|macOS]
#       Returns the factor as a [double]. The platform defaults to the running OS. Order: the
#       variable of that OS, then BOLT_PERF_SCALE, then 1.0. An empty or whitespace-only variable
#       counts as unset. A value is trimmed, and read with the invariant culture ("1.5" is one and
#       a half on every machine). A value that is not a number, is zero or negative, is NaN or
#       infinite, or is above 1000 gets a warning (the warning stream) and is skipped, so the next
#       step in the order is used. The boundary: 1000 is allowed, anything above 1000 is rejected.
#       The warning names the variable and the length of the value. It never prints the value
#       itself, because a value with a newline and "::warning::" could inject a workflow command
#       into the CI log.
#   Get-PerfLimit -BaseMs <int> [-Platform ...]
#       Returns the effective limit in ms: BaseMs times the factor, rounded up to a whole number.
#       Floating-point noise is removed first: the product is rounded to 6 decimals, then rounded
#       up, so 3000 * 1.1 is 3300 and not 3301.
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

    # Environment variables. In PowerShell, [Environment]::SetEnvironmentVariable($name, $null) sets an
    # empty string on some platforms and does not remove the variable. Remove-Item does.
    function Set-PerfEnv {
        param([string]$Name, [AllowNull()]$Value)  # untyped: a [string] parameter turns $null into an empty string
        if ($null -eq $Value) {
            Remove-Item -Path "Env:\$Name" -ErrorAction SilentlyContinue
        } else {
            Set-Item -Path "Env:\$Name" -Value $Value
        }
    }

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
            Set-PerfEnv -Name $name -Value $null
        }
    }

    AfterEach {
        foreach ($name in $script:PerfVars) {
            Set-PerfEnv -Name $name -Value $script:SavedPerfVars[$name]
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

        It "treats a variable that is not defined at all as unset" {
            Test-Path -Path Env:\BOLT_PERF_SCALE | Should -BeFalse
            Test-Path -Path Env:\BOLT_PERF_SCALE_LINUX | Should -BeFalse
            Get-PerfScale -Platform Linux | Should -Be 1.0
        }

        It "treats empty variables as unset, without a warning" {
            $env:BOLT_PERF_SCALE = ''
            $env:BOLT_PERF_SCALE_LINUX = ''
            $script:result = $null
            $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

            $script:result | Should -Be 1.0
            $text | Should -BeNullOrEmpty
        }

        It "falls through an empty per-OS variable to a set shared factor" {
            $env:BOLT_PERF_SCALE = '2'
            $env:BOLT_PERF_SCALE_LINUX = ''
            $script:result = $null
            $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

            $script:result | Should -Be 2
            $text | Should -BeNullOrEmpty
        }

        It "treats a whitespace-only variable as unset and trims a padded value" {
            $env:BOLT_PERF_SCALE_LINUX = '   '
            $env:BOLT_PERF_SCALE = ' 2 '

            Get-PerfScale -Platform Linux 3>$null | Should -Be 2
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
            $saved = [System.Globalization.CultureInfo]::CurrentCulture
            try {
                # In de-DE the decimal separator is a comma, so "1.5" would read as 15 with the current culture
                [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('de-DE')
                $env:BOLT_PERF_SCALE = '1.5'

                Get-PerfScale -Platform Linux | Should -Be 1.5
                Get-PerfLimit -BaseMs 500 -Platform Linux | Should -Be 750
            } finally {
                [System.Globalization.CultureInfo]::CurrentCulture = $saved
            }
        }

        It "can shrink limits" {
            $env:BOLT_PERF_SCALE = '0.5'
            Get-PerfLimit -BaseMs 3000 -Platform Linux | Should -Be 1500
        }

        It "removes floating-point noise before rounding up (3000 * 1.1 is 3300, not 3301)" {
            $env:BOLT_PERF_SCALE = '1.1'
            Get-PerfLimit -BaseMs 3000 -Platform Linux | Should -Be 3300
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
            Set-PerfEnv -Name $Var -Value '3'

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
            Set-PerfEnv -Name "BOLT_PERF_SCALE_$($script:CurrentPlatform.ToUpperInvariant())" -Value '9'

            Get-PerfScale | Should -Be 9
        }
    }

    # Performance.Tests.ps1 calls the helpers without -Platform, so the default must be the running OS.
    # Every OS variable and the shared one get a different value, so only the right pick gives the answer.
    Context "Without -Platform, as Performance.Tests.ps1 calls them" {
        BeforeEach {
            $env:BOLT_PERF_SCALE = '5'
            $env:BOLT_PERF_SCALE_WINDOWS = '2'
            $env:BOLT_PERF_SCALE_LINUX = '3'
            $env:BOLT_PERF_SCALE_MACOS = '4'
            $script:RunningScale = @{ Windows = 2; Linux = 3; macOS = 4 }[$script:CurrentPlatform]
        }

        It "Get-PerfLimit uses the factor of the running OS, not the shared one" {
            Get-PerfLimit -BaseMs 1000 | Should -Be (1000 * $script:RunningScale)
        }

        It "Assert-PerfLimit logs the limit of the running OS" {
            $text = Get-StreamText { Assert-PerfLimit -Name 'Default platform' -ElapsedMs 1 -BaseMs 1000 }

            $text | Should -Match "Default platform: 1 ms \(limit $(1000 * $script:RunningScale) ms\)"
        }

        It "Assert-PerfLimit judges the time against the limit of the running OS" {
            # One ms under the limit of the running OS passes, and exactly the limit is a miss
            $limit = 1000 * $script:RunningScale
            $inside = @(Assert-PerfLimit -Name 'X' -ElapsedMs ($limit - 1) -BaseMs 1000 3>&1 6>$null | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
            $atLimit = @(Assert-PerfLimit -Name 'X' -ElapsedMs $limit -BaseMs 1000 3>&1 6>$null | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })

            $inside.Count | Should -Be 0
            $atLimit.Count | Should -Be 1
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
            $script:result = $null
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
            # The warning names the length of the value, not the value
            $text | Should -Match "\b$($Bad.Length)\b"
        }

        # Security: a value is written to the CI log, where a line that starts with ::warning:: is a
        # workflow command. So the warning never holds the raw value.
        It "does not print the raw value in the warning, so a value with a newline cannot inject a workflow command" {
            $bad = "x`n::warning::injected"
            $env:BOLT_PERF_SCALE = $bad
            $script:result = $null
            $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

            $script:result | Should -Be 1.0
            $text | Should -Match 'BOLT_PERF_SCALE'
            $text | Should -Match "\b$($bad.Length)\b"
            $text | Should -Not -Match '::warning::'
            $text | Should -Not -Match 'injected'
            $text | Should -Not -Match "`n::"
        }

        It "does not print the raw per-OS value either" {
            $env:BOLT_PERF_SCALE_LINUX = "secret-value-here"
            $text = Get-StreamText { $null = Get-PerfScale -Platform Linux }

            $text | Should -Match 'BOLT_PERF_SCALE_LINUX'
            $text | Should -Not -Match 'secret-value-here'
        }

        Context "A scale above 1000" {
            It "allows exactly 1000" {
                $env:BOLT_PERF_SCALE = '1000'
                $script:result = $null
                $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

                $script:result | Should -Be 1000
                $text | Should -BeNullOrEmpty
            }

            It "rejects <Bad> with a warning that names the variable and falls back to 1.0" -ForEach @(
                @{ Bad = '1000.5' }
                @{ Bad = '1001' }
                @{ Bad = '1e20' }
                @{ Bad = '1e308' }
            ) {
                $env:BOLT_PERF_SCALE = $Bad
                $script:result = $null
                $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

                $script:result | Should -Be 1.0
                $text | Should -Match 'BOLT_PERF_SCALE'
            }

            It "falls through a too large per-OS value to the shared factor" {
                $env:BOLT_PERF_SCALE_LINUX = '1e20'
                $env:BOLT_PERF_SCALE = '2'
                $script:result = $null
                $text = Get-StreamText { $script:result = Get-PerfScale -Platform Linux }

                $script:result | Should -Be 2
                $text | Should -Match 'BOLT_PERF_SCALE_LINUX'
            }

            It "does not throw from Get-PerfLimit or Assert-PerfLimit for 1e20" {
                $env:BOLT_PERF_SCALE = '1e20'

                { Get-PerfLimit -BaseMs 3000 -Platform Linux 3>$null } | Should -Not -Throw
                Get-PerfLimit -BaseMs 3000 -Platform Linux 3>$null | Should -Be 3000
                { Assert-PerfLimit -Name 'X' -ElapsedMs 10 -BaseMs 3000 -Platform Linux 3>$null 6>$null } | Should -Not -Throw
            }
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
            $warnings = @(Assert-PerfLimit -Name 'X' -ElapsedMs 499 -BaseMs 500 -Platform Linux 3>&1 6>$null | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })

            $warnings.Count | Should -Be 0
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

# The base limits in Performance.Tests.ps1, read from the file (fast, no perf test runs). Eric approved
# these starting limits: Linux CI p90 times 1.5, rounded up to 100 ms. Old values: 500, 3000, 5000, 3000,
# 3000, 2500. Tuning them later is a change to this list and to Performance.Tests.ps1.
Describe "Base limits in Performance.Tests.ps1" -Tag "Core", "PerfLimits" {

    BeforeAll {
        $script:PerfFileText = Get-Content -Path $script:PerfFile -Raw

        # Read the Assert-PerfLimit calls with the PowerShell parser, so a call that is commented out
        # (with # or inside <# #>) is not a call. Each call gives its -Name and -BaseMs values.
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:PerfFile, [ref]$tokens, [ref]$parseErrors)
        $script:ParseErrorCount = @($parseErrors).Count
        $commands = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Assert-PerfLimit'
            }, $true)
        $script:Calls = @($commands | ForEach-Object {
            $elements = @($_.CommandElements)
            $found = @{}
            for ($i = 0; $i -lt $elements.Count; $i++) {
                if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst]) {
                    $parameter = $elements[$i]
                    $valueAst = if ($parameter.Argument) { $parameter.Argument } elseif ($i + 1 -lt $elements.Count) { $elements[$i + 1] } else { $null }
                    if ($valueAst -is [System.Management.Automation.Language.ConstantExpressionAst]) {
                        $found[$parameter.ParameterName] = $valueAst.Value
                    }
                }
            }
            [PSCustomObject]@{ Name = [string]$found['Name']; BaseMs = if ($null -ne $found['BaseMs']) { [int]$found['BaseMs'] } else { -1 } }
        })
        $script:Expected = @(
            @{ Name = 'Task discovery'; BaseMs = 100 }
            @{ Name = 'Single task execution'; BaseMs = 1000 }
            @{ Name = 'Full build pipeline'; BaseMs = 1000 }
            @{ Name = 'Dependency resolution'; BaseMs = 1100 }
            @{ Name = 'Multiple task execution'; BaseMs = 1100 }
            @{ Name = 'Task outline generation'; BaseMs = 800 }
        )
    }

    It "parses Performance.Tests.ps1 without errors and finds the calls" {
        $script:ParseErrorCount | Should -Be 0
        # Guard: finding nothing must not look like a pass
        $script:Calls.Count | Should -BeGreaterThan 0
        $script:Calls.Count | Should -Be $script:Expected.Count
    }

    It "checks every performance test with Assert-PerfLimit, in this order, with these exact names" {
        ($script:Calls.Name -join '|') | Should -BeExactly (@($script:Expected.Name) -join '|')
    }

    It "uses base limit <BaseMs> ms for '<Name>'" -ForEach @(
        @{ Name = 'Task discovery'; BaseMs = 100 }
        @{ Name = 'Single task execution'; BaseMs = 1000 }
        @{ Name = 'Full build pipeline'; BaseMs = 1000 }
        @{ Name = 'Dependency resolution'; BaseMs = 1100 }
        @{ Name = 'Multiple task execution'; BaseMs = 1100 }
        @{ Name = 'Task outline generation'; BaseMs = 800 }
    ) {
        $call = @($script:Calls | Where-Object { $_.Name -ceq $Name })
        $call.Count | Should -Be 1
        $call[0].BaseMs | Should -Be $BaseMs
    }

    # With BOLT_PERF_SCALE=2 the effective limits are 200, 2000, 2000, 2200, 2200 and 1600 ms
    It "doubles every base limit in the file when BOLT_PERF_SCALE is 2" {
        $saved = @{}
        foreach ($name in $script:PerfVars) { $saved[$name] = [Environment]::GetEnvironmentVariable($name); Set-PerfEnv -Name $name -Value $null }
        try {
            $env:BOLT_PERF_SCALE = '2'
            $limits = @($script:Calls | ForEach-Object { Get-PerfLimit -BaseMs $_.BaseMs -Platform Linux })
        } finally {
            foreach ($name in $script:PerfVars) { Set-PerfEnv -Name $name -Value $saved[$name] }
        }

        $limits | Should -Be @(200, 2000, 2000, 2200, 2200, 1600)
    }

    It "leaves no hard-coded time limit behind" {
        $script:PerfFileText | Should -Not -Match 'Should\s+-BeLessThan\s+\d{3,}'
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

        # Runs the perf tests with only the given variables set. Returns the exit code, the failed
        # count and the output (with the failure messages).
        function Invoke-PerfFile {
            param([hashtable]$Environment)

            foreach ($name in $script:PerfVars) { Set-PerfEnv -Name $name -Value $null }
            foreach ($key in $Environment.Keys) { Set-PerfEnv -Name $key -Value $Environment[$key] }
            try {
                # The path goes in single quotes, with each apostrophe in it doubled
                $quotedPath = $script:PerfFile.Replace("'", "''")
                $command = "`$r = Invoke-Pester -Path '$quotedPath' -PassThru -Output None; " +
                    "foreach (`$f in `$r.Failed) { Write-Host ('FAILMSG=' + `$f.ErrorRecord.Exception.Message) }; " +
                    "Write-Host ('FAILED=' + `$r.FailedCount); exit `$r.FailedCount"
                $output = (& ([Environment]::ProcessPath) -NoProfile -NonInteractive -Command $command 2>&1 | ForEach-Object { "$_" }) -join "`n"
                $exitCode = $LASTEXITCODE
            } finally {
                foreach ($name in $script:PerfVars) {
                    Set-PerfEnv -Name $name -Value $script:SavedPerfVars[$name]
                }
            }
            [PSCustomObject]@{
                ExitCode = $exitCode
                Failed   = if ($output -match 'FAILED=(\d+)') { [int]$Matches[1] } else { -1 }
                Output   = $output
            }
        }
    }

    AfterAll {
        foreach ($name in $script:PerfVars) {
            Set-PerfEnv -Name $name -Value $script:SavedPerfVars[$name]
        }
    }

    # An impossible limit (factor 0.0001) makes every test miss. By default that must not fail the run.
    It "only warns when a limit is missed and BOLT_PERF_ENFORCE is not set" {
        $r = Invoke-PerfFile -Environment @{ BOLT_PERF_SCALE = '0.0001' }

        $r.Failed | Should -Be 0
        $r.ExitCode | Should -Be 0
        $r.Output | Should -Match 'WARNING'
    }

    It "fails the run when a limit is missed and BOLT_PERF_ENFORCE is 1" {
        $r = Invoke-PerfFile -Environment @{ BOLT_PERF_SCALE = '0.0001'; BOLT_PERF_ENFORCE = '1' }

        $r.Failed | Should -BeGreaterThan 0
        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Match 'not under its limit'
    }
}
