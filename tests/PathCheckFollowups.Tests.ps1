#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

<#
.SYNOPSIS
    Tests for the path-check follow-ups of issue 233
.DESCRIPTION
    Rules these tests hold:
      - Invoke-Task (bolt.ps1) runs a task script and imports shared modules only when the script is
        inside the project root. The rule is the one Get-AllTasks uses: trim the root with both
        separators, then ordinal ignore-case Equals for "is the root" or StartsWith(trimmed root plus
        a separator) for "inside". A project at a filesystem root (C:\ or /) must work: its root
        already ends in a separator. A file whose name is the root name plus an invisible character
        (U+200D) is outside; PowerShell -ne would treat it as the root.
      - Build-ReleasePackage.ps1 decides "source is inside the old package folder" with an ordinal
        compare. A culture-sensitive StartsWith ignores U+200D, so a source folder named Bolt plus
        U+200D wrongly counts as inside the Bolt package folder and the build refuses to run.
      - The -TaskDirectory parameter validator rejects a leading slash or backslash on every OS
        (the tab completer does since PR 234). On Windows both are rooted and were rejected already,
        so that test is red only on Linux and macOS.
    These tests call the real Invoke-Task (bolt.ps1 is dot-sourced) with a crafted
    $script:EffectiveScriptRoot. For the filesystem-root case the root is the root of the temp drive and
    nothing is written there: the task script and its marker file live in the scratch folder, which is
    inside that root. A root containing [ or ] cannot be tested on the run path: the script-path check
    for dangerous characters rejects those first.
    The scratch folder has a unique name under the temp directory and only that folder is deleted.
#>

BeforeAll {
    $script:BoltScriptPath = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'bolt.ps1'
    . $script:BoltScriptPath
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:Builder = Join-Path -Path $script:RepoRoot -ChildPath '.scripts' | Join-Path -ChildPath 'release' | Join-Path -ChildPath 'Build-ReleasePackage.ps1'

    $script:Base = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-pathfollow-$(Get-Random)"
    New-Item -ItemType Directory -Path $script:Base -Force | Out-Null
    $script:Zw = [string][char]0x200D

    # Make a task script that writes a marker. WithModule: it calls a function from a shared module
    # that sits next to it, so the marker only gets the module text if the module was imported.
    function New-RunnableTask {
        param([string]$Folder, [string]$FileName = 'Invoke-probe.ps1', [switch]$WithModule)
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $marker = Join-Path -Path $Folder -ChildPath 'marker.txt'
        if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force }
        # A unique module and function name per task: an imported module stays loaded in the session,
        # so a shared name would let an earlier test's import hide a skipped import in a later one.
        $id = Get-Random
        $value = if ($WithModule) { "(Get-ProbeModuleText$id)" } else { "'ran'" }
        if ($WithModule) {
            Set-Content -LiteralPath (Join-Path -Path $Folder -ChildPath "Probe$id.psm1") -Value "function Get-ProbeModuleText$id { 'from-module' }`nExport-ModuleMember -Function Get-ProbeModuleText$id"
        }
        $scriptPath = Join-Path -Path $Folder -ChildPath $FileName
        Set-Content -LiteralPath $scriptPath -Value "# TASK: probe`nSet-Content -LiteralPath '$marker' -Value $value`nexit 0"
        [pscustomobject]@{ Script = $scriptPath; Marker = $marker }
    }

    # Run Invoke-Task for a script with a given project root; return the boolean result and the marker text
    function Invoke-ProbeTask {
        param([string]$Root, [string]$ScriptPath, [string]$Marker)
        $script:EffectiveScriptRoot = $Root
        # bolt.ps1 sets Stop when dot-sourced; Invoke-Task reports a rejected path with Write-Error and returns $false
        $ErrorActionPreference = 'Continue'
        $info = @{ Names = @('probe'); Dependencies = @(); IsCore = $false; ScriptPath = $ScriptPath; Namespace = $null }
        $out = @(Invoke-Task -TaskInfo $info -AllTasks @{} -Arguments @() -ErrorAction SilentlyContinue 2>&1 3>&1 6>&1)
        $bool = @($out | Where-Object { $_ -is [bool] })
        [pscustomobject]@{
            Result  = if ($bool.Count -gt 0) { $bool[-1] } else { $null }
            Marker  = if ($Marker -and (Test-Path -LiteralPath $Marker)) { (Get-Content -LiteralPath $Marker -Raw).Trim() } else { $null }
            Warning = @($out | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object { $_.Message })
            Errors  = @($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { $_.ToString() })
        }
    }
}

