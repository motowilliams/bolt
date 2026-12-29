#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

<#
.SYNOPSIS
    Tests that the tab completer keeps a typed -TaskDirectory inside the project (issue 226)
.DESCRIPTION
    The completer in bolt.ps1 ($taskCompleter) joins the typed -TaskDirectory to the script folder and
    reads the first lines of each Invoke-*.ps1 there. The parameter validator only runs when the command
    runs, so at completion time a value such as ..\x made the completer read task headers outside the
    project. Rule these tests hold (same as Get-AllTasks):
      - A value that fails the rule gives NO completions at all, silently (no warning). That covers empty,
        whitespace and non-string values, '..', rooted paths, a colon (other drive, UNC), and a resolved
        path that is not the project root itself or under the root plus a separator (sibling that only
        shares the name prefix, names with U+200D, U+00AD or U+FEFF).
      - A value inside the project still completes: default .build, custom folders, nested folders,
        a trailing separator, ./custom, and '.' (the root itself).
    Rejected cases put a task called leak-task in the outside folder so a leak is visible. The real
    completer runs: bolt.ps1 is dot-sourced (it registers the completer) and CompleteInput is used, with
    a stub bolt.ps1 in a scratch project so the script folder is the scratch project.
    The scratch folder has a unique name under the temp directory and only that folder is deleted.
#>

BeforeAll {
    $script:BoltScriptPath = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'bolt.ps1'
    . $script:BoltScriptPath
    $script:RealCompleter = $taskCompleter

    $script:Base = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-tabcontain-$(Get-Random)"
    $script:Start = (Get-Location).Path

    function New-TaskFile {
        param([string]$Folder, [string]$Task)
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        Set-Content -Path (Join-Path -Path $Folder -ChildPath "Invoke-$Task.ps1") -Value @"
# TASK: $Task
# DESCRIPTION: test task
# DEPENDS:
exit 0
"@
    }

    $script:KnownTasks = @('check', 'check-index', 'leak-task', 'default-task', 'custom-task', 'nested-task', 'root-task')
    $script:ZwName = 'proj' + [char]0x200D
    $script:ShyName = 'proj' + [char]0x00AD
    $script:BomName = 'proj' + [char]0xFEFF

    $script:Root = Join-Path -Path $script:Base -ChildPath 'proj'
    New-Item -ItemType Directory -Path $script:Root -Force | Out-Null
    # Stub with the same two parameters as bolt.ps1, so PowerShell binds -TaskDirectory and the positional Task
    Set-Content -Path (Join-Path -Path $script:Root -ChildPath 'bolt.ps1') -Value 'param([Parameter(Position = 0)][string[]]$Task, [string]$TaskDirectory)'
    New-TaskFile -Folder (Join-Path -Path $script:Root -ChildPath '.build') -Task 'default-task'
    New-TaskFile -Folder (Join-Path -Path $script:Root -ChildPath 'custom') -Task 'custom-task'
    New-TaskFile -Folder (Join-Path -Path (Join-Path -Path $script:Root -ChildPath 'custom') -ChildPath 'nested') -Task 'nested-task'
    New-TaskFile -Folder $script:Root -Task 'root-task'

    $script:Outside = Join-Path -Path $script:Base -ChildPath 'outside'
    $script:SibDash = Join-Path -Path $script:Base -ChildPath 'proj-x'
    $script:SibDigit = Join-Path -Path $script:Base -ChildPath 'proj2'
    $script:SibZw = Join-Path -Path $script:Base -ChildPath $script:ZwName
    $script:SibShy = Join-Path -Path $script:Base -ChildPath $script:ShyName
    $script:SibBom = Join-Path -Path $script:Base -ChildPath $script:BomName
    foreach ($leakDir in @($script:Outside, $script:SibDash, $script:SibDigit, $script:SibZw, $script:SibShy, $script:SibBom)) {
        New-TaskFile -Folder $leakDir -Task 'leak-task'
    }

    # Expand the tokens used in -ForEach rows (rows are built at discovery, before the paths exist)
    function Expand-Value {
        param([string]$Value)
        $map = @{
            '{ROOT}' = $script:Root; '{OUTSIDE}' = $script:Outside; '{SIBDASH}' = $script:SibDash
            '{SIBDIGIT}' = $script:SibDigit; '{SIBZW}' = $script:SibZw; '{SIBSHY}' = $script:SibShy
            '{SIBBOM}' = $script:SibBom; '{ZW}' = [string][char]0x200D; '{SHY}' = [string][char]0x00AD
            '{BOM}' = [string][char]0xFEFF
        }
        foreach ($key in $map.Keys) { $Value = $Value.Replace($key, $map[$key]) }
        $Value
    }

    # Run the real completer through CompleteInput with the scratch project as the script folder
    function Get-TabCompletions {
        param([string]$TaskDirectory, [string]$Word = '')
        $quoted = $TaskDirectory.Replace("'", "''")
        $line = ".\bolt.ps1 -TaskDirectory '$quoted' $Word"
        Set-Location -Path $script:Root
        try {
            $result = [System.Management.Automation.CommandCompletion]::CompleteInput($line, $line.Length, $null)
        } finally {
            Set-Location -Path $script:Start
        }
        @($result.CompletionMatches | ForEach-Object { $_.CompletionText })
    }

    # Call the real completer script block directly (for values CompleteInput cannot carry)
    function Invoke-RealCompleter {
        param($TaskDirectory)
        $ast = [System.Management.Automation.Language.Parser]::ParseInput('.\bolt.ps1 x', [ref]$null, [ref]$null)
        $command = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
        Set-Location -Path $script:Root
        try {
            @(& $script:RealCompleter 'bolt.ps1' 'Task' '' $command @{ TaskDirectory = $TaskDirectory } | ForEach-Object { $_.CompletionText })
        } finally {
            Set-Location -Path $script:Start
        }
    }
}

