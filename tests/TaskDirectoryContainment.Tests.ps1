#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

<#
.SYNOPSIS
    Tests that -TaskDirectory must stay inside the project directory (issue #218)
.DESCRIPTION
    Get-AllTasks checks that a custom task directory resolves inside the project root. The rule is:
    the resolved path is the project root itself, or it starts with the root plus a separator. A
    sibling folder whose name only starts with the project folder name (project "proj", sibling
    "proj-x" or "proj2") is outside. The equal-to-root compare is ordinal and ignores case: a
    sibling whose name is "proj" plus an invisible character (U+200D, U+00AD, U+FEFF) is outside
    too, even though PowerShell's -eq treats the two names as equal.

    Rules these tests hold:
      - A folder next to the project root that only shares its name as a prefix is rejected with
        "TaskDirectory must resolve to a path within the project directory".
      - Real subfolders are accepted, in relative and absolute form, with or without a trailing
        separator on the root or on the task folder.
      - The root itself is accepted today (TaskDirectory '.' or the root path): its own Invoke-*.ps1
        files are the tasks. That is kept.
      - The compare ignores case on every OS today (OrdinalIgnoreCase). That is kept: a root written
        in another case is still accepted, and a prefix sibling in another case (PROJ-X next to
        proj) is still rejected. Because the compare ignores case, a different folder named PROJ is
        accepted for the root proj on a case-sensitive file system (Linux): it equals the root.
      - A filesystem root as project root (C:\ or /) must still accept its subfolders. A fix that
        appends a separator to a root that already ends in one would reject everything.

    The tests call Get-AllTasks directly (bolt.ps1 is dot-sourced) because the script parameter
    -TaskDirectory is validated first: it rejects '..' and rooted paths (one test covers that). The
    runtime check in Get-AllTasks is the second layer and is what these tests exercise.

    The scratch folder has a unique name under the temp directory and only that folder is deleted.
#>

BeforeAll {
    $script:BoltScriptPath = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'bolt.ps1'
    . $script:BoltScriptPath

    $script:Sep = [System.IO.Path]::DirectorySeparatorChar
    $script:Base = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-tdcontain-$(Get-Random)"

    function New-TaskFile {
        param([string]$Folder, [string]$Task)
        # Literal paths: a folder name may hold [ ] (issue 233) and -Path would read them as a wildcard
        [System.IO.Directory]::CreateDirectory($Folder) | Out-Null
        Set-Content -LiteralPath (Join-Path -Path $Folder -ChildPath "Invoke-$Task.ps1") -Value @"
# TASK: $Task
# DESCRIPTION: test task
# DEPENDS:
exit 0
"@
    }

    # The project is "proj"; "proj-x" and "proj2" are siblings that share its name as a prefix.
    $script:Root = Join-Path -Path $script:Base -ChildPath 'proj'
    $script:SiblingDash = Join-Path -Path $script:Base -ChildPath 'proj-x'
    $script:SiblingDigit = Join-Path -Path $script:Base -ChildPath 'proj2'
    New-TaskFile -Folder (Join-Path -Path $script:Root -ChildPath 'custom' | Join-Path -ChildPath 'tasks') -Task 'inside-task'
    New-TaskFile -Folder (Join-Path -Path $script:Root -ChildPath 'proj-x') -Task 'child-named-like-sibling'
    New-TaskFile -Folder $script:Root -Task 'root-task'
    New-TaskFile -Folder $script:SiblingDash -Task 'sibling-dash-task'
    New-TaskFile -Folder $script:SiblingDigit -Task 'sibling-digit-task'
    New-TaskFile -Folder (Join-Path -Path $script:SiblingDigit -ChildPath 'x') -Task 'sibling-digit-x-task'
    New-TaskFile -Folder (Join-Path -Path $script:SiblingDash -ChildPath 'x') -Task 'sibling-dash-x-task'
    # Real sibling folders named "proj" plus one invisible character. The characters are built from
    # code points so that this file stays ASCII.
    $script:Invisible = @{
        Zwj = Join-Path -Path $script:Base -ChildPath ('proj' + [char]0x200D)
        Shy = Join-Path -Path $script:Base -ChildPath ('proj' + [char]0x00AD)
        Bom = Join-Path -Path $script:Base -ChildPath ('proj' + [char]0xFEFF)
    }
    foreach ($folder in $script:Invisible.Values) { New-TaskFile -Folder $folder -Task 'invisible-sibling-task' }

    # Run Get-AllTasks and return either the task names or the thrown message. Warnings are dropped.
    function Invoke-Discovery {
        param([string]$TaskDirectory, [string]$ScriptRoot = $script:Root)
        try {
            $tasks = Get-AllTasks -TaskDirectory $TaskDirectory -ScriptRoot $ScriptRoot 3>$null
            [PSCustomObject]@{ Threw = $false; Message = ''; Names = @($tasks.Keys) }
        }
        catch {
            [PSCustomObject]@{ Threw = $true; Message = $_.Exception.Message; Names = @() }
        }
    }
}

AfterAll {
    # Delete only the folder made above, and only if it is a bolt-tdcontain-* folder under temp.
    $tempRoot = [System.IO.Path]::GetTempPath()
    if ($script:Base -and $script:Base.StartsWith($tempRoot) -and (Split-Path -Path $script:Base -Leaf) -like 'bolt-tdcontain-*') {
        Write-Host "Deleting $($script:Base)"
        Remove-Item -Path $script:Base -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "TaskDirectory containment" -Tag "Core" {

    Context "a sibling folder that shares the project folder name as a prefix" {

        It "rejects <Name>" -ForEach @(
            @{ Name = 'an absolute path to proj-x'; Kind = 'Dash'; Via = 'abs' }
            @{ Name = 'an absolute path to proj2'; Kind = 'Digit'; Via = 'abs' }
            @{ Name = 'an absolute path to proj-x with a trailing separator'; Kind = 'Dash'; Via = 'abs-trailing' }
            @{ Name = 'a relative path ..\proj-x that climbs out and lands in the sibling'; Kind = 'Dash'; Via = 'dotdot' }
            @{ Name = 'a relative path ..\proj2 that climbs out and lands in the sibling'; Kind = 'Digit'; Via = 'dotdot' }
            @{ Name = 'the sibling written in another case'; Kind = 'Dash'; Via = 'case' }
            @{ Name = 'a task folder inside the sibling (proj2\x)'; Kind = 'Digit'; Via = 'inside' }
            @{ Name = 'a task folder inside the sibling (proj-x\x) with forward slashes'; Kind = 'Dash'; Via = 'inside-fwd' }
            @{ Name = 'an absolute path to proj-x with forward slashes'; Kind = 'Dash'; Via = 'fwd' }
            @{ Name = 'the relative path ../proj2 with forward slashes'; Kind = 'Digit'; Via = 'dotdot-fwd' }
            @{ Name = 'the parent folder of the project'; Kind = 'Dash'; Via = 'parent' }
            @{ Name = 'a path on a different root (another drive, or /etc)'; Kind = 'Dash'; Via = 'other-root' }
            @{ Name = 'a real sibling named proj plus U+200D (zero width joiner)'; Kind = 'Zwj'; Via = 'abs' }
            @{ Name = 'a real sibling named proj plus U+00AD (soft hyphen)'; Kind = 'Shy'; Via = 'abs' }
            @{ Name = 'a real sibling named proj plus U+FEFF (zero width no-break space)'; Kind = 'Bom'; Via = 'abs' }
            @{ Name = 'a real sibling named proj plus U+200D, with a trailing separator'; Kind = 'Zwj'; Via = 'abs-trailing' }
        ) {
            $sibling = switch ($Kind) {
                'Dash' { $script:SiblingDash }
                'Digit' { $script:SiblingDigit }
                default { $script:Invisible[$Kind] }
            }
            $taskDirectory = switch ($Via) {
                'inside' { Join-Path -Path $sibling -ChildPath 'x' }
                'inside-fwd' { (Join-Path -Path $sibling -ChildPath 'x') -replace '\\', '/' }
                'fwd' { $sibling -replace '\\', '/' }
                'dotdot-fwd' { '../' + (Split-Path -Path $sibling -Leaf) }
                'parent' { $script:Base }
                'other-root' {
                    if ($IsWindows) {
                        $letter = if ((Split-Path -Path $script:Base -Qualifier).Substring(0, 1) -ieq 'Z') { 'Y' } else { 'Z' }
                        "${letter}:\bolt-no-such-folder-tdcontain"
                    }
                    else { '/etc' }
                }
                'abs' { $sibling }
                'abs-trailing' { $sibling + $script:Sep }
                'dotdot' { Join-Path -Path '..' -ChildPath (Split-Path -Path $sibling -Leaf) }
                'case' { $sibling.ToUpperInvariant().Replace((Split-Path -Path $script:Base -Leaf).ToUpperInvariant(), (Split-Path -Path $script:Base -Leaf)) }
            }
            $run = Invoke-Discovery -TaskDirectory $taskDirectory
            $run.Threw | Should -BeTrue -Because "'$taskDirectory' is outside the project root '$($script:Root)' and must be rejected"
            $run.Message | Should -BeLike '*TaskDirectory must resolve to a path within the project directory*'
            $run.Names | Should -Not -Contain 'sibling-dash-task'
            $run.Names | Should -Not -Contain 'sibling-digit-task'
            $run.Names | Should -Not -Contain 'invisible-sibling-task'
        }

        It "rejects the sibling when the project root has a trailing separator" {
            $run = Invoke-Discovery -TaskDirectory $script:SiblingDash -ScriptRoot ($script:Root + $script:Sep)
            $run.Threw | Should -BeTrue
            $run.Message | Should -BeLike '*within the project directory*'
        }

        It "accepts a real subfolder of the project that is named like the sibling" {
            $run = Invoke-Discovery -TaskDirectory 'proj-x'
            $run.Threw | Should -BeFalse -Because $run.Message
            $run.Names | Should -Contain 'child-named-like-sibling'
        }
    }

    Context "real subfolders of the project" {

        It "accepts <Name>" -ForEach @(
            @{ Name = 'a relative subfolder (custom\tasks)'; Form = 'relative' }
            @{ Name = 'a relative subfolder with a trailing separator'; Form = 'relative-trailing' }
            @{ Name = 'an absolute subfolder'; Form = 'absolute' }
            @{ Name = 'an absolute subfolder with a trailing separator'; Form = 'absolute-trailing' }
            @{ Name = 'an absolute subfolder when the project root is written in another case'; Form = 'case' }
            @{ Name = 'a relative subfolder with forward slashes (custom/tasks)'; Form = 'relative-fwd' }
            @{ Name = 'an absolute subfolder with forward slashes'; Form = 'absolute-fwd' }
        ) {
            $relative = Join-Path -Path 'custom' -ChildPath 'tasks'
            $absolute = Join-Path -Path $script:Root -ChildPath $relative
            $taskDirectory = switch ($Form) {
                'relative' { $relative }
                'relative-trailing' { $relative + $script:Sep }
                'absolute' { $absolute }
                'absolute-trailing' { $absolute + $script:Sep }
                'relative-fwd' { 'custom/tasks' }
                'absolute-fwd' { $absolute -replace '\\', '/' }
                'case' { $absolute }
            }
            # For 'case' the ROOT is written in another case and the task folder in the real case, so a
            # case-sensitive compare of the two would reject it.
            $scriptRoot = if ($Form -eq 'case') { $script:Root.ToUpperInvariant() } else { $script:Root }
            $run = Invoke-Discovery -TaskDirectory $taskDirectory -ScriptRoot $scriptRoot
            $run.Threw | Should -BeFalse -Because $run.Message
            if ($Form -ne 'case') {
                # On a case-sensitive file system the upper-cased folder does not exist, so only the
                # other forms can find the task. The compare itself must still pass in every form.
                $run.Names | Should -Contain 'inside-task'
            }
        }

        It "accepts a relative subfolder when the project root has a trailing separator" {
            $run = Invoke-Discovery -TaskDirectory (Join-Path -Path 'custom' -ChildPath 'tasks') -ScriptRoot ($script:Root + $script:Sep)
            $run.Threw | Should -BeFalse -Because $run.Message
            $run.Names | Should -Contain 'inside-task'
        }

        It "accepts an absolute subfolder when the project root has a trailing separator" {
            $absolute = Join-Path -Path $script:Root -ChildPath 'custom' | Join-Path -ChildPath 'tasks'
            $run = Invoke-Discovery -TaskDirectory $absolute -ScriptRoot ($script:Root + $script:Sep)
            $run.Threw | Should -BeFalse -Because $run.Message
            $run.Names | Should -Contain 'inside-task'
        }
    }

    Context "the project root itself (kept as it is today)" {

        It "accepts <Name> and finds the Invoke-*.ps1 files in the root" -ForEach @(
            @{ Name = 'TaskDirectory .'; Form = 'dot' }
            @{ Name = 'the root path'; Form = 'root' }
            @{ Name = 'the root path with a trailing separator'; Form = 'root-trailing' }
        ) {
            $taskDirectory = switch ($Form) {
                'dot' { '.' }
                'root' { $script:Root }
                'root-trailing' { $script:Root + $script:Sep }
            }
            $run = Invoke-Discovery -TaskDirectory $taskDirectory
            $run.Threw | Should -BeFalse -Because $run.Message
            $run.Names | Should -Contain 'root-task'
        }
    }

    Context "the project root written in another case" {

        It "accepts the root path itself when ScriptRoot is written in another case" {
            $run = Invoke-Discovery -TaskDirectory $script:Root -ScriptRoot $script:Root.ToUpperInvariant()
            $run.Threw | Should -BeFalse -Because $run.Message
        }

        It "accepts '.' when ScriptRoot is written in another case" {
            $run = Invoke-Discovery -TaskDirectory '.' -ScriptRoot $script:Root.ToUpperInvariant()
            $run.Threw | Should -BeFalse -Because $run.Message
        }

        It "still rejects the sibling when both ScriptRoot and the sibling are written in another case" {
            $run = Invoke-Discovery -TaskDirectory $script:SiblingDash.ToUpperInvariant() -ScriptRoot $script:Root.ToUpperInvariant()
            $run.Threw | Should -BeTrue
            $run.Message | Should -BeLike '*within the project directory*'
        }
    }

    Context "a filesystem root as the project root" {

        It "still accepts a subfolder (no deletion; the folder does not exist)" {
            $fsRoot = [System.IO.Path]::GetPathRoot($script:Base)
            $run = Invoke-Discovery -TaskDirectory 'bolt-no-such-folder-tdcontain' -ScriptRoot $fsRoot
            $run.Threw | Should -BeFalse -Because "a subfolder of '$fsRoot' is inside it; a fix must not turn '$fsRoot' plus a separator into a double separator that nothing matches: $($run.Message)"
        }
    }

    Context "the script parameter validation (first layer, unchanged)" {

        It "rejects <Name> before the runtime check runs" -ForEach @(
            @{ Name = 'an absolute sibling path'; Kind = 'abs' }
            @{ Name = 'a path with ..'; Kind = 'dotdot' }
        ) {
            $value = if ($Kind -eq 'abs') { $script:SiblingDash } else { Join-Path -Path '..' -ChildPath 'proj-x' }
            $thrown = $null
            try { & $script:BoltScriptPath -TaskDirectory $value -ListTasks *>&1 | Out-Null } catch { $thrown = $_.Exception.Message }
            $thrown | Should -Not -BeNullOrEmpty
            $thrown | Should -BeLike '*relative path without*'
        }
    }

    Context "more root and sibling shapes (issue 233, item 3)" {
        BeforeAll {
            $script:Odd = Join-Path -Path $script:Base -ChildPath 'odd'
            New-Item -ItemType Directory -Path $script:Odd -Force | Out-Null
            # A root that contains a dot, a space and square brackets
            $script:BracketRoot = Join-Path -Path $script:Odd -ChildPath 'my.proj [1]'
            New-TaskFile -Folder (Join-Path -Path $script:BracketRoot -ChildPath 'custom') -Task 'bracket-inside-task'
            New-TaskFile -Folder (Join-Path -Path $script:Odd -ChildPath 'my.proj [1]-x') -Task 'bracket-sibling-task'
            # Siblings whose names end in a dot or a space (only a real folder on Linux and macOS)
            if (-not $IsWindows) {
                $script:DotRoot = Join-Path -Path $script:Odd -ChildPath 'proj'
                New-TaskFile -Folder (Join-Path -Path $script:DotRoot -ChildPath 'custom') -Task 'dotroot-inside-task'
                New-TaskFile -Folder (Join-Path -Path $script:Odd -ChildPath 'proj.') -Task 'dot-sibling-task'
                New-TaskFile -Folder (Join-Path -Path $script:Odd -ChildPath 'proj ') -Task 'space-sibling-task'
                New-TaskFile -Folder (Join-Path -Path $script:Odd -ChildPath 'PROJ') -Task 'upper-sibling-task'
            }
        }

        It "accepts a task folder inside a root that contains a dot, a space and square brackets" {
            $run = Invoke-Discovery -TaskDirectory 'custom' -ScriptRoot $script:BracketRoot
            # Only the containment verdict is held here. Listing the tasks of a root with [ ] is a separate
            # finding (Get-AllTasks reads the brackets as a wildcard), reported outside this file.
            $run.Threw | Should -BeFalse -Because $run.Message
        }

        It "rejects a prefix sibling of a root that contains a dot, a space and square brackets" {
            $run = Invoke-Discovery -TaskDirectory (Join-Path -Path $script:Odd -ChildPath 'my.proj [1]-x') -ScriptRoot $script:BracketRoot
            $run.Threw | Should -BeTrue
        }

        It "accepts a task folder when the project root is written with a .. segment" {
            $root = Join-Path -Path $script:Odd -ChildPath 'elsewhere\..\my.proj [1]'
            $run = Invoke-Discovery -TaskDirectory 'custom' -ScriptRoot $root
            $run.Threw | Should -BeFalse -Because $run.Message
        }

        It "rejects a sibling of a root that is written with a .. segment" {
            $root = Join-Path -Path $script:Odd -ChildPath 'my.proj [1]\custom\..'
            $run = Invoke-Discovery -TaskDirectory (Join-Path -Path $script:Odd -ChildPath 'my.proj [1]-x') -ScriptRoot $root
            $run.Threw | Should -BeTrue
        }

        It "rejects a sibling whose name is proj plus a trailing <What>" -Skip:$IsWindows -ForEach @(
            @{ What = 'dot'; Name = 'proj.' }
            @{ What = 'space'; Name = 'proj ' }
        ) {
            $run = Invoke-Discovery -TaskDirectory (Join-Path -Path $script:Odd -ChildPath $Name) -ScriptRoot $script:DotRoot
            $run.Threw | Should -BeTrue -Because "'$Name' is a different folder next to 'proj'"
        }

        It "accepts a different folder PROJ for the root proj on a case-sensitive file system (the compare ignores case; kept)" -Skip:($IsWindows -or $IsMacOS) {
            $run = Invoke-Discovery -TaskDirectory (Join-Path -Path $script:Odd -ChildPath 'PROJ') -ScriptRoot $script:DotRoot
            $run.Threw | Should -BeFalse -Because 'today PROJ and proj compare equal, so PROJ counts as the root itself'
        }
    }
}
