#Requires -Version 7.0

# Tests for the parameters of the generated module command (Invoke-Bolt, alias bolt) (#184).
#
# New-BoltModule.ps1 writes Bolt.psm1 with its own Invoke-Bolt function, which hands its
# parameters to the copy of bolt.ps1 next to it. The function used to declare only the task
# parameters, so `bolt -ShowVersion` bound to nothing and failed with "missing mandatory
# parameters: Task". The same gap hid -ListVariables, -AddVariable, -RemoveVariable and
# -ValidateTasks from module users.
#
# The module is built into a scratch folder and run in child PowerShell processes, so nothing
# touches the user's installed module or the repository.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:Builder = Join-Path -Path $script:ProjectRoot -ChildPath 'New-BoltModule.ps1'
    $script:Stamper = Join-Path -Path $script:ProjectRoot -ChildPath '.scripts' | Join-Path -ChildPath 'release' | Join-Path -ChildPath 'Set-ScriptVersion.ps1'
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Root = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-modparams-$(Get-Random)"
    New-Item -ItemType Directory -Path $script:Root -Force | Out-Null

    # Build the module once into the scratch folder
    $script:ModuleOut = Join-Path -Path $script:Root -ChildPath 'modules'
    New-Item -ItemType Directory -Path $script:ModuleOut -Force | Out-Null
    & $script:Builder -Install -NoImport -ModuleOutputPath $script:ModuleOut *> $null
    $script:ModuleDir = Join-Path -Path $script:ModuleOut -ChildPath 'Bolt'
    $script:ModuleFile = Join-Path -Path $script:ModuleDir -ChildPath 'Bolt.psm1'

    # A project folder with one task, and an empty folder that is not a project
    $script:Project = Join-Path -Path $script:Root -ChildPath 'project'
    New-Item -ItemType Directory -Path (Join-Path -Path $script:Project -ChildPath '.build') -Force | Out-Null
    Set-Content -Path (Join-Path -Path $script:Project -ChildPath '.build' | Join-Path -ChildPath 'Invoke-Hello.ps1') -Encoding UTF8 -Value @'
# TASK: hello
# DESCRIPTION: Says hello
# DEPENDS:
exit 0
'@
    $script:NotAProject = Join-Path -Path $script:Root -ChildPath 'plain'
    New-Item -ItemType Directory -Path $script:NotAProject -Force | Out-Null

    # Runs `bolt <arguments>` from $WorkingDirectory in a child pwsh with the scratch module loaded
    function Invoke-ModuleBolt {
        [CmdletBinding()]
        param(
            [string]$WorkingDirectory,
            [string]$Command,
            [string]$ModuleFile = $script:ModuleFile
        )

        # Single-quoted PowerShell strings: double any apostrophe in a path
        $moduleLiteral = $ModuleFile.Replace("'", "''")
        $dirLiteral = $WorkingDirectory.Replace("'", "''")
        $driver = Join-Path -Path $script:Root -ChildPath "driver_$(Get-Random).ps1"
        Set-Content -Path $driver -Encoding UTF8 -Value @"
Import-Module -Name '$moduleLiteral' -Force
Set-Location -Path '$dirLiteral'
$Command
"@
        $output = (& $script:Pwsh -NoProfile -NonInteractive -File $driver 2>&1 | Out-String)
        [PSCustomObject]@{
            Output   = ($output -replace '\s+', ' ')
            ExitCode = $LASTEXITCODE
        }
    }
}

AfterAll {
    if ((Test-Path -Path $script:Root) -and $script:Root -like '*bolt-modparams-*') {
        Remove-Item -Path $script:Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "bolt -ShowVersion in the module" -Tag "Core", "Module" {

    It "prints the version" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -ShowVersion'

        $r.Output | Should -Match 'Bolt 0\.0\.0-dev'
    }

    It "works outside a project, where there is no .build folder" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:NotAProject -Command 'bolt -ShowVersion'

        $r.Output | Should -Match 'Bolt 0\.0\.0-dev'
        $r.Output | Should -Not -Match 'Could not find'
    }

    It "reports the version that Set-ScriptVersion.ps1 stamps into the module's bolt.ps1" {
        # A copy of the module, so the other tests keep the unstamped one
        $stampedDir = Join-Path -Path $script:Root -ChildPath 'stamped'
        Copy-Item -Path $script:ModuleDir -Destination $stampedDir -Recurse
        & $script:Stamper -Path (Join-Path -Path $stampedDir -ChildPath 'bolt.ps1') -Version '9.8.7' *> $null

        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -ModuleFile (Join-Path -Path $stampedDir -ChildPath 'Bolt.psm1') -Command 'bolt -ShowVersion'

        $r.Output | Should -Match 'Bolt 9\.8\.7'
    }

    It "exits 0 and prints the version" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -ShowVersion'

        $r.ExitCode | Should -Be 0
    }

    It "still works with a common parameter such as -Verbose" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:NotAProject -Command 'bolt -ShowVersion -Verbose'

        $r.Output | Should -Match 'Bolt 0\.0\.0-dev'
        $r.ExitCode | Should -Be 0
    }

    # bolt.ps1 does not allow -ShowVersion with anything else, and fails. The module must fail too,
    # not print the version and ignore the rest.
    It "fails, like bolt.ps1, when it is combined with a task" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt hello -ShowVersion'

        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Not -Match 'Bolt 0\.0\.0-dev'
    }

    It "fails, like bolt.ps1, when it is combined with -ListTasks" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -ShowVersion -ListTasks'

        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Not -Match 'Bolt 0\.0\.0-dev'
    }

    # An explicit -TaskDirectory counts as another parameter, even when it equals the default
    It "fails, like bolt.ps1, when it is combined with an explicit -TaskDirectory .build" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -ShowVersion -TaskDirectory .build'

        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Not -Match 'Bolt 0\.0\.0-dev'
    }

    # Outside a project the .build search must not hide bolt.ps1's own error
    It "fails with the parameter-set error, not the missing .build message, outside a project" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:NotAProject -Command 'bolt -ShowVersion -ListTasks'

        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Not -Match 'Could not find'
        $r.Output | Should -Not -Match 'Bolt 0\.0\.0-dev'
    }
}

