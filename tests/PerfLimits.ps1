#Requires -Version 7.0

<#
.SYNOPSIS
    Helpers for the time limits in tests/Performance.Tests.ps1 (issue #207).
.DESCRIPTION
    Each performance test has a base limit in ms. A factor from the environment scales it, so CI
    can tune the limits from GitHub repository variables, with no commit:

      BOLT_PERF_SCALE_WINDOWS, BOLT_PERF_SCALE_LINUX, BOLT_PERF_SCALE_MACOS
          The factor for that OS only. It wins over the shared factor.
      BOLT_PERF_SCALE
          The shared factor, for every OS without a factor of its own.
      BOLT_PERF_ENFORCE
          1 or true: a missed limit fails the test. Anything else, or unset: it only warns.

    With nothing set, the factor is 1.0 and the base limits apply. An empty or whitespace-only
    variable counts as unset. A value must be a finite number greater than 0 and at most 1000
    (1000 is allowed, anything above it is not). Any other value gets a warning and is skipped,
    so the next variable in the order is used, or 1.0.
    The warning names the variable and the length of its value, never the value itself: a value
    with a newline and "::warning::" could otherwise inject a workflow command into the CI log.
    tests/PerfLimits.Tests.ps1 is the contract for these helpers.
#>

function Get-PerfScale {
    [CmdletBinding()]
    [OutputType([double])]
    param(
        [ValidateSet('Windows', 'Linux', 'macOS')]
        [string]$Platform = $(if ($IsWindows) { 'Windows' } elseif ($IsMacOS) { 'macOS' } else { 'Linux' })
    )

    # The largest factor allowed. A larger one makes the limits meaningless, and a huge one
    # (1e20) would overflow the [long] limit in Get-PerfLimit.
    $maxScale = 1000

    $names = @("BOLT_PERF_SCALE_$($Platform.ToUpperInvariant())", 'BOLT_PERF_SCALE')
    foreach ($name in $names) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ([string]::IsNullOrWhiteSpace($value)) {
            continue
        }

        # Invariant culture, so '1.5' means one and a half on every machine
        $scale = 0.0
        $parsed = [double]::TryParse($value.Trim(), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$scale)
        if ($parsed -and -not [double]::IsNaN($scale) -and -not [double]::IsInfinity($scale) -and $scale -gt 0 -and $scale -le $maxScale) {
            return $scale
        }

        # Never print the value: see the header
        Write-Warning "Ignoring ${name} (a value of length $($value.Length)): it must be a number greater than 0 and at most $($maxScale), such as 1.5."
    }

    return 1.0
}

function Get-PerfLimit {
    [CmdletBinding()]
    [OutputType([long])]
    param(
        [Parameter(Mandatory)]
        [int]$BaseMs,

        [ValidateSet('Windows', 'Linux', 'macOS')]
        [string]$Platform = $(if ($IsWindows) { 'Windows' } elseif ($IsMacOS) { 'macOS' } else { 'Linux' })
    )

    $scale = Get-PerfScale -Platform $Platform
    # Round to 6 decimals first, so floating-point noise (3000 * 1.1 = 3300.0000000000005)
    # does not add a millisecond. Then round up to a whole millisecond.
    return [long][math]::Ceiling([math]::Round($BaseMs * $scale, 6))
}

function Assert-PerfLimit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [long]$ElapsedMs,

        [Parameter(Mandatory)]
        [int]$BaseMs,

        [ValidateSet('Windows', 'Linux', 'macOS')]
        [string]$Platform = $(if ($IsWindows) { 'Windows' } elseif ($IsMacOS) { 'macOS' } else { 'Linux' })
    )

    $limit = Get-PerfLimit -BaseMs $BaseMs -Platform $Platform
    Write-Host "${Name}: $ElapsedMs ms (limit $limit ms)" -ForegroundColor Cyan

    # Same rule as Should -BeLessThan: a time equal to the limit is a miss
    if ($ElapsedMs -lt $limit) {
        return
    }

    $message = "$Name took $ElapsedMs ms, which is not under its limit of $limit ms."
    if ("$env:BOLT_PERF_ENFORCE".Trim() -in @('1', 'true')) {
        throw $message
    }
    Write-Warning "$message Set BOLT_PERF_ENFORCE=1 to fail the test instead."
}
