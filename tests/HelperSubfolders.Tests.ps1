#Requires -Version 7.0

BeforeAll {
    $script:BoltScript = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'bolt.ps1'
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Root = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-helpers-$(Get-Random)"
    New-Item -ItemType Directory -Path $script:Root -Force | Out-Null

    function New-CaseProject {
        $dir = Join-Path -Path $script:Root -ChildPath "case_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path $script:BoltScript -Destination (Join-Path -Path $dir -ChildPath 'bolt.ps1') -Force
        return $dir
    }

    function Invoke-BoltCase {
        param(
            [Parameter(Mandatory)]
            [string]$ProjectDir,

            [string[]]$Arguments = @()
        )

        $stdoutFile = Join-Path -Path $ProjectDir -ChildPath "stdout_$(Get-Random).txt"
        $stderrFile = Join-Path -Path $ProjectDir -ChildPath "stderr_$(Get-Random).txt"
        $boltFile = Join-Path -Path $ProjectDir -ChildPath 'bolt.ps1'

        $proc = Start-Process -FilePath $script:Pwsh `
            -ArgumentList (@('-NoProfile', '-File', $boltFile) + $Arguments) `
            -WorkingDirectory $ProjectDir `
            -Wait `
            -NoNewWindow `
            -PassThru `
            -RedirectStandardOutput $stdoutFile `
            -RedirectStandardError $stderrFile

        $stdout = if (Test-Path -Path $stdoutFile) { Get-Content -Path $stdoutFile -Raw -ErrorAction SilentlyContinue } else { '' }
        $stderr = if (Test-Path -Path $stderrFile) { Get-Content -Path $stderrFile -Raw -ErrorAction SilentlyContinue } else { '' }

        return [PSCustomObject]@{
            ExitCode = $proc.ExitCode
            Output   = [string]$stdout
            Error    = [string]$stderr
            Combined = ([string]$stdout + [string]$stderr)
        }
    }

    function Invoke-CompletionDriver {
        param(
            [Parameter(Mandatory)]
            [string]$ProjectDir,

            [Parameter(Mandatory)]
            [string[]]$InputScripts
        )

        $lines = @(
            'Set-Location -Path $PSScriptRoot'
            '$bolt = Join-Path -Path $PSScriptRoot -ChildPath ''bolt.ps1'''
            '& $bolt -ListTasks *> $null'
        )
        for ($i = 0; $i -lt $InputScripts.Count; $i++) {
            $escaped = $InputScripts[$i] -replace "'", "''"
            $col = $InputScripts[$i].Length
            $lines += "`$m = (TabExpansion2 -inputScript '$escaped' -cursorColumn $col).CompletionMatches"
            $lines += "`"MATCH_$($i):`" + ((`$m | Where-Object { `$_.ResultType -eq 'ParameterValue' } | ForEach-Object { `$_.CompletionText }) -join ',')"
        }

        $driver = Join-Path -Path $ProjectDir -ChildPath "driver_$(Get-Random).ps1"
        Set-Content -Path $driver -Value ($lines -join "`n") -Encoding UTF8
        return (& $script:Pwsh -NoProfile -File $driver 2>&1 | Out-String)
    }
}