Describe "Exit codes in the module match bolt.ps1" -Tag "Core", "Module" {

    It "exits 1 when a variable parameter follows a task name" -ForEach @(
        @{ Arguments = '-Name x' }
        @{ Arguments = '-Value x' }
        @{ Arguments = '-VariableName x' }
        @{ Arguments = '-ListVariables' }
    ) {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command "bolt hello $Arguments"

        $r.ExitCode | Should -Be 1
    }

    It "exits 1 when -AddVariable has no -Name" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -AddVariable'

        $r.ExitCode | Should -Be 1
    }

    # exit would close an interactive console, so a rejected call must throw instead. A caller
    # can then catch it and carry on, while a CI step (pwsh -File or -Command) still gets exit 1.
    It "throws on a rejected parameter combination, so the caller can carry on" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command "try { bolt hello -Name x } catch { 'CAUGHT' + 'YES' }; 'ALIVE' + 'YES'"

        # The markers are built at run time: PowerShell echoes the source line in its error text
        $r.Output | Should -Match 'CAUGHTYES'
        $r.Output | Should -Match 'ALIVEYES'
        $r.ExitCode | Should -Be 0
    }

    It "exits 0 for a task that succeeds" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt hello'

        $r.ExitCode | Should -Be 0
    }
}

Describe "Other bolt.ps1 parameters in the module" -Tag "Core", "Module" {

    It "-ValidateTasks prints the validation report" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -ValidateTasks'

        $r.Output | Should -Match 'Task Validation Report'
    }

    It "-ListVariables prints the variables" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -ListVariables'

        $r.Output | Should -Match 'Bolt Configuration Variables'
    }

    It "-AddVariable and -RemoveVariable change bolt.settings.json" {
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -AddVariable -Name Foo -Value bar; bolt -ListVariables'
        $r.Output | Should -Match 'Foo = bar'

        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -RemoveVariable -VariableName Foo; bolt -ListVariables'
        $r.Output | Should -Match 'removed successfully'
        $r.Output | Should -Match 'Bolt Configuration Variables'
        $r.Output | Should -Not -Match 'Foo = bar'
    }
}

# Parity rule (AGENTS.md section 5): every feature change works in both the script and the module.
# A parameter added to bolt.ps1 does not reach the module until Invoke-Bolt in New-BoltModule.ps1
# declares it too. That gap is what #184 was. This test fails when the two lists differ in a
# parameter name, its type, or its aliases (for example -Help for -ListTasks).
#
# It does not check parameter sets, mandatory flags, positions or validation, how a value is passed
# on to bolt.ps1, behavior, messages or the module's tab completer. The other tests in this file
# cover behavior for the parameters they name.
Describe "Parity between bolt.ps1 and the module command" -Tag "Core", "Module" {

    It "gives Invoke-Bolt the same parameters, types and aliases as bolt.ps1" {
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters

        # One line per parameter: name:type:aliases
        $scriptSignature = @((Get-Command -Name (Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.ps1')).Parameters.GetEnumerator() |
            Where-Object -FilterScript { $_.Key -notin $common } |
            ForEach-Object -Process { '{0}:{1}:{2}' -f $_.Key, $_.Value.ParameterType.Name, (($_.Value.Aliases | Sort-Object) -join '+') } |
            Sort-Object)

        $moduleCommand = @'
(Get-Command Invoke-Bolt).Parameters.GetEnumerator() | ForEach-Object { '{0}:{1}:{2}' -f $_.Key, $_.Value.ParameterType.Name, (($_.Value.Aliases | Sort-Object) -join '+') } | ForEach-Object { $_ } | Join-String -Separator ';'
'@
        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command $moduleCommand
        $moduleSignature = @(($r.Output.Trim() -split ';') |
            ForEach-Object -Process { $_.Trim() } |
            Where-Object -FilterScript { $_ -and ($_ -split ':')[0] -notin $common } |
            Sort-Object)

        $missing = @($scriptSignature | Where-Object -FilterScript { $_ -notin $moduleSignature })
        $extra = @($moduleSignature | Where-Object -FilterScript { $_ -notin $scriptSignature })

        $missing | Should -BeNullOrEmpty -Because "bolt.ps1 has these (name:type:aliases), Invoke-Bolt in New-BoltModule.ps1 does not: $($missing -join ', ')"
        $extra | Should -BeNullOrEmpty -Because "Invoke-Bolt has these (name:type:aliases), bolt.ps1 does not: $($extra -join ', ')"
    }
}
