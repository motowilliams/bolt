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
            [string]$Command
        )

        $driver = Join-Path -Path $script:Root -ChildPath "driver_$(Get-Random).ps1"
        Set-Content -Path $driver -Encoding UTF8 -Value @"
Import-Module -Name '$($script:ModuleFile)' -Force
Set-Location -Path '$WorkingDirectory'
$Command
"@
        $output = (& $script:Pwsh -NoProfile -NonInteractive -File $driver 2>&1 | Out-String)
        [PSCustomObject]@{ Output = ($output -replace '\s+', ' ') }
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

    It "reports the version stamped into the module's bolt.ps1 by the release build" {
        & $script:Stamper -Path (Join-Path -Path $script:ModuleDir -ChildPath 'bolt.ps1') -Version '9.8.7' *> $null

        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command 'bolt -ShowVersion'

        $r.Output | Should -Match 'Bolt 9\.8\.7'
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
        $r.Output | Should -Not -Match 'Foo = bar'
    }
}

# Parity rule (AGENTS.md section 5): every feature change works in both the script and the module.
# A parameter added to bolt.ps1 does not reach the module until Invoke-Bolt in New-BoltModule.ps1
# declares it too. That gap is what #184 was. This test fails when the two lists differ.
Describe "Parity between bolt.ps1 and the module command" -Tag "Core", "Module" {

    It "gives Invoke-Bolt every parameter bolt.ps1 has, and nothing else" {
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
        $scriptParams = @((Get-Command -Name (Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.ps1')).Parameters.Keys | Where-Object -FilterScript { $_ -notin $common })

        $r = Invoke-ModuleBolt -WorkingDirectory $script:Project -Command '(Get-Command Invoke-Bolt).Parameters.Keys -join ","'
        $moduleParams = @(($r.Output.Trim() -split ',') | ForEach-Object -Process { $_.Trim() } | Where-Object -FilterScript { $_ -and $_ -notin $common })

        $missing = @($scriptParams | Where-Object -FilterScript { $_ -notin $moduleParams })
        $extra = @($moduleParams | Where-Object -FilterScript { $_ -notin $scriptParams })

        $missing | Should -BeNullOrEmpty -Because "bolt.ps1 parameters missing from Invoke-Bolt in New-BoltModule.ps1: $($missing -join ', ')"
        $extra | Should -BeNullOrEmpty -Because "Invoke-Bolt parameters that bolt.ps1 does not have: $($extra -join ', ')"
    }
}