AfterAll {
    if (Test-Path -Path $script:Root) {
        Remove-Item -Path $script:Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "Helper subfolders starting with dot or underscore" -Tag "Core" {

    Context "Default .build directory" {
        It "skips .tools and _tools silently in -ListTasks, -ValidateTasks, and tab completion" {
            $proj = New-CaseProject
            $buildDir = Join-Path -Path $proj -ChildPath '.build'
            $dotToolsDir = Join-Path -Path $buildDir -ChildPath '.tools'
            $underToolsDir = Join-Path -Path $buildDir -ChildPath '_tools'
            New-Item -ItemType Directory -Path $dotToolsDir -Force | Out-Null
            New-Item -ItemType Directory -Path $underToolsDir -Force | Out-Null

            Set-Content -Path (Join-Path -Path $buildDir -ChildPath 'Invoke-Deploy.ps1') -Encoding UTF8 -Value @'
# TASK: deploy
# DESCRIPTION: Deploys application
# DEPENDS:
Write-Host "Deploying"
exit 0
'@
            Set-Content -Path (Join-Path -Path $dotToolsDir -ChildPath 'Invoke-SqlFile.ps1') -Encoding UTF8 -Value @'
# TASK: sqlfile
# DESCRIPTION: Helper script in dot folder
Write-Host "dot-helper"
'@
            Set-Content -Path (Join-Path -Path $underToolsDir -ChildPath 'Invoke-SeedData.ps1') -Encoding UTF8 -Value @'
# TASK: seeddata
# DESCRIPTION: Helper script in underscore folder
Write-Host "underscore-helper"
'@

            $listResult = Invoke-BoltCase -ProjectDir $proj -Arguments @('-ListTasks')
            $listResult.ExitCode | Should -Be 0
            $listResult.Output | Should -Match '\bdeploy\b'
            $listResult.Combined | Should -Not -Match 'sqlfile'
            $listResult.Combined | Should -Not -Match 'seeddata'
            $listResult.Combined | Should -Not -Match 'Skipping directory'
            $listResult.Combined | Should -Not -Match 'WARNING:'

            $validateResult = Invoke-BoltCase -ProjectDir $proj -Arguments @('-ValidateTasks')
            $validateResult.ExitCode | Should -Be 0
            $validateResult.Combined | Should -Not -Match 'Skipping directory'
            $validateResult.Combined | Should -Not -Match 'sqlfile'
            $validateResult.Combined | Should -Not -Match 'seeddata'

            $compOut = Invoke-CompletionDriver -ProjectDir $proj -InputScripts @(
                '.\bolt.ps1 dep'
                '.\bolt.ps1 sql'
                '.\bolt.ps1 seed'
                '.\bolt.ps1 .tools'
                '.\bolt.ps1 _tools'
                '.\bolt.ps1 tools'
            )
            $compOut | Should -Match 'MATCH_0:deploy'
            $compOut | Should -Match 'MATCH_1:\s*$'
            $compOut | Should -Match 'MATCH_2:\s*$'
            $compOut | Should -Match 'MATCH_3:\s*$'
            $compOut | Should -Match 'MATCH_4:\s*$'
            $compOut | Should -Match 'MATCH_5:\s*$'
            $compOut | Should -Not -Match 'Skipping directory'
        }

        It "lets a task call helper scripts in .build/.tools and .build/_tools via TaskScriptRoot" {
            $proj = New-CaseProject
            $buildDir = Join-Path -Path $proj -ChildPath '.build'
            $dotToolsDir = Join-Path -Path $buildDir -ChildPath '.tools'
            $underToolsDir = Join-Path -Path $buildDir -ChildPath '_tools'
            New-Item -ItemType Directory -Path $dotToolsDir -Force | Out-Null
            New-Item -ItemType Directory -Path $underToolsDir -Force | Out-Null

            Set-Content -Path (Join-Path -Path $dotToolsDir -ChildPath 'Invoke-SqlFile.ps1') -Encoding UTF8 -Value @'
param([string]$Target)
Write-Host "dot-sql:$Target"
'@
            Set-Content -Path (Join-Path -Path $underToolsDir -ChildPath 'Invoke-SeedData.ps1') -Encoding UTF8 -Value @'
param([string]$Dataset)
Write-Host "underscore-seed:$Dataset"
'@
            Set-Content -Path (Join-Path -Path $buildDir -ChildPath 'Invoke-Deploy.ps1') -Encoding UTF8 -Value @'
# TASK: deploy
# DESCRIPTION: Calls helper scripts
# DEPENDS:
& (Join-Path -Path $TaskScriptRoot -ChildPath '.tools' | Join-Path -ChildPath 'Invoke-SqlFile.ps1') -Target 'schema.sql'
& (Join-Path -Path $TaskScriptRoot -ChildPath '_tools' | Join-Path -ChildPath 'Invoke-SeedData.ps1') -Dataset 'baseline'
exit 0
'@

            $runResult = Invoke-BoltCase -ProjectDir $proj -Arguments @('deploy')
            $runResult.ExitCode | Should -Be 0
            $runResult.Output | Should -Match 'dot-sql:schema\.sql'
            $runResult.Output | Should -Match 'underscore-seed:baseline'
            $runResult.Combined | Should -Not -Match 'Skipping directory'
            $runResult.Combined | Should -Not -Match 'WARNING:'
        }

        It "still prints a warning for subfolders with other invalid namespace names" {
            $proj = New-CaseProject
            $buildDir = Join-Path -Path $proj -ChildPath '.build'
            $dotToolsDir = Join-Path -Path $buildDir -ChildPath '.tools'
            $underToolsDir = Join-Path -Path $buildDir -ChildPath '_tools'
            $invalidDir = Join-Path -Path $buildDir -ChildPath 'Tools'
            New-Item -ItemType Directory -Path $dotToolsDir -Force | Out-Null
            New-Item -ItemType Directory -Path $underToolsDir -Force | Out-Null
            New-Item -ItemType Directory -Path $invalidDir -Force | Out-Null

            Set-Content -Path (Join-Path -Path $dotToolsDir -ChildPath 'Invoke-DotHelper.ps1') -Encoding UTF8 -Value 'Write-Host "dot"'
            Set-Content -Path (Join-Path -Path $underToolsDir -ChildPath 'Invoke-UnderHelper.ps1') -Encoding UTF8 -Value 'Write-Host "under"'
            Set-Content -Path (Join-Path -Path $invalidDir -ChildPath 'Invoke-BadHelper.ps1') -Encoding UTF8 -Value 'Write-Host "bad"'

            $listResult = Invoke-BoltCase -ProjectDir $proj -Arguments @('-ListTasks')
            $listResult.ExitCode | Should -Be 0
            $listResult.Combined | Should -Match "Skipping directory 'Tools' - namespace contains invalid characters"
            $listResult.Combined | Should -Not -Match "Skipping directory '\.tools'"
            $listResult.Combined | Should -Not -Match "Skipping directory '_tools'"
            $listResult.Combined | Should -Not -Match 'Tools-badhelper'
        }

        It "does not auto-import *.psm1 modules from .tools or _tools into parent tasks" {
            $proj = New-CaseProject
            $buildDir = Join-Path -Path $proj -ChildPath '.build'
            $dotToolsDir = Join-Path -Path $buildDir -ChildPath '.tools'
            $underToolsDir = Join-Path -Path $buildDir -ChildPath '_tools'
            New-Item -ItemType Directory -Path $dotToolsDir -Force | Out-Null
            New-Item -ItemType Directory -Path $underToolsDir -Force | Out-Null

            Set-Content -Path (Join-Path -Path $dotToolsDir -ChildPath 'DotHelper.psm1') -Encoding UTF8 -Value @'
function Get-DotModuleValue { 'dot-module' }
Export-ModuleMember -Function Get-DotModuleValue
'@
            Set-Content -Path (Join-Path -Path $underToolsDir -ChildPath 'UnderHelper.psm1') -Encoding UTF8 -Value @'
function Get-UnderModuleValue { 'under-module' }
Export-ModuleMember -Function Get-UnderModuleValue
'@
            Set-Content -Path (Join-Path -Path $buildDir -ChildPath 'Invoke-Probe.ps1') -Encoding UTF8 -Value @'
# TASK: probe
# DESCRIPTION: Verifies helper modules are not auto-imported
# DEPENDS:
$hasDot = [bool](Get-Command -Name Get-DotModuleValue -ErrorAction SilentlyContinue)
$hasUnder = [bool](Get-Command -Name Get-UnderModuleValue -ErrorAction SilentlyContinue)
Write-Host "dot=$hasDot under=$hasUnder"
exit 0
'@

            $runResult = Invoke-BoltCase -ProjectDir $proj -Arguments @('probe')
            $runResult.ExitCode | Should -Be 0
            $runResult.Output | Should -Match 'dot=False under=False'
            $runResult.Combined | Should -Not -Match 'Skipping directory'
        }
    }

    Context "Custom -TaskDirectory" {
        It "behaves the same for .tools and _tools inside a custom task directory" {
            $proj = New-CaseProject
            $customDir = Join-Path -Path $proj -ChildPath 'mybuild'
            $dotToolsDir = Join-Path -Path $customDir -ChildPath '.tools'
            $underToolsDir = Join-Path -Path $customDir -ChildPath '_tools'
            New-Item -ItemType Directory -Path $dotToolsDir -Force | Out-Null
            New-Item -ItemType Directory -Path $underToolsDir -Force | Out-Null

            Set-Content -Path (Join-Path -Path $dotToolsDir -ChildPath 'Invoke-SqlFile.ps1') -Encoding UTF8 -Value @'
param([string]$Target)
Write-Host "custom-dot-sql:$Target"
'@
            Set-Content -Path (Join-Path -Path $underToolsDir -ChildPath 'Invoke-SeedData.ps1') -Encoding UTF8 -Value @'
param([string]$Dataset)
Write-Host "custom-underscore-seed:$Dataset"
'@
            Set-Content -Path (Join-Path -Path $customDir -ChildPath 'Invoke-Migrate.ps1') -Encoding UTF8 -Value @'
# TASK: migrate
# DESCRIPTION: Calls helper scripts from custom task directory
# DEPENDS:
& (Join-Path -Path $TaskScriptRoot -ChildPath '.tools' | Join-Path -ChildPath 'Invoke-SqlFile.ps1') -Target 'v2.sql'
& (Join-Path -Path $TaskScriptRoot -ChildPath '_tools' | Join-Path -ChildPath 'Invoke-SeedData.ps1') -Dataset 'prod'
exit 0
'@

            $listResult = Invoke-BoltCase -ProjectDir $proj -Arguments @('-TaskDirectory', 'mybuild', '-ListTasks')
            $listResult.ExitCode | Should -Be 0
            $listResult.Output | Should -Match '\bmigrate\b'
            $listResult.Combined | Should -Not -Match 'sqlfile'
            $listResult.Combined | Should -Not -Match 'seeddata'
            $listResult.Combined | Should -Not -Match 'Skipping directory'
            $listResult.Combined | Should -Not -Match 'WARNING:'

            $runResult = Invoke-BoltCase -ProjectDir $proj -Arguments @('-TaskDirectory', 'mybuild', 'migrate')
            $runResult.ExitCode | Should -Be 0
            $runResult.Output | Should -Match 'custom-dot-sql:v2\.sql'
            $runResult.Output | Should -Match 'custom-underscore-seed:prod'
            $runResult.Combined | Should -Not -Match 'Skipping directory'

            $compOut = Invoke-CompletionDriver -ProjectDir $proj -InputScripts @(
                '.\bolt.ps1 -TaskDirectory mybuild mig'
                '.\bolt.ps1 -TaskDirectory mybuild sql'
                '.\bolt.ps1 -TaskDirectory mybuild seed'
                '.\bolt.ps1 -TaskDirectory mybuild tools'
            )
            $compOut | Should -Match 'MATCH_0:migrate'
            $compOut | Should -Match 'MATCH_1:\s*$'
            $compOut | Should -Match 'MATCH_2:\s*$'
            $compOut | Should -Match 'MATCH_3:\s*$'
        }
    }
}
