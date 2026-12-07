#Requires -Version 7.0

# Tests for install.ps1, the PowerShell installer served at bolt.motowilliams.com.
# It installs the latest stable release without asking anything, so it works under
# `irm ... | iex` and `curl ... | sh` with no terminal. GitHub is faked: the release
# lookup and the downloads are mocked, and a real zip with a real checksum is built.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:InstallScript = Join-Path -Path $script:ProjectRoot -ChildPath 'install.ps1'
    $script:TempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "BoltInstallPsTests_$(Get-Random)"
    New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null

    # A release archive: Bolt/bolt.ps1, plus its .sha256 file
    $stage = Join-Path -Path $script:TempRoot -ChildPath 'stage'
    New-Item -ItemType Directory -Path (Join-Path -Path $stage -ChildPath 'Bolt') -Force | Out-Null
    Set-Content -Path (Join-Path -Path $stage -ChildPath 'Bolt' | Join-Path -ChildPath 'bolt.ps1') -Value '# fake bolt'
    $script:ZipPath = Join-Path -Path $script:TempRoot -ChildPath 'Bolt-v9.9.9.zip'
    Compress-Archive -Path (Join-Path -Path $stage -ChildPath 'Bolt') -DestinationPath $script:ZipPath
    $hash = (Get-FileHash -Path $script:ZipPath -Algorithm SHA256).Hash
    $script:ShaGood = Join-Path -Path $script:TempRoot -ChildPath 'good.sha256'
    $script:ShaBad = Join-Path -Path $script:TempRoot -ChildPath 'bad.sha256'
    Set-Content -Path $script:ShaGood -Value "$hash  Bolt-v9.9.9.zip"
    Set-Content -Path $script:ShaBad -Value "$('0' * 64)  Bolt-v9.9.9.zip"

    function New-FakeRelease {
        param([switch]$NoZip, [switch]$NoSha)
        $assets = @()
        if (-not $NoZip) { $assets += @{ name = 'Bolt-v9.9.9.zip'; browser_download_url = 'https://example.test/Bolt-v9.9.9.zip' } }
        if (-not $NoSha) { $assets += @{ name = 'Bolt-v9.9.9.zip.sha256'; browser_download_url = 'https://example.test/Bolt-v9.9.9.zip.sha256' } }
        [PSCustomObject]@{
            name       = 'v9.9.9'
            prerelease = $false
            updated_at = '2026-12-01T00:00:00Z'
            assets     = $assets
        }
    }
}

AfterAll {
    Remove-Variable -Name BoltInstallTestState -Scope Global -ErrorAction SilentlyContinue
    if (Test-Path -Path $script:TempRoot) {
        Remove-Item -Path $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "install.ps1" -Tag "Core", "Installer" {

    BeforeEach {
        # Each test runs in its own empty working directory, because the installer extracts into it
        $script:WorkDir = Join-Path -Path $script:TempRoot -ChildPath "work_$(Get-Random)"
        New-Item -ItemType Directory -Path $script:WorkDir -Force | Out-Null
        Push-Location -Path $script:WorkDir

        # Mock bodies cannot see $script: variables, so the fakes read this global table,
        # which tests change. AfterAll removes it.
        $global:BoltInstallTestState = @{
            Release = New-FakeRelease
            Sha     = $script:ShaGood
            Zip     = $script:ZipPath
        }

        Mock Invoke-RestMethod { $global:BoltInstallTestState.Release }
        Mock Invoke-WebRequest {
            if ("$Uri" -like '*.sha256') {
                Copy-Item -Path $global:BoltInstallTestState.Sha -Destination $OutFile
            } else {
                Copy-Item -Path $global:BoltInstallTestState.Zip -Destination $OutFile
            }
        }
        Mock Read-Host { throw 'install.ps1 must not prompt' }
    }

    AfterEach {
        Pop-Location
    }

    Context "Installing the latest release" {
        It "asks GitHub for the latest release and never prompts" {
            & $script:InstallScript *> $null

            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Uri -like '*/releases/latest' }
            Should -Invoke Read-Host -Times 0 -Exactly
        }

        It "extracts the release into a Bolt directory" {
            & $script:InstallScript *> $null

            Join-Path -Path $script:WorkDir -ChildPath 'Bolt' | Join-Path -ChildPath 'bolt.ps1' | Should -Exist
        }

        It "removes its temporary files" {
            $pattern = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'bolt-download-*'
            $before = @(Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue).Count

            & $script:InstallScript *> $null

            @(Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue).Count | Should -Be $before
        }
    }

    Context "Refusing to install" {
        It "fails and extracts nothing when the checksum does not match" {
            $global:BoltInstallTestState.Sha = $script:ShaBad

            { & $script:InstallScript *> $null } | Should -Throw '*checksum*'

            Join-Path -Path $script:WorkDir -ChildPath 'Bolt' | Should -Not -Exist
        }

        It "fails before downloading when a Bolt directory already exists" {
            New-Item -ItemType Directory -Path (Join-Path -Path $script:WorkDir -ChildPath 'Bolt') | Out-Null

            { & $script:InstallScript *> $null } | Should -Throw '*already exists*'

            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
        }

        It "fails when the release has no checksum file" {
            $global:BoltInstallTestState.Release = New-FakeRelease -NoSha

            { & $script:InstallScript *> $null } | Should -Throw '*checksum*'

            Join-Path -Path $script:WorkDir -ChildPath 'Bolt' | Should -Not -Exist
        }

        It "fails when the release has no zip file" {
            $global:BoltInstallTestState.Release = New-FakeRelease -NoZip

            { & $script:InstallScript *> $null } | Should -Throw '*zip*'
        }

        It "fails with a clear message when GitHub cannot be reached" {
            Mock Invoke-RestMethod { throw 'network down' }

            { & $script:InstallScript *> $null } | Should -Throw '*releases*'
        }
    }

    Context "Remote execution" {
        # `irm ... | iex` runs the text in the caller's session, so the script must not
        # call `exit` (it would close the user's terminal) or declare parameters.
        It "contains no exit statement and no param block" {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:InstallScript, [ref]$tokens, [ref]$errors)

            $errors | Should -BeNullOrEmpty
            $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ExitStatementAst] }, $true) | Should -BeNullOrEmpty
            $ast.ParamBlock | Should -BeNullOrEmpty
        }
    }
}
