#Requires -Version 7.0

# Tests for install.sh, the POSIX shell installer that curl/wget users receive.
# The script hands off to PowerShell, so these tests put a fake `pwsh` on PATH
# and check what install.sh does with it. They need a POSIX `sh`; without one
# (for example a Windows machine without Git for Windows) they are skipped.

BeforeDiscovery {
    $script:ShAvailable = $null -ne (Get-Command sh -ErrorAction SilentlyContinue)
    # A pseudo-terminal comes from the `script` tool (util-linux on Linux, BSD on macOS)
    $script:PtyAvailable = ($IsLinux -or $IsMacOS) -and ($null -ne (Get-Command script -ErrorAction SilentlyContinue))
}

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:InstallScript = Join-Path -Path $script:ProjectRoot -ChildPath 'install.sh'
    $script:ShPath = (Get-Command sh -ErrorAction SilentlyContinue).Source
    $script:TempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "BoltInstallTests_$(Get-Random)"
    $script:OriginalPath = $env:PATH

    # Runs install.sh with PATH limited to $PathDirs. stdin is a pipe, as under `curl | sh`.
    function Invoke-InstallScript {
        param(
            [string[]]$PathDirs
        )

        $env:PATH = $PathDirs -join [System.IO.Path]::PathSeparator
        Remove-Item -Path $script:FakeLog -Force -ErrorAction SilentlyContinue
        try {
            $output = '' | & $script:ShPath $script:InstallScript 2>&1
            return [PSCustomObject]@{
                ExitCode = $LASTEXITCODE
                Output   = ($output | ForEach-Object { "$_" }) -join "`n"
            }
        } finally {
            $env:PATH = $script:OriginalPath
        }
    }

    $script:ScriptTool = (Get-Command script -ErrorAction SilentlyContinue).Source
    $script:SetsidTool = (Get-Command setsid -ErrorAction SilentlyContinue).Source

    # Runs install.sh as `printf '' | sh install.sh` inside a pseudo-terminal, so the shell has a
    # controlling terminal (/dev/tty can be opened) while stdin is still a pipe, as when a person
    # types `curl ... | sh` in a terminal. The flags of `script` differ: util-linux (Linux) takes
    # -qec <command> <file>, BSD (macOS) takes -q <file> <command...>.
    function Invoke-InstallScriptInTerminal {
        param([string[]]$PathDirs)

        $command = "printf '' | '$($script:ShPath)' '$($script:InstallScript)'"
        $env:PATH = $PathDirs -join [System.IO.Path]::PathSeparator
        Remove-Item -Path $script:FakeLog -Force -ErrorAction SilentlyContinue
        try {
            if ($IsMacOS) {
                $output = '' | & $script:ScriptTool -q /dev/null $script:ShPath -c $command 2>&1
            } else {
                $output = '' | & $script:ScriptTool -qec $command /dev/null 2>&1
            }
            return [PSCustomObject]@{ Output = ($output | ForEach-Object { "$_" }) -join "`n" }
        } finally {
            $env:PATH = $script:OriginalPath
        }
    }

    # Runs install.sh with no controlling terminal: a new session (setsid) means /dev/tty cannot be
    # opened, which is the case in CI and in containers. stdin is a pipe.
    function Invoke-InstallScriptWithoutTerminal {
        param([string[]]$PathDirs)

        $env:PATH = $PathDirs -join [System.IO.Path]::PathSeparator
        Remove-Item -Path $script:FakeLog -Force -ErrorAction SilentlyContinue
        try {
            $output = '' | & $script:SetsidTool -w $script:ShPath $script:InstallScript 2>&1
            return [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = ($output | ForEach-Object { "$_" }) -join "`n" }
        } finally {
            $env:PATH = $script:OriginalPath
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
  if [ -t 0 ]; then
    printf 'stdin-is-terminal=yes\n'
  else
    printf 'stdin-is-terminal=no\n'
    IFS= read -r line || line=''
    printf 'stdin=%s\n' "$line"
  fi
} > "$FAKE_PWSH_LOG"
exit "${FAKE_PWSH_EXIT:-0}"
'@
    $fakePath = Join-Path -Path $script:FakeDir -ChildPath 'pwsh'
    [System.IO.File]::WriteAllText($fakePath, ($fakePwsh -replace "`r`n", "`n"))
    if (-not $IsWindows) {
        chmod +x $fakePath
    }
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

    # GitHub Actions sets CI=true. install.sh does not use the terminal when CI or
    # BOLT_INSTALL_DEFAULTS is set (#199), so clear both: the tests that expect the terminal must
    # pass on CI runners too. AfterEach puts the caller's values back.
    BeforeEach {
        $script:SavedCI = $env:CI
        $script:SavedDefaults = $env:BOLT_INSTALL_DEFAULTS
        Remove-Item -Path Env:\CI -ErrorAction SilentlyContinue
        Remove-Item -Path Env:\BOLT_INSTALL_DEFAULTS -ErrorAction SilentlyContinue
    }

    AfterEach {
        if ($null -eq $script:SavedCI) { Remove-Item -Path Env:\CI -ErrorAction SilentlyContinue } else { $env:CI = $script:SavedCI }
        if ($null -eq $script:SavedDefaults) { Remove-Item -Path Env:\BOLT_INSTALL_DEFAULTS -ErrorAction SilentlyContinue } else { $env:BOLT_INSTALL_DEFAULTS = $script:SavedDefaults }
    }

    It "exists at the repository root" {
        Test-Path -Path $script:InstallScript | Should -BeTrue
    }

    Context "when PowerShell is not installed" {
        It "exits 1 and says PowerShell 7 is required" {
            $r = Invoke-InstallScript -PathDirs @($script:EmptyDir)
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
            $r = Invoke-InstallScript -PathDirs @($script:FakeDir)
            $r.ExitCode | Should -Be 0
            $log = Get-Content -Path $script:FakeLog -Raw
            $log | Should -Match 'arg=-NoProfile'
            $log | Should -Match 'arg=-Command'
            $log | Should -Match 'iex'
        }

        It "downloads from bolt.motowilliams.com by default" {
            Invoke-InstallScript -PathDirs @($script:FakeDir) | Out-Null
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'url=https://bolt\.motowilliams\.com\r?\n'
        }

        It "honours BOLT_INSTALL_URL" {
            $env:BOLT_INSTALL_URL = 'https://example.test/install.ps1'
            try {
                Invoke-InstallScript -PathDirs @($script:FakeDir) | Out-Null
            } finally {
                Remove-Item Env:\BOLT_INSTALL_URL -ErrorAction SilentlyContinue
            }
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'url=https://example\.test/install\.ps1'
        }

        It "passes pwsh's exit code through" {
            $env:FAKE_PWSH_EXIT = '3'
            $r = Invoke-InstallScript -PathDirs @($script:FakeDir)
            $r.ExitCode | Should -Be 3
        }

        # The installer treats having no one to ask as "no", so a pipe on stdin and no terminal (CI, containers) is fine
        It "runs without a terminal" {
            $r = Invoke-InstallScript -PathDirs @($script:FakeDir)
            $r.ExitCode | Should -Be 0
            Test-Path -Path $script:FakeLog | Should -BeTrue
        }
    }

    # Issue #199: `curl ... | sh` gives pwsh the pipe as stdin, so the installer cannot ask its two
    # questions on Linux and macOS. The install must work the same on every platform: ask when a
    # terminal is available, take the defaults when there is none.
    Context "terminal handling (#199)" {
        BeforeEach {
            Remove-Item Env:\FAKE_PWSH_EXIT -ErrorAction SilentlyContinue
        }

        It "gives pwsh the terminal as stdin when one is available" -Skip:(-not $script:PtyAvailable) {
            Invoke-InstallScriptInTerminal -PathDirs @($script:FakeDir) | Out-Null

            Test-Path -Path $script:FakeLog | Should -BeTrue
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'stdin-is-terminal=yes'
        }

        # A terminal with nobody on it (docker run -t, a CI job with a pty) would hang the questions
        # forever, so the opt-outs keep the pipe as stdin even when /dev/tty can be opened
        It "keeps the pipe as stdin even with a terminal when <Name>" -Skip:(-not $script:PtyAvailable) -ForEach @(
            @{ Name = 'CI is true'; Var = 'CI'; Value = 'true' }
            @{ Name = 'CI is any other non-empty value'; Var = 'CI'; Value = 'yes' }
            @{ Name = 'BOLT_INSTALL_DEFAULTS is 1'; Var = 'BOLT_INSTALL_DEFAULTS'; Value = '1' }
        ) {
            Set-Item -Path "Env:\$Var" -Value $Value

            Invoke-InstallScriptInTerminal -PathDirs @($script:FakeDir) | Out-Null

            Test-Path -Path $script:FakeLog | Should -BeTrue
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'stdin-is-terminal=no'
        }

        # Guards: these values are not opt-outs, so the terminal is still used
        It "still gives pwsh the terminal when <Name>" -Skip:(-not $script:PtyAvailable) -ForEach @(
            @{ Name = 'CI is empty'; Var = 'CI'; Value = '' }
            @{ Name = 'BOLT_INSTALL_DEFAULTS is 0'; Var = 'BOLT_INSTALL_DEFAULTS'; Value = '0' }
        ) {
            Set-Item -Path "Env:\$Var" -Value $Value

            Invoke-InstallScriptInTerminal -PathDirs @($script:FakeDir) | Out-Null

            Get-Content -Path $script:FakeLog -Raw | Should -Match 'stdin-is-terminal=yes'
        }

        # Guard: with no terminal, the pipe must stay as stdin so CI and containers take the defaults
        It "leaves stdin as it is when there is no terminal" -Skip:(-not ($script:ShAvailable -and ($IsLinux -or $IsMacOS))) {
            if (-not $script:SetsidTool) {
                Set-ItResult -Skipped -Because 'setsid is not installed (macOS has none), so a run without a controlling terminal cannot be set up'
                return
            }
            $r = Invoke-InstallScriptWithoutTerminal -PathDirs @($script:FakeDir)

            $r.ExitCode | Should -Be 0
            Get-Content -Path $script:FakeLog -Raw | Should -Match 'stdin-is-terminal=no'
        }
    }
}
