# -NewTask ends with a list of next steps. The last one says to run bolt.ps1 once in the
# session to turn on tab completion. That is wrong advice when bolt.ps1 already ran in this
# same PowerShell process, because running it is what registers the completer (the installer
# does exactly that before it creates the sample task, #167). It is right when the
# registration is lost: bolt.ps1 ran in a child process that has since exited.
#
# Each test runs real bolt.ps1 in a child PowerShell, in its own scratch folder with its own
# copy of bolt.ps1, so no task files land in the repository and the Pester process's own
# completer state does not matter.

BeforeAll {
    $script:BoltScript = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'bolt.ps1'
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Root = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-hint-$(Get-Random)"
    New-Item -ItemType Directory -Path $script:Root -Force | Out-Null

    # Runs a driver script in a fresh folder that holds a copy of bolt.ps1, returns its output
    function Invoke-Driver {
        param([string]$Body)

        $dir = Join-Path -Path $script:Root -ChildPath "case_$(Get-Random)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path $script:BoltScript -Destination $dir
        $driver = Join-Path -Path $dir -ChildPath 'driver.ps1'
        Set-Content -Path $driver -Value $Body -Encoding UTF8

        (& $script:Pwsh -NoProfile -File $driver 2>&1 | Out-String)
    }
}

AfterAll {
    if (Test-Path -Path $script:Root) {
        Remove-Item -Path $script:Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "-NewTask next steps and tab completion" -Tag "Core" {

    It "still tells you to run bolt.ps1 once when this is the first run in the process" {
        $out = Invoke-Driver -Body @'
Set-Location -Path $PSScriptRoot
& (Join-Path -Path $PSScriptRoot -ChildPath 'bolt.ps1') -NewTask build *>&1 | Out-String
'@

        $out | Should -Match 'Created task file'
        $out | Should -Match 'enable tab completion'
    }

    It "leaves out that step when bolt.ps1 already ran in this same process" {
        # This is the installer's order: -ListTasks first, then -NewTask
        $out = Invoke-Driver -Body @'
Set-Location -Path $PSScriptRoot
$bolt = Join-Path -Path $PSScriptRoot -ChildPath 'bolt.ps1'
& $bolt -ListTasks *> $null
& $bolt -NewTask build *>&1 | Out-String
'@

        $out | Should -Match 'Created task file'
        $out | Should -Match 'Run ''\.\\bolt\.ps1 build'' to execute your task'
        $out | Should -Not -Match 'enable tab completion'
    }

    It "keeps that step when bolt.ps1 ran earlier only in a parent process" {
        # The parent registered a completer, but a child process has its own session, so
        # the registration is lost when the child exits and the step is still needed.
        $out = Invoke-Driver -Body @'
Set-Location -Path $PSScriptRoot
$bolt = Join-Path -Path $PSScriptRoot -ChildPath 'bolt.ps1'
& $bolt -ListTasks *> $null
$pwsh = (Get-Process -Id $PID).Path
& $pwsh -NoProfile -File $bolt -NewTask build
'@

        $out | Should -Match 'Created task file'
        $out | Should -Match 'enable tab completion'
    }
}
