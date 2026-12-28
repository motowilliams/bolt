#Requires -Version 7.0

# Tests for the Pester gates in .github/workflows/ci.yml (issue #220).
#
# Pester can fail a whole test file (a "container") without counting one failed test. For example, when
# a BeforeDiscovery block throws, Invoke-Pester -PassThru returns Result=Failed, Passed=0, Failed=0 and
# FailedContainersCount=1. A gate that checks only FailedCount does not see that. The old gates usually
# still failed the step, through Pester's exit code (LASTEXITCODE, which the Actions pwsh wrapper exits
# with). That is a side effect that a later native command can reset. The explicit gate below makes the
# failure explicit, with a clear message. The rule:
#
#   - tests/PesterGate.ps1 defines Assert-PesterResult -Result <object> -Stage <string>.
#     The object is what Invoke-Pester -PassThru returns. The function returns nothing when the result is
#     clean. It throws (a terminating error) when ANY of these is true:
#         Result is 'Failed', FailedCount > 0, FailedContainersCount > 0, FailedBlocksCount > 0
#     NotRunCount and SkippedCount are NOT failures: the Core and Bicep-Tasks stages leave out tests by
#     tag, and some tests skip on some OSes.
#     On an object that has a Result property, a count that is missing or $null counts as 0 (and a $null
#     Result is not 'Failed'). The gate fails closed on anything that is not a Pester result: a $null
#     object, an object with no Result property (an empty object), a plain string, or an array of
#     results all throw, with the stage name in the message, because the gate cannot prove that
#     anything ran.
#   - Why this is hardening: with the old FailedCount check, a failed container did not turn the CI
#     step red through the check itself. The step ended red only because Pester sets the exit code and
#     the pwsh step wrapper exits with it. The gate now fails on its own, does not depend on that side
#     effect, and gives a clear message.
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
#   - Each gate line, trimmed, is EXACTLY:  Assert-PesterResult -Result $<variable> -Stage '<Stage>'
#     with nothing else on the line, and it is not inside a block (try, if and so on). Those three steps
#     have no continue-on-error and no step-level if: key, so nothing can skip the gate or hide its
#     throw.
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

    # Problems with one gate step. $Text is the step (from its "- name:" line to the next step), $Variable
    # holds the Invoke-Pester result. Returns one string per problem; no output means the step is fine.
    function Get-GateProblem {
        param([string[]]$Text, [string]$Variable, [string]$Stage)
        $expected = "Assert-PesterResult -Result `$$Variable -Stage '$Stage'"
        $found = @(0..($Text.Count - 1) | Where-Object { $Text[$_] -match '\bAssert-PesterResult\b' })
        if ($found.Count -ne 1) { "expected exactly one Assert-PesterResult line, found $($found.Count)" }
        foreach ($i in $found) {
            if ($Text[$i].Trim() -cne $expected) { "the gate line is not exactly: $expected (found: $($Text[$i].Trim()))" }
        }
        if (@($Text | Where-Object { $_ -match '^\s*(-\s+)?continue-on-error\s*:' }).Count -gt 0) { 'the step has continue-on-error' }
        if (@($Text | Where-Object { $_ -match '^\s*(-\s+)?if\s*:' }).Count -gt 0) { 'the step has an if: key' }
        if (@($Text | Where-Object { $_ -match '\b(try|catch|trap)\b' }).Count -gt 0) { 'the step uses try, catch or trap' }
        # Brace depth just before the gate line, counted from the run: line. 0 means the gate line is at the
        # top level of the script. Expressions such as ${{ matrix.os }} are removed first.
        $run = @(0..($Text.Count - 1) | Where-Object { $Text[$_] -match '^\s*run\s*:' })
        if ($run.Count -eq 0) { 'the step has no run: key' }
        elseif ($Text[$run[0]] -notmatch '^\s*run\s*:\s*\|\s*$') { 'the run: key is not a literal block (run: |)' }
        if ($run.Count -gt 0 -and $found.Count -gt 0) {
            $early = @($run[0]..($found[0] - 1) | Where-Object { $_ -gt $run[0] -and $Text[$_] -match '(^\s*|;\s*)(exit|return)\b' })
            if ($early.Count -gt 0) { 'an exit or return comes before the gate line' }
        }
        if ($run.Count -gt 0 -and $found.Count -gt 0) {
            $depth = 0
            for ($n = $run[0] + 1; $n -lt $found[0]; $n++) {
                $flat = $Text[$n] -replace '\$\{\{.*?\}\}', ''
                $depth += ([regex]::Matches($flat, '\{')).Count - ([regex]::Matches($flat, '\}')).Count
            }
            if ($depth -ne 0) { "the gate line is inside a block (brace depth $depth)" }
        }
    }

    # Problems with the job itself: the lines between "  <Job>:" and its "steps:" key must not hold
    # continue-on-error or an if: key, because either one can hide or skip every gate in the job.
    function Get-JobProblem {
        param([string[]]$Lines, [string]$Job)
        $start = @(0..($Lines.Count - 1) | Where-Object { $Lines[$_] -match "^  $([regex]::Escape($Job))\s*:\s*$" })
        if ($start.Count -ne 1) { "expected exactly one job named $Job, found $($start.Count)"; return }
        $steps = @($start[0]..($Lines.Count - 1) | Where-Object { $_ -gt $start[0] -and $Lines[$_] -match '^    steps\s*:' })
        if ($steps.Count -eq 0) { "the job $Job has no steps: key"; return }
        $header = @($Lines[($start[0] + 1)..($steps[0] - 1)])
        if (@($header | Where-Object { $_ -match '^\s*continue-on-error\s*:' }).Count -gt 0) { "the job $Job has continue-on-error" }
        if (@($header | Where-Object { $_ -match '^\s*if\s*:' }).Count -gt 0) { "the job $Job has an if: key" }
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

    It "dot-sources tests/PesterGate.ps1 in the same step as each Invoke-Pester call (presence only; order is checked below)" {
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

    It "has an exact, unconditional gate line in the <Stage> step" -ForEach @(
        @{ Index = 0; Stage = 'Core' }
        @{ Index = 1; Stage = 'Bicep-Tasks' }
        @{ Index = 2; Stage = 'Test suite' }
    ) {
        $script:Gates.Count | Should -Be 3
        $gate = $script:Gates[$Index]
        $gate.Variable | Should -Not -BeNullOrEmpty
        $problems = @(Get-GateProblem -Text $gate.Text -Variable $gate.Variable -Stage $Stage)
        $problems | Should -BeNullOrEmpty -Because "the gate line must be exactly: Assert-PesterResult -Result `$$($gate.Variable) -Stage '$Stage'"
    }

    It "has no continue-on-error and no if: key on the test job" {
        @(Get-JobProblem -Lines $script:Lines -Job 'test') | Should -BeNullOrEmpty
    }
}

Describe "The job checker (guards for the job level test)" -Tag "Core", "Workflow" {

    It "accepts a job with neither key" {
        $lines = @('jobs:', '  test:', '    runs-on: ubuntu-latest', '    steps:', '      - name: a')
        @(Get-JobProblem -Lines $lines -Job 'test') | Should -BeNullOrEmpty
    }

    It "rejects <Name>" -ForEach @(
        @{ Name = 'continue-on-error on the job'; Key = '    continue-on-error: true'; Needle = 'continue-on-error' }
        @{ Name = 'an if: key on the job'; Key = '    if: github.event_name == ''push'''; Needle = 'if: key' }
    ) {
        $lines = @('jobs:', '  test:', $Key, '    runs-on: ubuntu-latest', '    steps:', '      - name: a')
        (@(Get-JobProblem -Lines $lines -Job 'test') -join '; ') | Should -BeLike "*$Needle*"
    }

    It "does not mistake a step-level key for a job-level key" {
        $lines = @('jobs:', '  test:', '    runs-on: ubuntu-latest', '    steps:', '      - name: a', '        if: always()')
        @(Get-JobProblem -Lines $lines -Job 'test') | Should -BeNullOrEmpty
    }
}

Describe "The gate step checker (guards for the exact gate line tests)" -Tag "Core", "Workflow" {

    It "accepts a good step, also with a balanced if inside an expression" {
        $good = @'
- name: Run
  shell: pwsh
  run: |
    . ./tests/PesterGate.ps1
    $r = Invoke-Pester -Tag Core -PassThru
    Write-Host "Failed: $(if ($r.FailedCount -gt 0) { 'Red' } else { 'Green' }) ${{ matrix.os }}"
    Assert-PesterResult -Result $r -Stage 'Core'
'@ -split '\r?\n'
        @(Get-GateProblem -Text $good -Variable 'r' -Stage 'Core') | Should -BeNullOrEmpty
    }

    It "rejects <Name>" -ForEach @(
        @{ Name = 'an if around the gate line on one line'; Needle = 'not exactly'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    if ($false) { Assert-PesterResult -Result $r -Stage 'Core' }
'@
        }
        @{ Name = 'a try and catch around the gate line'; Needle = 'try, catch or trap'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    try {
      Assert-PesterResult -Result $r -Stage 'Core'
    } catch { Write-Host 'ignored' }
'@
        }
        @{ Name = 'a multi-line if block around the gate line'; Needle = 'inside a block'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    if ($env:SKIP_GATE -ne '1') {
      Assert-PesterResult -Result $r -Stage 'Core'
    }
'@
        }
        @{ Name = '-ErrorAction on the gate line'; Needle = 'not exactly'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $r -Stage 'Core' -ErrorAction SilentlyContinue
'@
        }
        @{ Name = 'continue-on-error on the step'; Needle = 'continue-on-error'; Text = @'
- name: Run
  continue-on-error: true
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $r -Stage 'Core'
'@
        }
        @{ Name = 'an if: key on the step'; Needle = 'if: key'; Text = @'
- name: Run
  if: always()
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $r -Stage 'Core'
'@
        }
        @{ Name = 'the wrong variable'; Needle = 'not exactly'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $other -Stage 'Core'
'@
        }
        @{ Name = 'the wrong stage'; Needle = 'not exactly'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $r -Stage 'Bicep-Tasks'
'@
        }
        @{ Name = 'a folded run: > block'; Needle = 'literal block'; Text = @'
- name: Run
  run: >
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $r -Stage 'Core'
'@
        }
        @{ Name = 'a run: |- block'; Needle = 'literal block'; Text = @'
- name: Run
  run: |-
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $r -Stage 'Core'
'@
        }
        @{ Name = 'an exit before the gate line'; Needle = 'exit or return'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    exit 0
    Assert-PesterResult -Result $r -Stage 'Core'
'@
        }
        @{ Name = 'a return after a semicolon before the gate line'; Needle = 'exit or return'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru; return
    Assert-PesterResult -Result $r -Stage 'Core'
'@
        }
        @{ Name = 'no gate line'; Needle = 'exactly one Assert-PesterResult'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
'@
        }
        @{ Name = 'two gate lines'; Needle = 'exactly one Assert-PesterResult'; Text = @'
- name: Run
  run: |
    $r = Invoke-Pester -Tag Core -PassThru
    Assert-PesterResult -Result $r -Stage 'Core'
    Assert-PesterResult -Result $r -Stage 'Core'
'@
        }
    ) {
        $problems = @(Get-GateProblem -Text ($Text -split '\r?\n') -Variable 'r' -Stage 'Core')
        $problems.Count | Should -BeGreaterThan 0
        ($problems -join '; ') | Should -BeLike "*$Needle*"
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
    }

    It "still fails on a real failure when the other properties are missing" {
        Assert-GateLoaded
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Passed'; FailedContainersCount = 1 }) -Stage 'Core' } | Should -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Passed'; FailedBlocksCount = 1 }) -Stage 'Core' } | Should -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Failed' }) -Stage 'Core' } | Should -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Passed'; FailedCount = 1 }) -Stage 'Core' } | Should -Throw
    }

    It "throws with the stage and a no-result reason when there is no result object" {
        Assert-GateLoaded
        $thrown = $null
        try { Assert-PesterResult -Result $null -Stage 'Core' } catch { $thrown = $_.Exception.Message }
        $thrown | Should -Not -BeNullOrEmpty -Because 'a null result proves nothing ran'
        $thrown | Should -BeLike 'Core tests failed:*' -Because 'the message starts with the stage, like the other failures'
        $thrown | Should -Match 'no .*result' -Because 'there is no count to show, so the message has to say the result is missing'
    }

    # The gate fails closed: only an object with a Result property is judged. These are not Pester results.
    It "throws, with the stage in the message, for <Name> (not a Pester result)" -ForEach @(
        @{ Name = 'an empty object'; Value = [PSCustomObject]@{} }
        @{ Name = 'a plain string'; Value = 'Passed' }
        @{ Name = 'an array of two results where one is Failed'; Value = @(
                [PSCustomObject]@{ Result = 'Passed'; FailedCount = 0; FailedContainersCount = 0; FailedBlocksCount = 0 }
                [PSCustomObject]@{ Result = 'Failed'; FailedCount = 2; FailedContainersCount = 1; FailedBlocksCount = 0 }
            )
        }
    ) {
        Assert-GateLoaded
        { Assert-PesterResult -Result $Value -Stage 'Bicep-Tasks' } | Should -Throw -ExpectedMessage '*Bicep-Tasks*'
    }

    # A string or a list that carries a Result note property (and zero counts) looks like a clean result.
    # Each one needs its own check, so dropping only one of the two checks turns a test red.
    It "throws for a string that has a Result note property and zero counts" {
        Assert-GateLoaded
        $value = 'Passed' | Add-Member -NotePropertyMembers @{ Result = 'Passed'; FailedCount = 0; FailedContainersCount = 0; FailedBlocksCount = 0 } -PassThru
        { Assert-PesterResult -Result $value -Stage 'Core' } | Should -Throw -ExpectedMessage '*Core*'
    }

    It "throws for a list that has a Result note property and zero counts" {
        Assert-GateLoaded
        $value = [System.Collections.Generic.List[object]]::new()
        $value.Add('x')
        # -InputObject: piping a list would add the property to its items, not to the list.
        Add-Member -InputObject $value -NotePropertyMembers @{ Result = 'Passed'; FailedCount = 0; FailedContainersCount = 0; FailedBlocksCount = 0 }
        { Assert-PesterResult -Result $value -Stage 'Core' } | Should -Throw -ExpectedMessage '*Core*'
    }

    It "still judges an object with a Result property the same way (clean passes, Failed fails)" {
        Assert-GateLoaded
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Passed' }) -Stage 'Core' } | Should -Not -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'NotRun'; NotRunCount = 9 }) -Stage 'Core' } | Should -Not -Throw
        { Assert-PesterResult -Result ([PSCustomObject]@{ Result = 'Failed' }) -Stage 'Core' } | Should -Throw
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

    It "shows that the old FailedCount check is False for a file Pester reports as Result Failed with 1 failed container" {
        $path = Join-Path -Path $script:Scratch -ChildPath 'BrokenDiscovery.Tests.ps1'
        $command = @'
$r = Invoke-Pester -Path '__PATH__' -PassThru -Output None
"RESULT=$($r.Result) FAILED=$($r.FailedCount) CONTAINERS=$($r.FailedContainersCount)"
$r.FailedCount -gt 0
'@.Replace('__PATH__', ($path -replace "'", "''"))
        $old = @(& ([Environment]::ProcessPath) -NoProfile -NonInteractive -Command $command 2>&1 | ForEach-Object { "$_" })
        # Without this line the test could pass when the child never ran Pester.
        ($old -join "`n") | Should -Match 'RESULT=Failed FAILED=0 CONTAINERS=1' -Because 'the child has to really run Pester and see the failed container'
        ($old | Select-Object -Last 1) | Should -Be 'False' -Because 'the old check looks only at FailedCount, so it does not see this file fail; if this ever changes, the gate tests need a new example'
    }
}
