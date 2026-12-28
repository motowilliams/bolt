#Requires -Version 7.0

# Tests for the Pester gates in .github/workflows/ci.yml (issue #220).
#
# Pester can fail a whole test file (a "container") without counting one failed test. For example, when
# a BeforeDiscovery block throws, Invoke-Pester -PassThru returns Result=Failed, Passed=0, Failed=0 and
# FailedContainersCount=1. A gate that checks only FailedCount lets CI stay green while a file of tests
# never ran. The rule:
#
#   - tests/PesterGate.ps1 defines Assert-PesterResult -Result <object> -Stage <string>.
#     The object is what Invoke-Pester -PassThru returns. The function returns nothing when the result is
#     clean. It throws (a terminating error) when ANY of these is true:
#         Result is 'Failed', FailedCount > 0, FailedContainersCount > 0, FailedBlocksCount > 0
#     NotRunCount and SkippedCount are NOT failures: the Core and Bicep-Tasks stages leave out tests by
#     tag, and some tests skip on some OSes.
#     A property that is missing or $null counts as 0 (and a missing Result is not 'Failed'). A $null
#     result object throws, because the gate cannot prove that anything ran.
#   - The message keeps the old wording. With -Stage 'Core' or 'Bicep-Tasks':
#         "<Stage> tests failed: <FailedCount> test(s)"
#     With -Stage 'Test suite':
#         "Test suite failed with <FailedCount> failure(s)"
#     When a container or a block failed, the same message continues with the counts, for example
#     ", 1 failed container(s), 0 failed block(s), result Failed", so a failed file is not reported as
#     "0 test(s)" alone.
#   - ci.yml dot-sources tests/PesterGate.ps1 and calls Assert-PesterResult on the result of each of its
#     three Invoke-Pester gates, in the same step. The stages are, in file order: Core, Bicep-Tasks,
#     Test suite. An uncaught throw ends a pwsh step with a non-zero exit code.
#
# The workflow is read as text with comments removed. No YAML module is needed. The behavior tests run
# Invoke-Pester in a child pwsh on throwaway test files in a unique folder under the temp directory.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:Helper = Join-Path -Path $PSScriptRoot -ChildPath 'PesterGate.ps1'
    $script:Workflow = Join-Path -Path $script:ProjectRoot -ChildPath '.github' | Join-Path -ChildPath 'workflows' | Join-Path -ChildPath 'ci.yml'

    if (Test-Path -Path $script:Helper) { . $script:Helper }

    # Fails with a clear reason when the helper is missing, so a red test names the real cause.
    function Assert-GateLoaded {
        Get-Command -Name Assert-PesterResult -ErrorAction SilentlyContinue |
            Should -Not -BeNullOrEmpty -Because 'tests/PesterGate.ps1 must define Assert-PesterResult'
    }

    # A plain object with the properties of the Invoke-Pester result that the gate reads.
    function New-PesterResult {
        param(
            [string]$Result = 'Passed', [int]$Failed = 0, [int]$Containers = 0, [int]$Blocks = 0,
            [int]$NotRun = 0, [int]$Skipped = 0
        )
        [PSCustomObject]@{
            Result = $Result; PassedCount = 10; FailedCount = $Failed; FailedContainersCount = $Containers
            FailedBlocksCount = $Blocks; NotRunCount = $NotRun; SkippedCount = $Skipped
        }
    }

    # The lines of the workflow without comments and without blank lines.
    function Get-WorkflowLine {
        param([string]$Path)
        foreach ($line in (Get-Content -Path $Path)) {
            $code = $line -replace '(^|\s)#.*$', ''
            if ($code.Trim().Length -gt 0) { $code.TrimEnd() }
        }
    }

    # The steps of the workflow that call Invoke-Pester: the variable that holds the result, the
    # dot-source line, and the Assert-PesterResult lines, with their line numbers inside the step.
    function Get-PesterGate {
        param([string[]]$Lines)
        $starts = @(0..($Lines.Count - 1) | Where-Object { $Lines[$_] -match '^\s*-\s+name:' })
        for ($s = 0; $s -lt $starts.Count; $s++) {
            $end = if ($s + 1 -lt $starts.Count) { $starts[$s + 1] - 1 } else { $Lines.Count - 1 }
            $step = @($Lines[$starts[$s]..$end])
            $calls = @(0..($step.Count - 1) | Where-Object { $step[$_] -match '\bInvoke-Pester\b' })
            foreach ($call in $calls) {
                $variable = if ($step[$call] -match '^\s*\$(\w+)\s*=\s*Invoke-Pester\b') { $Matches[1] } else { $null }
                $dot = @(0..($step.Count - 1) | Where-Object { $step[$_] -match '^\s*\.\s+.*PesterGate\.ps1' })
                $assert = @(0..($step.Count - 1) | Where-Object { $step[$_] -match '\bAssert-PesterResult\b' })
                [PSCustomObject]@{
                    Step = $step[0].Trim(); Call = $call; Variable = $variable
                    DotSource = $dot; AssertLines = $assert; Text = $step
                }
            }
        }
    }

    if (Test-Path -Path $script:Workflow) {
        $script:Lines = @(Get-WorkflowLine -Path $script:Workflow)
        $script:Gates = @(Get-PesterGate -Lines $script:Lines)
    }
}

