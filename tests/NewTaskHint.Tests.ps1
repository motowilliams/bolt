# -NewTask ends with a list of next steps. Its last step used to say "run bolt.ps1 once in this
# session to enable tab completion". That was wrong advice in the shell that ran -NewTask:
# bolt.ps1 registers the completer at the top of every run, before the -NewTask handler, and
# the completer re-reads the task folder on every Tab (#167). The advice only matters when
# bolt.ps1 ran in a separate process, which loses its registration when it exits.
#
# Each test runs real bolt.ps1 in a child PowerShell, in its own scratch folder with its own
# copy of bolt.ps1, so no task files land in the repository.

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

    It "does not tell you that running bolt.ps1 is needed to enable tab completion" {
        $out = Invoke-Driver -Body @'
Set-Location -Path $PSScriptRoot
& (Join-Path -Path $PSScriptRoot -ChildPath 'bolt.ps1') -NewTask build *>&1 | Out-String
'@

        $out | Should -Match 'Created task file'
        $out | Should -Not -Match 'in this session to enable tab completion'
    }

    It "limits the run-bolt.ps1-once advice to a separate pwsh process" {
        $out = Invoke-Driver -Body @'
Set-Location -Path $PSScriptRoot
& (Join-Path -Path $PSScriptRoot -ChildPath 'bolt.ps1') -NewTask build *>&1 | Out-String
'@

        $out | Should -Match '4\. Tab completion picks up the new task'
        $out | Should -Match 'separate pwsh process'
    }

    It "completes the new task right after -NewTask in the same process" {
        # The behavior step 4 relies on: no extra bolt.ps1 run is needed in this shell
        $out = Invoke-Driver -Body @'
Set-Location -Path $PSScriptRoot
$bolt = Join-Path -Path $PSScriptRoot -ChildPath 'bolt.ps1'
& $bolt -NewTask zebra *> $null
$matches = (TabExpansion2 -inputScript '.\bolt.ps1 zeb' -cursorColumn 14).CompletionMatches
"COMPLETED:" + (($matches | ForEach-Object { $_.CompletionText }) -join ',')
'@

        $out | Should -Match 'COMPLETED:.*zebra'
    }
}
