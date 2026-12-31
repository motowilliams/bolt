#Requires -Version 7.0

# Project roots that contain [ or ] (issue 237).
#
# Rule under test: when the project root path (the folder that holds bolt.ps1) contains "[" or "]",
# bolt stops up front with a short error that names the brackets and exits non-zero. Before the fix
# it silently listed no tasks, because task discovery uses -Path and reads [ ] as wildcards.
#
# How: each test copies the real bolt.ps1 into a scratch project and runs it in a child pwsh, so the
# real script-root logic runs. Scratch folders live under the temp directory with a unique name and
# are deleted only by an exact, guarded path.
#
# Out of scope (not tested here as a rejection): a bracket in a sub folder or in a task name that is
# not part of the project root path. -TaskDirectory already rejects brackets in its own validator.

BeforeAll {
    $script:BoltSource = Join-Path $PSScriptRoot '..' 'bolt.ps1' | Resolve-Path | Select-Object -ExpandProperty Path
    $script:TempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
    $script:Base = Join-Path $script:TempRoot "bolt-sqroot-$(Get-Random)"
    New-Item -ItemType Directory -Path $script:Base -Force | Out-Null
    $script:Pwsh = [System.Environment]::ProcessPath

    # Make a project: <Base>\<Parent>\<Leaf> with a copy of bolt.ps1 and one task "hello".
    # Folder names may contain [ ], so only -LiteralPath is used here.
    function New-BracketProject {
        param([string]$Parent, [string]$Leaf)
        $parentPath = if ($Parent) { Join-Path $script:Base $Parent } else { $script:Base }
        $root = Join-Path $parentPath $Leaf
        $build = Join-Path $root '.build'
        [System.IO.Directory]::CreateDirectory($build) | Out-Null
        Copy-Item -LiteralPath $script:BoltSource -Destination (Join-Path $root 'bolt.ps1')
        $task = "# TASK: hello`n# DESCRIPTION: Says hello`nWrite-Host 'hello-ran'`nexit 0`n"
        Set-Content -LiteralPath (Join-Path $build 'Invoke-Hello.ps1') -Value $task
        return $root
    }

    # Run the project's bolt.ps1 in a child pwsh; return exit code and all output text
    function Invoke-ProjectBolt {
        param([string]$Root, [string[]]$BoltArguments)
        Push-Location -LiteralPath $Root
        try {
            $text = & $script:Pwsh -NoProfile -NonInteractive -File (Join-Path $Root 'bolt.ps1') @BoltArguments 2>&1 | Out-String
            return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = $text }
        } finally {
            Pop-Location
        }
    }
}