Describe "ci.yml sends every Pester result through the gate helper" -Tag "Core", "Workflow" {

    It "has the helper file tests/PesterGate.ps1" {
        $script:Helper | Should -Exist
    }

    It "calls Invoke-Pester exactly three times (a new gate must be added to these tests)" {
        $script:Gates.Count | Should -Be 3
    }

    It "keeps the result of each Invoke-Pester call in a variable" {
        $script:Gates.Count | Should -Be 3
        @($script:Gates | Where-Object { -not $_.Variable }).Count | Should -Be 0 -Because 'a result that is not kept cannot be checked'
    }

    It "dot-sources tests/PesterGate.ps1 in the same step, before the Invoke-Pester call is checked" {
        $script:Gates.Count | Should -Be 3
        $missing = @($script:Gates | Where-Object { $_.DotSource.Count -eq 0 } | ForEach-Object { $_.Step })
        $missing | Should -BeNullOrEmpty -Because 'each step is its own shell, so each one has to dot-source the helper'
    }

    It "calls Assert-PesterResult with the result variable, after the Invoke-Pester call" {
        $script:Gates.Count | Should -Be 3
        $bad = @(foreach ($g in $script:Gates) {
                $ok = $false
                foreach ($i in $g.AssertLines) {
                    if ($i -gt $g.Call -and $g.Text[$i] -match "-Result\s+\`$$($g.Variable)\b") { $ok = $true }
                }
                if (-not $ok) { $g.Step }
            })
        $bad | Should -BeNullOrEmpty -Because 'every gate has to pass its own Invoke-Pester result to Assert-PesterResult'
    }

    It "names the stages Core, Bicep-Tasks and Test suite, in file order" {
        $script:Gates.Count | Should -Be 3
        $stages = @(foreach ($g in $script:Gates) {
                $line = $g.Text | Where-Object { $_ -match '\bAssert-PesterResult\b' } | Select-Object -First 1
                if ($line -match "-Stage\s+['""]([^'""]+)['""]") { $Matches[1] } else { '' }
            })
        $stages | Should -Be @('Core', 'Bicep-Tasks', 'Test suite')
    }

    It "dot-sources the helper before the first Assert-PesterResult in each step" {
        $script:Gates.Count | Should -Be 3
        $late = @($script:Gates | Where-Object {
                $_.DotSource.Count -eq 0 -or $_.AssertLines.Count -eq 0 -or ($_.DotSource | Measure-Object -Minimum).Minimum -gt ($_.AssertLines | Measure-Object -Minimum).Minimum
            } | ForEach-Object { $_.Step })
        $late | Should -BeNullOrEmpty
    }
}

