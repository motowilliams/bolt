#Requires -Version 7.0

# Tests for arguments that follow the task names on the bolt.ps1 command line (#137).
#
# ADR 0006: Bolt does not pass named arguments to tasks. bolt.ps1 collects leftover arguments
# in a string array and splats it, and splatting a string array binds by position. So
# `bolt.ps1 probe -Environment prod -Force` used to set $Environment to the text "-Environment"
# and pass the rest on as extra positional values, with no error. A task run in CI could then
# use a wrong value silently.
# Bolt now stops with an error that points to bolt.settings.json and environment variables.
#
# Each test runs real bolt.ps1 in a child PowerShell, in its own scratch folder with its own
# copy of bolt.ps1 and a probe task, so no task files land in the repository.

BeforeAll {
    $script:BoltScript = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'bolt.ps1'
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Root = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-args-$(Get-Random)"
    New-Item -ItemType Directory -Path $script:Root -Force | Out-Null

    # Runs bolt.ps1 in a fresh project that has an Invoke-Probe.ps1 task. Returns the exit code,
    # the output, and what the task received (it writes its parameters to a marker file when it runs).
    function Invoke-BoltProbe {
        [CmdletBinding()]
        param([string[]]$BoltArguments)

        $dir = Join-Path -Path $script:Root -ChildPath "case_$(Get-Random)"
        $build = Join-Path -Path $dir -ChildPath '.build'
        New-Item -ItemType Directory -Path $build -Force | Out-Null
        Copy-Item -Path $script:BoltScript -Destination $dir
        $marker = Join-Path -Path $dir -ChildPath 'probe-ran.txt'
        $taskBody = @'
# TASK: probe
# DESCRIPTION: Records the arguments it receives
# DEPENDS: prep
param([string]$Environment = 'none', [switch]$Force)
Set-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'probe-ran.txt') -Value "Environment=[$Environment] Force=[$Force]"
exit 0
'@
        Set-Content -Path (Join-Path -Path $build -ChildPath 'Invoke-Probe.ps1') -Value $taskBody -Encoding UTF8
        $prepBody = @'
# TASK: prep
# DESCRIPTION: Dependency of probe, records that it ran
Set-Content -Path (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'prep-ran.txt') -Value 'ran'
exit 0
'@
        Set-Content -Path (Join-Path -Path $build -ChildPath 'Invoke-Prep.ps1') -Value $prepBody -Encoding UTF8

        Push-Location -Path $dir
        try {
            $output = (& $script:Pwsh -NoProfile -File (Join-Path -Path $dir -ChildPath 'bolt.ps1') @BoltArguments 2>&1 | Out-String)
            $code = $LASTEXITCODE
        } finally {
            Pop-Location
        }

        [PSCustomObject]@{
            ExitCode = $code
            # PowerShell wraps a long error message at the terminal width on Linux and macOS,
            # which can split a phrase across lines and adds a '|' gutter. Collapse the whitespace here
            # and match phrases with \W+ between the words.
            Output   = ($output -replace '\s+', ' ')
            TaskRan  = (Test-Path -Path $marker)
            PrepRan  = (Test-Path -Path (Join-Path -Path $dir -ChildPath 'prep-ran.txt'))
            Received = $(if (Test-Path -Path $marker) { (Get-Content -Path $marker -Raw).Trim() } else { '' })
        }
    }
}

AfterAll {
    if (Test-Path -Path $script:Root) {
        Remove-Item -Path $script:Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "Arguments after the task names" -Tag "Core" {

    Context "named arguments" {

        It "stops with an error and does not run the task" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', '-Environment', 'prod', '-Force')

            $r.ExitCode | Should -Not -Be 0
            $r.TaskRan | Should -BeFalse
        }

        It "names the argument it rejected" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', '-Environment', 'prod')

            $r.Output | Should -Match '-Environment'
        }

        It "points to bolt.settings.json and environment variables" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', '-Environment', 'prod')

            $r.Output | Should -Match 'bolt\.settings\.json'
            $r.Output | Should -Match 'environment\W+variable'
        }

        It "runs neither the task nor its dependency" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', '-Environment', 'prod')

            $r.TaskRan | Should -BeFalse
            $r.PrepRan | Should -BeFalse
        }

        It "rejects a double-dash argument" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', '--force')

            $r.ExitCode | Should -Not -Be 0
            $r.TaskRan | Should -BeFalse
        }

        It "rejects a named argument placed before the task names" {
            $r = Invoke-BoltProbe -BoltArguments @('-Environment', 'prod', 'probe')

            $r.ExitCode | Should -Not -Be 0
            $r.TaskRan | Should -BeFalse
        }

        It "rejects a named argument after several tasks" {
            $r = Invoke-BoltProbe -BoltArguments @('prep', 'probe', '-Force')

            $r.ExitCode | Should -Not -Be 0
            $r.PrepRan | Should -BeFalse
            $r.TaskRan | Should -BeFalse
        }

        It "rejects a named argument given to a core task, and does not run the task" {
            $r = Invoke-BoltProbe -BoltArguments @('check', '-Foo')

            $r.ExitCode | Should -Not -Be 0
            $r.Output | Should -Match '-Foo'
            $r.Output | Should -Not -Match 'Checking git index'
        }

        It "rejects an argument that starts with an en dash, an em dash or a horizontal bar" {
            # Copied docs often carry typographic dashes, and PowerShell treats them as parameter dashes
            foreach ($dash in @([char]0x2013, [char]0x2014, [char]0x2015)) {
                $r = Invoke-BoltProbe -BoltArguments @('probe', "${dash}Environment", 'prod')

                $r.ExitCode | Should -Not -Be 0
                $r.TaskRan | Should -BeFalse
            }
        }

        It "rejects a switch on its own" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', '-Force')

            $r.ExitCode | Should -Not -Be 0
            $r.TaskRan | Should -BeFalse
        }
    }

    Context "positional arguments and no arguments" {

        It "runs the task with its defaults when there are no extra arguments" {
            $r = Invoke-BoltProbe -BoltArguments @('probe')

            $r.ExitCode | Should -Be 0
            $r.Received | Should -Be 'Environment=[none] Force=[False]'
        }

        It "passes a negative number to the task" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', '-1')

            $r.ExitCode | Should -Be 0
            $r.Received | Should -Be 'Environment=[-1] Force=[False]'
        }

        It "still passes a positional string to the task" {
            $r = Invoke-BoltProbe -BoltArguments @('probe', 'prod')

            $r.ExitCode | Should -Be 0
            $r.Received | Should -Be 'Environment=[prod] Force=[False]'
        }
    }
}
