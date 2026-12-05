#Requires -Version 7.0

# Tests for install.sh, the POSIX shell installer that curl/wget users receive.
# The script hands off to PowerShell, so these tests put a fake `pwsh` on PATH
# and check what install.sh does with it. They need a POSIX `sh`; without one
# (for example a Windows machine without Git for Windows) they are skipped.

BeforeDiscovery {
    $script:ShAvailable = $null -ne (Get-Command sh -ErrorAction SilentlyContinue)
}

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:InstallScript = Join-Path -Path $script:ProjectRoot -ChildPath 'install.sh'
    $script:ShPath = (Get-Command sh -ErrorAction SilentlyContinue).Source
    $script:TempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "BoltInstallTests_$(Get-Random)"
    $script:OriginalPath = $env:PATH

    # Runs install.sh with PATH limited to $PathDirs. stdin is a pipe (as under
    # `curl | sh`), and BOLT_TTY points at $TtyFile so no real terminal is used.
    function Invoke-InstallScript {
        param(
            [string[]]$PathDirs,
            [string]$TtyFile
        )

        $env:PATH = $PathDirs -join [System.IO.Path]::PathSeparator
        $env:BOLT_TTY = $TtyFile
        Remove-Item -Path $script:FakeLog -Force -ErrorAction SilentlyContinue
        try {
            $output = '' | & $script:ShPath $script:InstallScript 2>&1
            return [PSCustomObject]@{
                ExitCode = $LASTEXITCODE
                Output   = ($output | ForEach-Object { "$_" }) -join "`n"
            }
        } finally {
            $env:PATH = $script:OriginalPath
            Remove-Item Env:\BOLT_TTY -ErrorAction SilentlyContinue
        }
    }

    New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null

    # Directory with no pwsh in it
    $script:EmptyDir = Join-Path -Path $script:TempRoot -ChildPath 'empty'
    New-Item -ItemType Directory -Path $script:EmptyDir -Force | Out-Null

    # Directory with a fake pwsh that records its arguments, environment and stdin
    $script:FakeDir = Join-Path -Path $script:TempRoot -ChildPath 'fake'
    New-Item -ItemType Directory -Path $script:FakeDir -Force | Out-Null
    $script:FakeLog = Join-Path -Path $script:TempRoot -ChildPath 'fake-pwsh.log'
    $env:FAKE_PWSH_LOG = $script:FakeLog
    $fakePwsh = @'
#!/bin/sh
{
  for a in "$@"; do printf 'arg=%s\n' "$a"; done
  printf 'url=%s\n' "${BOLT_INSTALL_URL:-}"
  IFS= read -r line || line=''
  printf 'stdin=%s\n' "$line"
} > "$FAKE_PWSH_LOG"
exit "${FAKE_PWSH_EXIT:-0}"
'@
    $fakePath = Join-Path -Path $script:FakeDir -ChildPath 'pwsh'
    [System.IO.File]::WriteAllText($fakePath, ($fakePwsh -replace "`r`n", "`n"))
    if (-not $IsWindows) {
        chmod +x $fakePath
    }

    # A readable stand-in for /dev/tty
    $script:TtyFile = Join-Path -Path $script:TempRoot -ChildPath 'tty.txt'
    [System.IO.File]::WriteAllText($script:TtyFile, "typed-by-user`n")
}

AfterAll {
    $env:PATH = $script:OriginalPath
    Remove-Item Env:\FAKE_PWSH_LOG -ErrorAction SilentlyContinue
    Remove-Item Env:\FAKE_PWSH_EXIT -ErrorAction SilentlyContinue
    if (Test-Path -Path $script:TempRoot) {
        Remove-Item -Path $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "install.sh" -Tag "Core", "InstallScript" -Skip:(-not $script:ShAvailable) {

    It "exists at the repository root" {
        Test-Path -Path $script:InstallScript | Should -BeTrue
    }

    Context "when PowerShell is not installed" {
        It "exits 1 and says PowerShell 7 is required" {
            $r = Invoke-InstallScript -PathDirs @($script:EmptyDir) -TtyFile $script:TtyFile
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'PowerShell 7'
            $r.Output | Should -Match 'https://'
        }
    }

    Context "when PowerShell is installed" {
        BeforeEach {
            Remove-Item Env:\FAKE_PWSH_EXIT -ErrorAction SilentlyContinue
        }

        It "runs the PowerShell installer through pwsh" {
            $r = Invoke-InstallScript -PathDirs @($script:FakeDir) -TtyFile $script:TtyFile
            $r.ExitCode | Should -Be 0
            $log = Get-Content -Path $script:FakeLog -Raw
            $log | Should -Match 'arg=-NoProfile'
            $log | Should -Match 'arg=-Command'
            $log | Should -Match 'iex'
        }

        It "downloads from bolt.motowilliams.com by default" {
            Invoke-InstallScript -PathDirs @($script:FakeDir) -TtyFile $script:TtyFile | Out-Null
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'url=https://bolt\.motowilliams\.com\r?\n'
        }

        It "honours BOLT_INSTALL_URL" {
            $env:BOLT_INSTALL_URL = 'https://example.test/Download.ps1'
            try {
                Invoke-InstallScript -PathDirs @($script:FakeDir) -TtyFile $script:TtyFile | Out-Null
            } finally {
                Remove-Item Env:\BOLT_INSTALL_URL -ErrorAction SilentlyContinue
            }
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'url=https://example\.test/Download\.ps1'
        }

        It "reconnects pwsh to the terminal when stdin is a pipe" {
            Invoke-InstallScript -PathDirs @($script:FakeDir) -TtyFile $script:TtyFile | Out-Null
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'stdin=typed-by-user'
        }

        It "passes pwsh's exit code through" {
            $env:FAKE_PWSH_EXIT = '3'
            $r = Invoke-InstallScript -PathDirs @($script:FakeDir) -TtyFile $script:TtyFile
            $r.ExitCode | Should -Be 3
        }

        It "exits 1 with a clear message when there is no terminal to prompt on" {
            $missing = Join-Path -Path $script:TempRoot -ChildPath 'no-such-tty'
            $r = Invoke-InstallScript -PathDirs @($script:FakeDir) -TtyFile $missing
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'terminal'
            Test-Path -Path $script:FakeLog | Should -BeFalse
        }
    }
}
