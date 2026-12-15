#Requires -Version 7.0

# Tests for install.ps1 when standard input is redirected (issue #198), as in `curl ... | sh`
# and in CI. There is no terminal to ask on then, so the installer must ask nothing and take
# the defaults: save the schema file, create no .build, print "Skipped" and "Next steps".
#
# The real install.ps1 runs in a child PowerShell with stdin redirected from a pipe that is
# closed at once. GitHub is faked in the child: a driver script defines Invoke-RestMethod and
# Invoke-WebRequest functions that serve a real zip with a real checksum, built here.
#
# These tests check what the installer prints and writes. They do not prove that the terminal
# garbling seen in WSL (cursor jumps to the top at the first question) is fixed, because that
# cannot be reproduced here.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:InstallScript = Join-Path -Path $script:ProjectRoot -ChildPath 'install.ps1'
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:TempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "BoltInstallStdinTests_$(Get-Random)"
    New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null

    # A release archive: Bolt/bolt.ps1 (the real one) and the schema, plus its .sha256 file
    $stage = Join-Path -Path $script:TempRoot -ChildPath 'stage'
    New-Item -ItemType Directory -Path (Join-Path -Path $stage -ChildPath 'Bolt') -Force | Out-Null
    Copy-Item -Path (Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.ps1') -Destination (Join-Path -Path $stage -ChildPath 'Bolt')
    Copy-Item -Path (Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.settings.schema.json') -Destination (Join-Path -Path $stage -ChildPath 'Bolt')
    $script:ZipPath = Join-Path -Path $script:TempRoot -ChildPath 'Bolt-v9.9.9.zip'
    Compress-Archive -Path (Join-Path -Path $stage -ChildPath 'Bolt') -DestinationPath $script:ZipPath
    $script:ShaPath = Join-Path -Path $script:TempRoot -ChildPath 'good.sha256'
    Set-Content -Path $script:ShaPath -Value "$((Get-FileHash -Path $script:ZipPath -Algorithm SHA256).Hash)  Bolt-v9.9.9.zip"

    # Driver run by the child: fake GitHub, then the real installer. Functions win over cmdlets.
    $script:Driver = Join-Path -Path $script:TempRoot -ChildPath 'driver.ps1'
    $driverBody = @'
function Invoke-RestMethod {
    [PSCustomObject]@{
        name = 'v9.9.9'; prerelease = $false; updated_at = '2026-12-01T00:00:00Z'
        assets = @(
            @{ name = 'Bolt-v9.9.9.zip'; browser_download_url = 'https://example.test/Bolt-v9.9.9.zip' },
            @{ name = 'Bolt-v9.9.9.zip.sha256'; browser_download_url = 'https://example.test/Bolt-v9.9.9.zip.sha256' }
        )
    }
}
function Invoke-WebRequest {
    param($Uri, $OutFile)
    if ("$Uri" -like '*.sha256') { Copy-Item -Path $env:BOLT_TEST_SHA -Destination $OutFile } else { Copy-Item -Path $env:BOLT_TEST_ZIP -Destination $OutFile }
}
& $env:BOLT_TEST_INSTALL
'@
    Set-Content -Path $script:Driver -Value $driverBody -Encoding UTF8

    # No -NonInteractive: install.sh runs plain `pwsh -NoProfile`, and -NonInteractive would make
    # Read-Host throw, which hides the bug.
    # Runs the driver in $WorkDir in a child pwsh. With -RedirectStdin the child's stdin is a pipe
    # that is closed straight away (like `curl | sh`, where stdin is not a terminal).
    function Invoke-InstallChild {
        [CmdletBinding()]
        param([string]$WorkDir, [switch]$RedirectStdin)

        $info = [System.Diagnostics.ProcessStartInfo]::new($script:Pwsh)
        foreach ($a in @('-NoProfile', '-File', $script:Driver)) { $info.ArgumentList.Add($a) }
        $info.WorkingDirectory = $WorkDir
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.RedirectStandardInput = [bool]$RedirectStdin
        $info.UseShellExecute = $false
        $info.Environment['BOLT_TEST_ZIP'] = $script:ZipPath
        $info.Environment['BOLT_TEST_SHA'] = $script:ShaPath
        $info.Environment['BOLT_TEST_INSTALL'] = $script:InstallScript

        $process = [System.Diagnostics.Process]::Start($info)
        if ($RedirectStdin) { $process.StandardInput.Close() }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(120000)) { $process.Kill($true); throw 'The installer did not finish in 120 seconds' }
        [PSCustomObject]@{
            ExitCode = $process.ExitCode
            Output   = $stdoutTask.Result + $stderrTask.Result
        }
    }
}

AfterAll {
    # Only this run's own scratch folder, and only if it is directly under the temp directory
    $temp = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
    $root = [System.IO.Path]::GetFullPath($script:TempRoot)
    $parent = [System.IO.Path]::GetFullPath((Split-Path -Path $root -Parent)).TrimEnd('\', '/')
    if ($parent -eq $temp -and (Split-Path -Path $root -Leaf) -like 'BoltInstallStdinTests_*' -and (Test-Path -Path $root)) {
        Remove-Item -Path $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "install.ps1 with redirected standard input (#198)" -Tag "Core", "Installer" {

    BeforeAll {
        $script:WorkDir = Join-Path -Path $script:TempRoot -ChildPath "work_$(Get-Random)"
        New-Item -ItemType Directory -Path $script:WorkDir -Force | Out-Null
        $script:Result = Invoke-InstallChild -WorkDir $script:WorkDir -RedirectStdin
    }

    It "exits 0" {
        $script:Result.ExitCode | Should -Be 0
    }

    It "installs bolt.ps1" {
        Join-Path -Path $script:WorkDir -ChildPath 'bolt.ps1' | Should -Exist
    }

    It "does not print the schema question" {
        $script:Result.Output | Should -Not -Match 'Also save bolt\.settings\.schema\.json here\?'
    }

    It "does not print the sample-task question" {
        $script:Result.Output | Should -Not -Match 'There is no \.build directory here\. Create one'
    }

    It "takes the default for the schema: the schema file is saved" {
        Join-Path -Path $script:WorkDir -ChildPath 'bolt.settings.schema.json' | Should -Exist
    }

    It "takes the default for the sample task: no .build directory is created" {
        Join-Path -Path $script:WorkDir -ChildPath '.build' | Should -Not -Exist
    }

    It "prints the Skipped line and Next steps" {
        $script:Result.Output | Should -Match 'Skipped\. Run'
        $script:Result.Output | Should -Match 'Next steps:'
    }
}