AfterAll {
    # Delete only the exact scratch folder this file created, and only under the temp directory
    $target = $script:Base
    if ($target -and $target.StartsWith($script:TempRoot + [System.IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path -Leaf $target) -like 'bolt-sqroot-*') {
        Write-Host "Removing scratch folder: $target"
        Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'Project root with square brackets is rejected up front' -Tag 'Core' {

    Context 'Every mode stops with a message that names the brackets' {
        It 'rejects a root with both brackets when <Mode>' -ForEach @(
            @{ Mode = 'running a task';  BoltArguments = @('hello') }
            @{ Mode = 'listing tasks';   BoltArguments = @('-ListTasks') }
            @{ Mode = 'creating a task'; BoltArguments = @('-NewTask', 'brand-new') }
        ) {
            $root = New-BracketProject -Parent "both-$(Get-Random)" -Leaf '[demo]'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments $BoltArguments
            $r.ExitCode | Should -Not -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match '(?i)bracket' -Because 'the message must say the brackets are the problem'
            $r.Text | Should -Not -Match 'hello-ran' -Because 'no task may run'
        }

        It 'rejects a root with only an opening bracket when <Mode>' -ForEach @(
            @{ Mode = 'running a task'; BoltArguments = @('hello') }
            @{ Mode = 'listing tasks';  BoltArguments = @('-ListTasks') }
        ) {
            $root = New-BracketProject -Parent "open-$(Get-Random)" -Leaf 'proj[x'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments $BoltArguments
            $r.ExitCode | Should -Not -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match '(?i)bracket'
        }

        It 'rejects a root with only a closing bracket when <Mode>' -ForEach @(
            @{ Mode = 'running a task'; BoltArguments = @('hello') }
            @{ Mode = 'listing tasks';  BoltArguments = @('-ListTasks') }
        ) {
            $root = New-BracketProject -Parent "close-$(Get-Random)" -Leaf 'proj]x'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments $BoltArguments
            $r.ExitCode | Should -Not -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match '(?i)bracket'
        }

        It 'rejects a root when the brackets are in a parent folder, not the last segment' {
            $root = New-BracketProject -Parent "parent-$(Get-Random)\[outer]" -Leaf 'inner'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ListTasks')
            $r.ExitCode | Should -Not -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match '(?i)bracket'
        }

        It 'does not create a task file when creating a task in a bracket root' {
            $root = New-BracketProject -Parent "nocreate-$(Get-Random)" -Leaf '[demo]'
            $null = Invoke-ProjectBolt -Root $root -BoltArguments @('-NewTask', 'brand-new')
            Test-Path -LiteralPath (Join-Path $root '.build' 'Invoke-BrandNew.ps1') | Should -BeFalse
            @(Get-ChildItem -LiteralPath (Join-Path $root '.build') -Force -Filter 'Invoke-Brand*').Count | Should -Be 0
        }

        It 'gives one short message, not a stack trace' {
            $root = New-BracketProject -Parent "short-$(Get-Random)" -Leaf '[demo]'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ListTasks')
            $r.Text | Should -Not -Match 'at <ScriptBlock>|ScriptStackTrace|System\.Management\.Automation\.'
            @($r.Text -split "`r?`n" | Where-Object { $_.Trim() }).Count | Should -BeLessOrEqual 8
        }
    }

    Context 'Positive controls: roots without brackets are unaffected' {
        It 'lists the task in a normal root' {
            $root = New-BracketProject -Parent "plain-$(Get-Random)" -Leaf 'demo'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ListTasks')
            $r.ExitCode | Should -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match 'hello'
            $r.Text | Should -Not -Match '(?i)bracket'
        }

        It 'runs the task in a normal root' {
            $root = New-BracketProject -Parent "plainrun-$(Get-Random)" -Leaf 'demo'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('hello')
            $r.ExitCode | Should -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match 'hello-ran'
        }

        It 'creates a task in a normal root' {
            $root = New-BracketProject -Parent "plainnew-$(Get-Random)" -Leaf 'demo'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-NewTask', 'brand-new')
            $r.ExitCode | Should -Be 0 -Because "output was: $($r.Text)"
            @(Get-ChildItem -LiteralPath (Join-Path $root '.build') -Force -Filter 'Invoke-Brand*').Count | Should -Be 1
        }

        It 'still works when the root has spaces, dots and a hyphen' {
            $root = New-BracketProject -Parent "chars-$(Get-Random)" -Leaf 'my proj.v2-x'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ListTasks')
            $r.ExitCode | Should -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match 'hello'
        }

        It 'still works when the root has an apostrophe' {
            $root = New-BracketProject -Parent "apos-$(Get-Random)" -Leaf "o'brien"
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ListTasks')
            $r.ExitCode | Should -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match 'hello'
        }

        It 'does not reject fullwidth bracket look-alikes (they are not wildcards)' {
            $leaf = 'proj' + [char]0xFF3B + 'x' + [char]0xFF3D
            $root = New-BracketProject -Parent "wide-$(Get-Random)" -Leaf $leaf
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ListTasks')
            $r.ExitCode | Should -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match 'hello'
            $r.Text | Should -Not -Match '(?i)bracket'
        }
    }

    Context 'Details of the rejection' {
        It '-ShowVersion still runs in a root with brackets' {
            $root = New-BracketProject -Parent "ver-$(Get-Random)" -Leaf '[demo]'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ShowVersion')
            $r.ExitCode | Should -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Not -Match '(?i)bracket'
            $r.Text.Trim() | Should -Not -BeNullOrEmpty
        }

        It 'prints the rule, not the raw project path' {
            $root = New-BracketProject -Parent "raw-$(Get-Random)" -Leaf '[zzmarker]'
            $r = Invoke-ProjectBolt -Root $root -BoltArguments @('-ListTasks')
            $r.ExitCode | Should -Not -Be 0 -Because "output was: $($r.Text)"
            $r.Text | Should -Match '(?i)bracket'
            $r.Text | Should -Not -Match 'zzmarker' -Because 'a path may hold newlines or ANSI codes on Linux, so only the rule is printed'
        }
    }

    Context 'Tab completer' {
        BeforeAll {
            # Dot-source the real bolt.ps1 once: it registers the real completer for bolt.ps1
            . $script:BoltSource
            function Get-CompletionTexts {
                param([string]$Root, [string]$Line = '.\bolt.ps1 ')
                $start = (Get-Location).Path
                Set-Location -LiteralPath $Root
                try {
                    $line = $Line
                    $result = [System.Management.Automation.CommandCompletion]::CompleteInput($line, $line.Length, $null)
                } finally {
                    Set-Location -LiteralPath $start
                }
                @($result.CompletionMatches | ForEach-Object { $_.CompletionText })
            }
        }

        It 'offers the project task in a normal root (harness control)' {
            $root = New-BracketProject -Parent "cplain-$(Get-Random)" -Leaf 'demo'
            Get-CompletionTexts -Root $root | Should -Contain 'hello'
        }

        It 'offers no task names for a root with brackets' {
            $root = New-BracketProject -Parent "cbr-$(Get-Random)" -Leaf '[demo]'
            Get-CompletionTexts -Root $root | Should -Not -Contain 'hello'
        }

        # Early return 1: the command path has no bracket (.\bolt.ps1), but the folder it resolves to does.
        # The core tasks (check, check-index) are listed from bolt.ps1 itself, so they show a leak that
        # the project task alone would not.
        It 'offers no task at all, not even core tasks, when run from inside a root with brackets' {
            $root = New-BracketProject -Parent "cin-$(Get-Random)" -Leaf '[demo]'
            $names = Get-CompletionTexts -Root $root
            $names | Should -Not -Contain 'check'
            $names | Should -Not -Contain 'check-index'
            $names | Should -Not -Contain 'hello'
        }

        It 'offers core and project tasks from the parent folder for a command path without brackets (harness control)' {
            $parent = Split-Path -Parent (New-BracketProject -Parent "cpar-$(Get-Random)" -Leaf 'd')
            $names = Get-CompletionTexts -Root $parent -Line "& '.\d\bolt.ps1' "
            $names | Should -Contain 'hello'
            $names | Should -Contain 'check'
        }

        # Early return 2: the command path itself holds [ ]. Resolve-Path -Path reads [demo] as a
        # character class that matches the sibling folder d, so without the early return the completer
        # would list the sibling's tasks.
        It 'offers no task from a sibling folder that the bracket path would wildcard-match' {
            $parent = Join-Path $script:Base "cpath-$(Get-Random)"
            $null = New-BracketProject -Parent (Split-Path -Leaf $parent) -Leaf '[demo]'
            $null = New-BracketProject -Parent (Split-Path -Leaf $parent) -Leaf 'd'
            Set-Content -LiteralPath (Join-Path $parent 'd' '.build' 'Invoke-Sibling.ps1') -Value "# TASK: sibling-task`n# DESCRIPTION: sibling`nexit 0`n"
            $names = Get-CompletionTexts -Root $parent -Line "& '.\[demo]\bolt.ps1' "
            $names | Should -Not -Contain 'sibling-task'
            $names | Should -Not -Contain 'check'
            $names | Should -Not -Contain 'hello'
        }
    }
}
