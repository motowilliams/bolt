#Requires -Version 7.0

# Tests for the progress bars install.ps1 can draw (issue #198).
#
# Under `curl ... | sh` on Linux, the raw terminal bytes hold ESC[1;1H cursor moves. They come from
# PowerShell progress bars (Expand-Archive while extracting, Remove-Item in the finally block),
# which draw at row 1 when stdin is not a terminal. That sends the cursor to the top of the screen.
# The installer must not draw progress, so it sets $ProgressPreference to SilentlyContinue while it
# works. `irm ... | iex` runs the script in the caller's own session, so it must also put the
# caller's value back when it ends (see the header of install.ps1).
#
# These tests dot-source install.ps1 inside a script block, which is what iex does: the script
# shares the scope of its caller. GitHub is faked (as in InstallPowerShell.Tests.ps1). The mocks for
# Invoke-WebRequest, Expand-Archive and Remove-Item record $ProgressPreference as it is when they
# are called, then do the real work.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:InstallScript = Join-Path -Path $script:ProjectRoot -ChildPath 'install.ps1'
    $script:TempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "BoltInstallProgressTests_$(Get-Random)"
    New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null

    $stage = Join-Path -Path $script:TempRoot -ChildPath 'stage'
    New-Item -ItemType Directory -Path (Join-Path -Path $stage -ChildPath 'Bolt') -Force | Out-Null
    Copy-Item -Path (Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.ps1') -Destination (Join-Path -Path $stage -ChildPath 'Bolt')
    Copy-Item -Path (Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.settings.schema.json') -Destination (Join-Path -Path $stage -ChildPath 'Bolt')
    $script:ZipPath = Join-Path -Path $script:TempRoot -ChildPath 'Bolt-v9.9.9.zip'
    Compress-Archive -Path (Join-Path -Path $stage -ChildPath 'Bolt') -DestinationPath $script:ZipPath
    $script:ShaPath = Join-Path -Path $script:TempRoot -ChildPath 'good.sha256'
    Set-Content -Path $script:ShaPath -Value "$((Get-FileHash -Path $script:ZipPath -Algorithm SHA256).Hash)  Bolt-v9.9.9.zip"
}

AfterAll {
    Remove-Variable -Name BoltProgressTestState -Scope Global -ErrorAction SilentlyContinue
    # Only this run's own scratch folder, and only if it is directly under the temp directory
    $temp = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
    $root = [System.IO.Path]::GetFullPath($script:TempRoot)
    $parent = [System.IO.Path]::GetFullPath((Split-Path -Path $root -Parent)).TrimEnd('\', '/')
    if ($parent -eq $temp -and (Split-Path -Path $root -Leaf) -like 'BoltInstallProgressTests_*' -and (Test-Path -Path $root)) {
        Remove-Item -Path $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "install.ps1 progress bars (#198)" -Tag "Core", "Installer" {

    BeforeEach {
        $script:WorkDir = Join-Path -Path $script:TempRoot -ChildPath "work_$(Get-Random)"
        New-Item -ItemType Directory -Path $script:WorkDir -Force | Out-Null
        Push-Location -Path $script:WorkDir

        # Mock bodies cannot see $script: variables, so they use this global table (AfterAll removes it)
        $global:BoltProgressTestState = @{
            Zip      = $script:ZipPath
            Sha      = $script:ShaPath
            Recorded = [System.Collections.Generic.List[string]]::new()
            # The real commands, taken before they are mocked. Calling the module-qualified name would
            # reach the mock again and recurse.
            RealExpandArchive = Get-Command -Name Expand-Archive -CommandType Function, Cmdlet | Select-Object -First 1
            RealRemoveItem    = Get-Command -Name Remove-Item -CommandType Cmdlet | Select-Object -First 1
        }

        # Mode picks what the release lookup does: ok, throw, null (no release) or nozip (no zip asset)
        $global:BoltProgressTestState.ReleaseMode = 'ok'
        Mock Invoke-RestMethod {
            $global:BoltProgressTestState.Recorded.Add("Invoke-RestMethod=$ProgressPreference")
            switch ($global:BoltProgressTestState.ReleaseMode) {
                'throw' { throw 'simulated network failure' }
                'null'  { return $null }
                'nozip' {
                    return [PSCustomObject]@{
                        name = 'v9.9.9'; prerelease = $false; updated_at = '2026-12-01T00:00:00Z'
                        assets = @(@{ name = 'Bolt-v9.9.9.zip.sha256'; browser_download_url = 'https://example.test/Bolt-v9.9.9.zip.sha256' })
                    }
                }
                default {
                    return [PSCustomObject]@{
                        name = 'v9.9.9'; prerelease = $false; updated_at = '2026-12-01T00:00:00Z'
                        assets = @(
                            @{ name = 'Bolt-v9.9.9.zip'; browser_download_url = 'https://example.test/Bolt-v9.9.9.zip' },
                            @{ name = 'Bolt-v9.9.9.zip.sha256'; browser_download_url = 'https://example.test/Bolt-v9.9.9.zip.sha256' }
                        )
                    }
                }
            }
        }
        Mock Invoke-WebRequest {
            $global:BoltProgressTestState.Recorded.Add("Invoke-WebRequest=$ProgressPreference")
            if ("$Uri" -like '*.sha256') {
                Copy-Item -Path $global:BoltProgressTestState.Sha -Destination $OutFile
            } else {
                Copy-Item -Path $global:BoltProgressTestState.Zip -Destination $OutFile
            }
        }
        Mock Expand-Archive {
            $global:BoltProgressTestState.Recorded.Add("Expand-Archive=$ProgressPreference")
            & $global:BoltProgressTestState.RealExpandArchive -Path $Path -DestinationPath $DestinationPath -ErrorAction $ErrorActionPreference
        }
        # Only the installer's own temporary folder counts, so other Remove-Item calls are not recorded
        Mock Remove-Item {
            if ("$Path" -like '*bolt-download-*') {
                $global:BoltProgressTestState.Recorded.Add("Remove-Item=$ProgressPreference")
            }
            & $global:BoltProgressTestState.RealRemoveItem -Path $Path -Recurse:$Recurse -Force:$Force -ErrorAction $ErrorActionPreference
        }
        Mock Read-Host { '' }
    }

    AfterEach {
        Pop-Location
    }

    BeforeAll {
        # Runs install.ps1 the way iex does (dot-sourced, so it shares the caller's scope) with the
        # caller's ProgressPreference set to $Caller. Returns that preference as it is afterwards and
        # the message of the error the installer threw, if any.
        function Invoke-InstallerAsCaller {
            [CmdletBinding()]
            param([string]$Caller)

            & {
                $ProgressPreference = $Caller
                $message = $null
                try { . $script:InstallScript *> $null } catch { $message = $_.Exception.Message }
                @{ After = $ProgressPreference; Message = $message }
            }
        }
    }

    It "silences progress while it looks up, downloads, extracts and cleans up" {
        Invoke-InstallerAsCaller -Caller 'Continue' | Out-Null

        $recorded = @($global:BoltProgressTestState.Recorded)
        # Every command that can draw a progress bar must have been called...
        @($recorded | Where-Object { $_ -like 'Invoke-RestMethod=*' }).Count | Should -Be 1
        @($recorded | Where-Object { $_ -like 'Invoke-WebRequest=*' }).Count | Should -BeGreaterThan 0
        @($recorded | Where-Object { $_ -like 'Expand-Archive=*' }).Count | Should -Be 1
        @($recorded | Where-Object { $_ -like 'Remove-Item=*' }).Count | Should -BeGreaterThan 0
        # ...and each saw SilentlyContinue
        @($recorded | Where-Object { $_ -notlike '*=SilentlyContinue' }) | Should -BeNullOrEmpty
    }

    # Stop is a valid caller value: the installer must not let it reach the progress-drawing commands
    It "puts the caller's ProgressPreference <Caller> back when it ends" -ForEach @(
        @{ Caller = 'Continue' }, @{ Caller = 'Stop' }, @{ Caller = 'SilentlyContinue' }
    ) {
        $result = Invoke-InstallerAsCaller -Caller $Caller

        $result.Message | Should -BeNullOrEmpty
        $result.After | Should -Be $Caller
    }

    It "puts the caller's ProgressPreference <Caller> back when the checksum fails, and says so" -ForEach @(
        @{ Caller = 'Continue' }, @{ Caller = 'Stop' }
    ) {
        $global:BoltProgressTestState.Sha = Join-Path -Path $script:TempRoot -ChildPath 'bad.sha256'
        Set-Content -Path $global:BoltProgressTestState.Sha -Value "$('0' * 64)  Bolt-v9.9.9.zip"

        $result = Invoke-InstallerAsCaller -Caller $Caller

        $result.Message | Should -Match 'SHA256 checksum validation failed'
        $result.After | Should -Be $Caller
    }

    # These stop the installer before the download, after the release lookup
    It "puts the caller's ProgressPreference <Caller> back when the release lookup fails (<Mode>)" -ForEach @(
        @{ Mode = 'throw'; Caller = 'Continue'; Expected = 'Failed to fetch the latest release' }
        @{ Mode = 'throw'; Caller = 'Stop'; Expected = 'Failed to fetch the latest release' }
        @{ Mode = 'null'; Caller = 'Stop'; Expected = 'No releases found' }
        @{ Mode = 'nozip'; Caller = 'Stop'; Expected = 'No zip file found' }
    ) {
        $global:BoltProgressTestState.ReleaseMode = $Mode

        $result = Invoke-InstallerAsCaller -Caller $Caller

        $result.Message | Should -Match $Expected
        $result.After | Should -Be $Caller
    }
}