AfterAll {
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    $full = [System.IO.Path]::GetFullPath($script:Base)
    if ($full.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
        ((Split-Path -Leaf $full) -like 'bolt-pathfollow-*') -and (Test-Path -LiteralPath $full)) {
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}

Describe 'Invoke-Task script and module path check (issue 233, item 1)' -Tag 'Core' {

    Context 'accepted' {
        It 'runs a task script inside an ordinary project root' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'ok1\.build')
            $r = Invoke-ProbeTask -Root (Join-Path -Path $script:Base -ChildPath 'ok1') -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeTrue
            $r.Marker | Should -Be 'ran'
        }

        It 'runs a task script and imports its shared module in an ordinary project root' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'ok2\.build') -WithModule
            $r = Invoke-ProbeTask -Root (Join-Path -Path $script:Base -ChildPath 'ok2') -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeTrue
            $r.Marker | Should -Be 'from-module'
        }

        It 'runs a task script when the project is at the filesystem root' {
            $fsRoot = [System.IO.Path]::GetPathRoot($script:Base)
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'fsroot1')
            $r = Invoke-ProbeTask -Root $fsRoot -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeTrue -Because "'$fsRoot' is the project root and the script is inside it"
            $r.Marker | Should -Be 'ran'
        }

        It 'imports the shared module when the project is at the filesystem root' {
            $fsRoot = [System.IO.Path]::GetPathRoot($script:Base)
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'fsroot2') -WithModule
            $r = Invoke-ProbeTask -Root $fsRoot -ScriptPath $t.Script -Marker $t.Marker
            $r.Warning | Should -BeNullOrEmpty -Because 'the module is inside the root, so it must not be skipped'
            $r.Marker | Should -Be 'from-module'
        }

        It 'accepts a project root with a trailing separator' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'ok3\.build')
            $root = (Join-Path -Path $script:Base -ChildPath 'ok3') + [System.IO.Path]::DirectorySeparatorChar
            $r = Invoke-ProbeTask -Root $root -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeTrue
        }

        It 'accepts a project root that contains a dot and a space' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'my proj.v1\.build')
            $r = Invoke-ProbeTask -Root (Join-Path -Path $script:Base -ChildPath 'my proj.v1') -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeTrue
            $r.Marker | Should -Be 'ran'
        }

        It 'accepts a project root written with a .. that lands on the real project folder' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'real\.build')
            $root = Join-Path -Path $script:Base -ChildPath 'other\..\real'
            $r = Invoke-ProbeTask -Root $root -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeTrue
        }
    }

    Context 'rejected' {
        It 'rejects a script in a prefix sibling (proj-x next to proj)' {
            $null = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'proj\.build')
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'proj-x')
            $r = Invoke-ProbeTask -Root (Join-Path -Path $script:Base -ChildPath 'proj') -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeFalse
            $r.Marker | Should -BeNullOrEmpty
        }

        It 'rejects a script outside the project root' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'elsewhere')
            $r = Invoke-ProbeTask -Root (Join-Path -Path $script:Base -ChildPath 'proj') -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeFalse
            $r.Marker | Should -BeNullOrEmpty
        }

        It 'rejects a script in a folder named like the root plus U+200D' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath ('proj' + $script:Zw))
            $r = Invoke-ProbeTask -Root (Join-Path -Path $script:Base -ChildPath 'proj') -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeFalse
            $r.Marker | Should -BeNullOrEmpty
        }

        It 'rejects a script FILE run<U+200D>.ps1 when the root is run.ps1 (the old -ne compare treats the two as equal)' {
            # The root string is the path run.ps1 and the script is run + U+200D + .ps1: a real .ps1 file
            # that only looks like the root. The old equal-to-root test used -ne, which ignores U+200D.
            $zwBase = Join-Path -Path $script:Base -ChildPath 'zwfile'
            New-Item -ItemType Directory -Path $zwBase -Force | Out-Null
            $root = Join-Path -Path $zwBase -ChildPath 'run.ps1'
            $file = Join-Path -Path $zwBase -ChildPath ('run' + $script:Zw + '.ps1')
            $zwMarker = Join-Path -Path $zwBase -ChildPath 'zwmarker.txt'
            Set-Content -LiteralPath $file -Value "Set-Content -LiteralPath '$zwMarker' -Value ran`nexit 0"
            $r = Invoke-ProbeTask -Root $root -ScriptPath $file -Marker $zwMarker
            $r.Result | Should -BeFalse -Because 'a path that only looks like the root must not pass the equal-to-root branch'
            ($r.Errors -join ' ') | Should -Match 'Script path is outside project directory'
            $r.Marker | Should -BeNullOrEmpty
        }

        It 'rejects a script outside a root written with a .. segment' {
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'proj\inside')
            $root = Join-Path -Path $script:Base -ChildPath 'proj\inside\..\..\proj-x'
            $r = Invoke-ProbeTask -Root $root -ScriptPath $t.Script -Marker $t.Marker
            $r.Result | Should -BeFalse
            $r.Marker | Should -BeNullOrEmpty
        }

        It 'skips a shared module outside the root when only the module check can reject it' {
            # The script passes the script check because its path IS the root string (the equal-to-root
            # branch). Its folder, which holds the module, is then the parent of the root: outside it.
            # So the script check lets it through and only the module check can stop the module.
            $t = New-RunnableTask -Folder (Join-Path -Path $script:Base -ChildPath 'modeq') -WithModule
            $r = Invoke-ProbeTask -Root $t.Script -ScriptPath $t.Script -Marker $t.Marker
            ($r.Errors -join ' ') | Should -Not -Match 'Script path is outside project directory' -Because 'the script check must pass here'
            ($r.Warning -join ' ') | Should -Match 'Skipping shared module outside project directory'
            $r.Marker | Should -Not -Be 'from-module' -Because 'the module sits outside the root and must not be imported'
        }
    }
}

