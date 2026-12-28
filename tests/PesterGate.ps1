#Requires -Version 7.0

# The Pester gate used by .github/workflows/ci.yml (issue #220).
#
# Invoke-Pester -PassThru can report a failed test file (a container) or a failed block with
# FailedCount 0, so an explicit FailedCount check alone misses failed containers and blocks. The CI
# step usually still fails, because Pester sets the exit code and the pwsh step exits with it. That is
# a side effect, and a later native command in the same step can reset it. This gate makes the
# failure explicit and gives a clear message.
#
# Assert-PesterResult throws when the result is Failed or any failed count is above 0. NotRun and
# Skipped tests are not failures. It also throws for anything that is not one Pester result (null, an
# array, a string, an object with no Result property), because then nothing proves the tests ran.
#
# Usage, in the same pwsh step as the Invoke-Pester call:
#   . ./tests/PesterGate.ps1
#   $coreResult = Invoke-Pester -Tag Core -PassThru
#   Assert-PesterResult -Result $coreResult -Stage 'Core'

function Assert-PesterResult {
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$Result,

        [Parameter(Mandatory = $true)]
        [string]$Stage
    )

    if ($null -eq $Result) {
        throw "$Stage tests failed: no Pester result, so nothing proves the tests ran"
    }

    # Fail closed: judge only a single object that has a Result property.
    if ($Result -is [string] -or $Result -is [System.Collections.IEnumerable] -or
        $null -eq $Result.PSObject.Properties['Result']) {
        throw "$Stage tests failed: the value is not a single Pester result, so nothing proves the tests ran"
    }

    # Once Result exists, a missing or null property counts as 0 (or, for Result, as not 'Failed').
    $read = {
        param([string]$Name)
        $property = $Result.PSObject.Properties[$Name]
        if ($null -eq $property -or $null -eq $property.Value) { return $null }
        $property.Value
    }

    $outcome = & $read 'Result'
    $failed = [int](& $read 'FailedCount')
    $containers = [int](& $read 'FailedContainersCount')
    $blocks = [int](& $read 'FailedBlocksCount')

    if ($outcome -ne 'Failed' -and $failed -eq 0 -and $containers -eq 0 -and $blocks -eq 0) {
        return
    }

    $message = if ($Stage -eq 'Test suite') {
        "Test suite failed with $failed failure(s)"
    }
    else {
        "$Stage tests failed: $failed test(s)"
    }

    if ($failed -eq 0 -or $containers -gt 0 -or $blocks -gt 0) {
        $message += ", $containers failed container(s), $blocks failed block(s), result $outcome"
    }

    throw $message
}