Describe "Assert-PesterResult" -Tag "Core", "Workflow" {

    It "returns nothing for a clean result" {
        Assert-GateLoaded
        { Assert-PesterResult -Result (New-PesterResult) -Stage 'Core' } | Should -Not -Throw
        Assert-PesterResult -Result (New-PesterResult) -Stage 'Core' | Should -BeNullOrEmpty
    }

    It "throws when Result is Failed, even with 0 failed tests, containers and blocks" {
        Assert-GateLoaded
        { Assert-PesterResult -Result (New-PesterResult -Result 'Failed') -Stage 'Core' } | Should -Throw
    }

    It "throws when FailedCount is above 0 and keeps the old message for <Stage>" -ForEach @(
        @{ Stage = 'Core'; Expected = 'Core tests failed: 3 test(s)' }
        @{ Stage = 'Bicep-Tasks'; Expected = 'Bicep-Tasks tests failed: 3 test(s)' }
        @{ Stage = 'Test suite'; Expected = 'Test suite failed with 3 failure(s)' }
    ) {
        Assert-GateLoaded
        { Assert-PesterResult -Result (New-PesterResult -Result 'Failed' -Failed 3) -Stage $Stage } | Should -Throw -ExpectedMessage "*$Expected*"
    }

    It "throws when FailedCount is above 0 even if Result says Passed" {
        Assert-GateLoaded
        { Assert-PesterResult -Result (New-PesterResult -Failed 1) -Stage 'Core' } | Should -Throw -ExpectedMessage '*Core tests failed: 1 test(s)*'
    }

    It "throws when a container failed, with 0 failed tests, and says so in the message" {
        Assert-GateLoaded
        $thrown = $null
        try { Assert-PesterResult -Result (New-PesterResult -Containers 1) -Stage 'Core' } catch { $thrown = $_.Exception.Message }
        $thrown | Should -Not -BeNullOrEmpty -Because 'a failed container with 0 failed tests must fail the gate'
        $thrown | Should -BeLike '*Core tests failed: 0 test(s)*'
        $thrown | Should -BeLike '*1 failed container(s)*'
    }

    It "throws when a block failed, with 0 failed tests, and says so in the message" {
        Assert-GateLoaded
        $thrown = $null
        try { Assert-PesterResult -Result (New-PesterResult -Blocks 2) -Stage 'Bicep-Tasks' } catch { $thrown = $_.Exception.Message }
        $thrown | Should -Not -BeNullOrEmpty -Because 'a failed block with 0 failed tests must fail the gate'
        $thrown | Should -BeLike '*Bicep-Tasks tests failed: 0 test(s)*'
        $thrown | Should -BeLike '*2 failed block(s)*'
    }

    It "does not fail on NotRun or Skipped tests (tag filters and OS skips are normal)" {
        Assert-GateLoaded
        { Assert-PesterResult -Result (New-PesterResult -NotRun 260 -Skipped 7) -Stage 'Core' } | Should -Not -Throw
        { Assert-PesterResult -Result (New-PesterResult -NotRun 500) -Stage 'Bicep-Tasks' } | Should -Not -Throw
        { Assert-PesterResult -Result (New-PesterResult -Skipped 20) -Stage 'Test suite' } | Should -Not -Throw
    }

    It "does not fail when Result is NotRun and nothing failed" {
        Assert-GateLoaded
        { Assert-PesterResult -Result (New-PesterResult -Result 'NotRun') -Stage 'Core' } | Should -Not -Throw
    }

    It "treats a missing or null property as 0" {
        Assert-GateLoaded
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Passed' }) -Stage 'Core' } | Should -Not -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = $null; FailedCount = $null; FailedContainersCount = $null; FailedBlocksCount = $null }) -Stage 'Core' } | Should -Not -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{}) -Stage 'Core' } | Should -Not -Throw
    }

    It "still fails on a real failure when the other properties are missing" {
        Assert-GateLoaded
        { Assert-PesterResult -Result ([PSCustomObject]@{ FailedContainersCount = 1 }) -Stage 'Core' } | Should -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ FailedBlocksCount = 1 }) -Stage 'Core' } | Should -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Failed' }) -Stage 'Core' } | Should -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ FailedCount = 1 }) -Stage 'Core' } | Should -Throw
    }

    It "throws with a clear message when there is no result object" {
        Assert-GateLoaded
        { Assert-PesterResult -Result $null -Stage 'Core' } | Should -Throw -ExpectedMessage '*Core*'
    }
}