Describe 'Build-ReleasePackage.ps1 source-inside-package compare (issue 233, item 2)' -Tag 'Core' {
    BeforeAll {
        # A minimal source tree: the ten files the builder copies
        function New-SourceTree {
            param([string]$Folder)
            New-Item -ItemType Directory -Path $Folder -Force | Out-Null
            foreach ($f in 'bolt.ps1', 'bolt.settings.schema.json', 'bolt.settings.example.json', 'Download-Starter.ps1', 'README.md',
                'LICENSE', 'CHANGELOG.md', 'CONTRIBUTING.md', 'SECURITY.md', 'IMPLEMENTATION.md') {
                Set-Content -LiteralPath (Join-Path -Path $Folder -ChildPath $f) -Value 'x'
            }
        }
        function Invoke-Builder {
            param([string]$Source, [string]$Output)
            $text = & pwsh -NoProfile -NonInteractive -File $script:Builder -Version '1.2.3' -SourceRoot $Source -OutputDirectory $Output 2>&1 | Out-String
            [pscustomobject]@{ Exit = $LASTEXITCODE; Text = $text }
        }
    }

    It 'rebuilds when the source folder is named Bolt plus U+200D and is not inside the old Bolt package (ordinal compare)' {
        $out = Join-Path -Path $script:Base -ChildPath 'rel1'
        $stale = Join-Path -Path $out -ChildPath 'Bolt\stale.txt'
        New-Item -ItemType Directory -Path (Split-Path -Parent $stale) -Force | Out-Null
        Set-Content -LiteralPath $stale -Value 'old'
        $src = Join-Path -Path $out -ChildPath ('Bolt' + $script:Zw) | Join-Path -ChildPath 'repo'
        New-SourceTree -Folder $src
        $r = Invoke-Builder -Source $src -Output $out
        $r.Exit | Should -Be 0 -Because "a culture-sensitive StartsWith ignores U+200D and refuses: $($r.Text)"
        Test-Path -LiteralPath $stale | Should -BeFalse -Because 'the earlier package folder is replaced'
    }

    It 'still refuses when the source folder really is inside the old Bolt package folder (guard)' {
        $out = Join-Path -Path $script:Base -ChildPath 'rel2'
        $src = Join-Path -Path $out -ChildPath 'Bolt' | Join-Path -ChildPath 'repo'
        New-SourceTree -Folder $src
        $r = Invoke-Builder -Source $src -Output $out
        $r.Exit | Should -Not -Be 0
        $r.Text | Should -Match 'Refusing to remove'
        Test-Path -LiteralPath (Join-Path -Path $src -ChildPath 'bolt.ps1') | Should -BeTrue
    }

    It 'builds into a fresh output folder (guard)' {
        $out = Join-Path -Path $script:Base -ChildPath 'rel3'
        $src = Join-Path -Path $script:Base -ChildPath 'rel3src'
        New-SourceTree -Folder $src
        $r = Invoke-Builder -Source $src -Output $out
        $r.Exit | Should -Be 0
        Test-Path -LiteralPath (Join-Path -Path $out -ChildPath 'Bolt\bolt.ps1') | Should -BeTrue
    }
}

Describe '-TaskDirectory validator rejects a leading slash or backslash on every OS (issue 233, item 5)' -Tag 'Core' {
    BeforeAll {
        # One child pwsh per value runs the real bolt.ps1 with -ListTasks: a value the validator rejects
        # ends with exit 1 and the "TaskDirectory must be" message; an accepted value exits 0.
        $script:ValidatorResult = @{}
        $values = @('\x', '/x', '\', '/', '.\x', './x', 'x', 'custom-tasks', 'a/b', 'a\b', '.build')
        foreach ($v in $values) {
            $text = & pwsh -NoProfile -NonInteractive -File $script:BoltScriptPath -TaskDirectory $v -ListTasks 2>&1 | Out-String
            $script:ValidatorResult[$v] = if ($LASTEXITCODE -ne 0 -and $text -match 'TaskDirectory must be') { 'rejected' }
                elseif ($LASTEXITCODE -eq 0) { 'accepted' } else { 'other' }
        }
    }

    It 'rejects <Value>' -ForEach @(
        @{ Value = '\x' }, @{ Value = '/x' }, @{ Value = '\' }, @{ Value = '/' }
    ) {
        $script:ValidatorResult[$Value] | Should -Be 'rejected' -Because "a leading slash or backslash is rejected on every OS (got '$($script:ValidatorResult[$Value])')"
    }

    It 'still accepts <Value>' -ForEach @(
        @{ Value = '.\x' }, @{ Value = './x' }, @{ Value = 'x' }, @{ Value = 'custom-tasks' }, @{ Value = 'a/b' }, @{ Value = 'a\b' }, @{ Value = '.build' }
    ) {
        $script:ValidatorResult[$Value] | Should -Be 'accepted'
    }
}