AfterAll {
    Set-Location -Path $script:Start
    # Delete only this run's scratch folder, and only if it is under the temp directory
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    $full = [System.IO.Path]::GetFullPath($script:Base)
    if ($full.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
        ((Split-Path -Leaf $full) -like 'bolt-tabcontain-*') -and (Test-Path -LiteralPath $full)) {
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}

Describe 'Tab completer keeps -TaskDirectory inside the project' -Tag 'Core' {

    Context 'values that must give no completions' {
        It 'gives nothing and leaks no task for <Name>' -ForEach @(
            @{ Name = 'dotdot to a sibling';          Value = '..\proj-x' }
            @{ Name = 'dotdot to a sibling, slashes'; Value = '../proj-x' }
            @{ Name = 'dotdot to the outside folder'; Value = '..\outside' }
            @{ Name = 'dotdot to the outside, slashes'; Value = '../outside' }
            @{ Name = 'dotdot to sibling proj2';      Value = '../proj2' }
            @{ Name = 'dotdot inside a path';         Value = 'custom\..\..\outside' }
            @{ Name = 'bare dotdot';                  Value = '..' }
            @{ Name = 'dotdot with trailing space';   Value = '.. ' }
            @{ Name = 'absolute outside folder';      Value = '{OUTSIDE}' }
            @{ Name = 'absolute outside, slashes';    Value = '{OUTSIDE}/' }
            @{ Name = 'absolute sibling proj-x';      Value = '{SIBDASH}' }
            @{ Name = 'absolute sibling proj2';       Value = '{SIBDIGIT}' }
            @{ Name = 'absolute sibling proj-x trailing separator'; Value = '{SIBDASH}\' }
            @{ Name = 'absolute path of the root itself'; Value = '{ROOT}' }
            @{ Name = 'sibling named proj + U+200D';  Value = '{SIBZW}' }
            @{ Name = 'sibling named proj + U+00AD';  Value = '{SIBSHY}' }
            @{ Name = 'sibling named proj + U+FEFF';  Value = '{SIBBOM}' }
            @{ Name = 'sibling proj + U+200D with trailing separator'; Value = '{SIBZW}\' }
            @{ Name = 'absolute sibling in upper case'; Value = '{SIBDASH}'; Upper = $true }
            @{ Name = 'rooted with one leading slash';  Value = '/outside' }
            @{ Name = 'rooted with one leading backslash'; Value = '\outside' }
            @{ Name = 'other drive, drive-relative';  Value = 'C:outside' }
            @{ Name = 'other drive, absolute';        Value = 'Z:\nothing' }
            @{ Name = 'UNC path';                     Value = '\\server\share\tasks' }
            @{ Name = 'UNC path with forward slashes'; Value = '//server/share/tasks' }
            @{ Name = 'colon inside a name';          Value = 'custom:stream' }
            @{ Name = 'empty';                        Value = '' }
            @{ Name = 'whitespace only';              Value = '   ' }
        ) {
            $value = Expand-Value -Value $Value
            if ($Upper) { $value = $value.ToUpperInvariant() }
            $names = Get-TabCompletions -TaskDirectory $value
            @($names | Where-Object { $_ -like '*leak*' }) | Should -BeNullOrEmpty -Because "a task from outside the project leaked for '$value'"
            @($names | Where-Object { $script:KnownTasks -contains $_ }) | Should -BeNullOrEmpty -Because "'$value' fails the containment rule, so no task name is offered (file-name fallback is allowed)"
            Invoke-RealCompleter -TaskDirectory $value | Should -BeNullOrEmpty -Because "the completer script block itself returns nothing for '$value'"
        }

        It 'gives nothing for a value that is not a string (<Name>)' -ForEach @(
            @{ Name = 'null';   Value = $null }
            @{ Name = 'number'; Value = 5 }
            @{ Name = 'array';  Value = @('..\outside', 'custom') }
        ) {
            $names = Invoke-RealCompleter -TaskDirectory $Value
            $names | Should -BeNullOrEmpty
        }

        It 'prints no warning or error for a rejected value' {
            $line = ".\bolt.ps1 -TaskDirectory '..\outside' "
            Set-Location -Path $script:Root
            try {
                $null = [System.Management.Automation.CommandCompletion]::CompleteInput($line, $line.Length, $null)
                $errorsBefore = $Error.Count
                $result = & $script:RealCompleter 'bolt.ps1' 'Task' '' ([System.Management.Automation.Language.Parser]::ParseInput('.\bolt.ps1 x', [ref]$null, [ref]$null).Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) @{ TaskDirectory = '..\outside' } 3>&1 2>&1
            } finally {
                Set-Location -Path $script:Start
            }
            @($result | Where-Object { $_ -is [System.Management.Automation.WarningRecord] -or $_ -is [System.Management.Automation.ErrorRecord] }) | Should -BeNullOrEmpty
            @($result) | Should -BeNullOrEmpty
        }

        It 'does not leak with a name prefix typed (<Word>) for a rejected value' -ForEach @(
            @{ Word = 'leak' }
            @{ Word = 'l' }
        ) {
            @(Get-TabCompletions -TaskDirectory '..\outside' -Word $Word | Where-Object { $script:KnownTasks -contains $_ }) | Should -BeNullOrEmpty
            @(Get-TabCompletions -TaskDirectory (Expand-Value '{OUTSIDE}') -Word $Word | Where-Object { $script:KnownTasks -contains $_ }) | Should -BeNullOrEmpty
        }
    }

    Context 'values that must still complete' {
        It 'completes the default .build folder when no -TaskDirectory is typed' {
            Set-Location -Path $script:Root
            try {
                $line = '.\bolt.ps1 '
                $names = @([System.Management.Automation.CommandCompletion]::CompleteInput($line, $line.Length, $null).CompletionMatches | ForEach-Object { $_.CompletionText })
            } finally {
                Set-Location -Path $script:Start
            }
            $names | Should -Contain 'default-task'
        }

        It 'completes an explicit .build' {
            Get-TabCompletions -TaskDirectory '.build' | Should -Contain 'default-task'
        }

        It 'completes <Value> from the folder inside the project' -ForEach @(
            @{ Value = 'custom';        Expect = 'custom-task' }
            @{ Value = 'custom\';       Expect = 'custom-task' }
            @{ Value = 'custom/';       Expect = 'custom-task' }
            @{ Value = '.\custom';      Expect = 'custom-task' }
            @{ Value = './custom';      Expect = 'custom-task' }
            @{ Value = './custom/';     Expect = 'custom-task' }
            @{ Value = 'custom\nested'; Expect = 'nested-task' }
            @{ Value = 'custom/nested'; Expect = 'nested-task' }
            @{ Value = 'custom/nested/'; Expect = 'nested-task' }
            @{ Value = '.';             Expect = 'root-task' }
            @{ Value = './';            Expect = 'root-task' }
        ) {
            Get-TabCompletions -TaskDirectory $Value | Should -Contain $Expect
        }

        It 'completes a folder given in another case on a case-insensitive file system' -Skip:(-not $IsWindows) {
            Get-TabCompletions -TaskDirectory 'CUSTOM' | Should -Contain 'custom-task'
        }

        It 'completes a folder with a trailing dot on Windows, where the name resolves inside the project' -Skip:(-not $IsWindows) {
            Get-TabCompletions -TaskDirectory 'custom.' | Should -Contain 'custom-task'
        }

        It 'gives only names, never runs the task file' {
            $marker = Join-Path -Path $script:Root -ChildPath 'ran.txt'
            Set-Content -Path (Join-Path -Path $script:Root -ChildPath 'custom\Invoke-sideeffect.ps1') -Value "# TASK: side-effect`nSet-Content -Path '$marker' -Value ran`nexit 0"
            Get-TabCompletions -TaskDirectory 'custom' | Should -Contain 'side-effect'
            Test-Path -LiteralPath $marker | Should -BeFalse
            Remove-Item -LiteralPath (Join-Path -Path $script:Root -ChildPath 'custom\Invoke-sideeffect.ps1') -Force
        }
    }
}