Describe "The gate on real Invoke-Pester results" -Tag "Core", "Workflow" {

    BeforeAll {
        # A unique folder under the temp directory. Only this folder is deleted, in AfterAll.
        $script:Scratch = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-pestergate-$(Get-Random)"
        New-Item -ItemType Directory -Path $script:Scratch | Out-Null

        Set-Content -Path (Join-Path -Path $script:Scratch -ChildPath 'Healthy.Tests.ps1') -Value @'
Describe 'healthy' { It 'passes' { $true | Should -BeTrue } }
'@
        Set-Content -Path (Join-Path -Path $script:Scratch -ChildPath 'OneFailure.Tests.ps1') -Value @'
Describe 'one failure' { It 'fails' { $true | Should -BeFalse } }
'@
        Set-Content -Path (Join-Path -Path $script:Scratch -ChildPath 'BrokenDiscovery.Tests.ps1') -Value @'
BeforeDiscovery { throw 'discovery broke on purpose' }
Describe 'never runs' { It 'never runs' { $true | Should -BeTrue } }
'@
        Set-Content -Path (Join-Path -Path $script:Scratch -ChildPath 'BrokenBlock.Tests.ps1') -Value @'
Describe 'block that breaks' { BeforeAll { throw 'setup broke on purpose' } It 'cannot run' { $true | Should -BeTrue } }
'@

        # The child: run Pester on one file, hand the result to the gate. No catch, so a throw means a
        # non-zero exit code, as in a CI step.
        $script:Runner = Join-Path -Path $script:Scratch -ChildPath 'run.ps1'
        Set-Content -Path $script:Runner -Value @'
param([string]$TestFile, [string]$Helper, [string]$Stage = 'Core')
$ErrorActionPreference = 'Stop'
. $Helper
$result = Invoke-Pester -Path $TestFile -PassThru -Output None
"RESULT=$($result.Result) FAILED=$($result.FailedCount) CONTAINERS=$($result.FailedContainersCount) BLOCKS=$($result.FailedBlocksCount)"
Assert-PesterResult -Result $result -Stage $Stage
'@

        function Invoke-GateChild {
            param([string]$File, [string]$Stage = 'Core')
            $path = Join-Path -Path $script:Scratch -ChildPath $File
            $output = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -File $script:Runner -TestFile $path -Helper $script:Helper -Stage $Stage 2>&1 | Out-String
            [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = $output }
        }
    }

    AfterAll {
        # Delete only the folder made above, and only if it is a bolt-pestergate-* folder under temp.
        $tempRoot = [System.IO.Path]::GetTempPath()
        if ($script:Scratch -and $script:Scratch.StartsWith($tempRoot) -and (Split-Path -Path $script:Scratch -Leaf) -like 'bolt-pestergate-*') {
            Write-Host "Deleting $($script:Scratch)"
            Remove-Item -Path $script:Scratch -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It "exits 0 for a healthy test file" {
        Assert-GateLoaded
        $run = Invoke-GateChild -File 'Healthy.Tests.ps1'
        $run.Output | Should -Match 'RESULT=Passed FAILED=0 CONTAINERS=0'
        $run.ExitCode | Should -Be 0 -Because $run.Output
    }

    It "exits non-zero for a test file with one failing test" {
        Assert-GateLoaded
        $run = Invoke-GateChild -File 'OneFailure.Tests.ps1'
        $run.Output | Should -Match 'FAILED=1'
        $run.ExitCode | Should -Not -Be 0
        $run.Output | Should -Match 'Core tests failed: 1 test\(s\)'
    }

    It "exits non-zero when BeforeDiscovery throws (Result Failed, 0 failed tests, 1 failed container)" {
        Assert-GateLoaded
        $run = Invoke-GateChild -File 'BrokenDiscovery.Tests.ps1'
        $run.Output | Should -Match 'RESULT=Failed FAILED=0 CONTAINERS=1' -Because 'this is the case the old FailedCount gate misses'
        $run.ExitCode | Should -Not -Be 0
        $run.Output | Should -Match 'Core tests failed: 0 test\(s\)'
    }

    It "exits non-zero when a block fails in BeforeAll" {
        Assert-GateLoaded
        $run = Invoke-GateChild -File 'BrokenBlock.Tests.ps1' -Stage 'Test suite'
        $run.ExitCode | Should -Not -Be 0 -Because $run.Output
        $run.Output | Should -Match 'Test suite failed with'
    }

    It "does not pass the broken file with the old FailedCount check (proof that the case is real)" {
        $path = Join-Path -Path $script:Scratch -ChildPath 'BrokenDiscovery.Tests.ps1'
        $old = & ([Environment]::ProcessPath) -NoProfile -NonInteractive -Command "`$r = Invoke-Pester -Path '$($path -replace "'", "''")' -PassThru -Output None; `$r.FailedCount -gt 0"
        ($old | Select-Object -Last 1) | Should -Be 'False' -Because 'the old gate would let this broken file pass; if this ever changes, the gate tests need a new example'
    }
}
