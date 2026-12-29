#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

<#
.SYNOPSIS
    Tests that Download-Starter.ps1 keeps target extraction paths inside the current directory (issue #225)
.DESCRIPTION
    Download-Starter.ps1 prompts for a target directory and resolves it relative to $PWD. A sibling
    folder whose name shares the current folder name as a prefix (such as "work-x" or "work2" next
    to "work", or "work" plus a zero-width character) is outside the current folder and must be
    rejected without extracting any files there.
#>

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:DownloadStarterScript = Join-Path -Path $script:ProjectRoot -ChildPath 'Download-Starter.ps1'
    $script:TempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-dlcontain-$(Get-Random)"
    New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null

    $stage = Join-Path -Path $script:TempRoot -ChildPath 'stage'
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    Set-Content -Path (Join-Path -Path $stage -ChildPath 'Invoke-Build.ps1') -Value "# TASK: build`n# DESCRIPTION: sample`nexit 0"

    $script:StarterZipName = 'bolt-starter-demo-1.0.0.zip'
    $script:ZipPath = Join-Path -Path $script:TempRoot -ChildPath $script:StarterZipName
    Compress-Archive -Path (Join-Path -Path $stage -ChildPath 'Invoke-Build.ps1') -DestinationPath $script:ZipPath
    $hash = (Get-FileHash -Path $script:ZipPath -Algorithm SHA256).Hash
    $script:ShaPath = Join-Path -Path $script:TempRoot -ChildPath "$($script:StarterZipName).sha256"
    Set-Content -Path $script:ShaPath -Value "$hash  $($script:StarterZipName)"

    $script:FakeReleases = @(
        [PSCustomObject]@{
            name       = 'v0.9.0'
            prerelease = $false
            updated_at = '2026-12-01T00:00:00Z'
            assets     = @()
        }
        [PSCustomObject]@{
            name       = 'v1.0.0'
            prerelease = $false
            updated_at = '2026-12-15T00:00:00Z'
            assets     = @(
                [PSCustomObject]@{
                    name                 = $script:StarterZipName
                    size                 = (Get-Item -Path $script:ZipPath).Length
                    browser_download_url = "https://example.test/$($script:StarterZipName)"
                }
                [PSCustomObject]@{
                    name                 = "$($script:StarterZipName).sha256"
                    size                 = (Get-Item -Path $script:ShaPath).Length
                    browser_download_url = "https://example.test/$($script:StarterZipName).sha256"
                }
                [PSCustomObject]@{
                    name                 = 'bolt-starter-other-1.0.0.zip'
                    size                 = (Get-Item -Path $script:ZipPath).Length
                    browser_download_url = 'https://example.test/bolt-starter-other-1.0.0.zip'
                }
                [PSCustomObject]@{
                    name                 = 'bolt-starter-other-1.0.0.zip.sha256'
                    size                 = (Get-Item -Path $script:ShaPath).Length
                    browser_download_url = 'https://example.test/bolt-starter-other-1.0.0.zip.sha256'
                }
            )
        }
    )
}

AfterAll {
    Remove-Variable -Name BoltDownloadStarterTestState -Scope Global -ErrorAction SilentlyContinue
    $tempBase = [System.IO.Path]::GetTempPath()
    if ($script:TempRoot -and $script:TempRoot.StartsWith($tempBase) -and (Split-Path -Path $script:TempRoot -Leaf) -like 'bolt-dlcontain-*') {
        Remove-Item -Path $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "Download-Starter.ps1 target directory containment" -Tag "Core" {

    BeforeEach {
        $script:CaseBase = Join-Path -Path $script:TempRoot -ChildPath "case_$(Get-Random)"
        $script:WorkDir = Join-Path -Path $script:CaseBase -ChildPath 'work'
        $script:SiblingDash = Join-Path -Path $script:CaseBase -ChildPath 'work-x'
        $script:SiblingDigit = Join-Path -Path $script:CaseBase -ChildPath 'work2'
        $script:SiblingZwj = Join-Path -Path $script:CaseBase -ChildPath ('work' + [char]0x200D)

        New-Item -ItemType Directory -Path $script:WorkDir -Force | Out-Null
        Push-Location -Path $script:WorkDir

        $global:BoltDownloadStarterTestState = @{
            Releases      = $script:FakeReleases
            Zip           = $script:ZipPath
            Sha           = $script:ShaPath
            TargetAnswers = @('.build')
            TargetIndex   = 0
        }

        Mock Invoke-RestMethod { $global:BoltDownloadStarterTestState.Releases }
        Mock Invoke-WebRequest {
            if ("$Uri" -like '*.sha256') {
                Copy-Item -Path $global:BoltDownloadStarterTestState.Sha -Destination $OutFile
            } else {
                Copy-Item -Path $global:BoltDownloadStarterTestState.Zip -Destination $OutFile
            }
        }
        Mock Read-Host {
            if ("$Prompt" -like '*release to download*') {
                return '1'
            }
            if ("$Prompt" -like '*starter package to download*') {
                return '1'
            }
            if ("$Prompt" -like '*Target directory*') {
                $answers = $global:BoltDownloadStarterTestState.TargetAnswers
                $idx = $global:BoltDownloadStarterTestState.TargetIndex
                $global:BoltDownloadStarterTestState.TargetIndex = $idx + 1
                if ($idx -lt $answers.Count) {
                    return $answers[$idx]
                }
                return $answers[-1]
            }
            return '1'
        }
    }

    AfterEach {
        Pop-Location
    }

    Context "sibling folders that share the current folder prefix" {

        It "rejects <Label> and extracts nothing outside work" -ForEach @(
            @{ Label = 'relative sibling ..\work-x'; InputPath = (Join-Path -Path '..' -ChildPath 'work-x') }
            @{ Label = 'relative sibling ..\work2'; InputPath = (Join-Path -Path '..' -ChildPath 'work2') }
            @{ Label = 'forward-slash sibling ../work-x'; InputPath = '../work-x' }
            @{ Label = 'nested subfolder inside sibling ..\work-x\tasks'; InputPath = '../work-x/tasks' }
            @{ Label = 'sibling with trailing separator ../work-x/'; InputPath = '../work-x/' }
            @{ Label = 'parent folder ..'; InputPath = '..' }
            @{ Label = 'sibling named work plus U+200D'; InputPath = ('../work' + [char]0x200D) }
        ) {
            $global:BoltDownloadStarterTestState.TargetAnswers = @($InputPath, $InputPath)
            $errors = @()

            & $script:DownloadStarterScript 2>&1 6>$null | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) {
                    $errors += $_.Exception.Message
                }
            }

            ($errors -join "`n") | Should -Match 'Target directory must be within the current directory'
            Test-Path -Path $script:SiblingDash | Should -BeFalse
            Test-Path -Path $script:SiblingDigit | Should -BeFalse
            Test-Path -Path $script:SiblingZwj | Should -BeFalse
            @(Get-ChildItem -Path $script:WorkDir -Force) | Should -BeNullOrEmpty
        }

        It "recovers when the first answer is a sibling prefix and the second answer is inside work" {
            $global:BoltDownloadStarterTestState.TargetAnswers = @('../work-x', '.build/demo')

            & $script:DownloadStarterScript *> $null

            Test-Path -Path $script:SiblingDash | Should -BeFalse
            Join-Path -Path $script:WorkDir -ChildPath '.build' |
                Join-Path -ChildPath 'demo' |
                Join-Path -ChildPath 'Invoke-Build.ps1' |
                Should -Exist
        }

        It "rejects an upper-case sibling ../WORK on Linux" -Skip:(-not $IsLinux) {
            $upperSibling = Join-Path -Path $script:CaseBase -ChildPath 'WORK'
            $global:BoltDownloadStarterTestState.TargetAnswers = @('../WORK', '../WORK')
            $errors = @()

            & $script:DownloadStarterScript 2>&1 6>$null | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) {
                    $errors += $_.Exception.Message
                }
            }

            ($errors -join "`n") | Should -Match 'Target directory must be within the current directory'
            Test-Path -Path $upperSibling | Should -BeFalse
        }
    }

    Context "valid target directories inside the current folder" {

        It "accepts <Label>" -ForEach @(
            @{ Label = 'default .build'; InputPath = '.build'; ExpectedChild = '.build' }
            @{ Label = 'nested .build/demo'; InputPath = '.build/demo'; ExpectedChild = (Join-Path -Path '.build' -ChildPath 'demo') }
            @{ Label = 'subfolder named work-x inside work'; InputPath = 'work-x'; ExpectedChild = 'work-x' }
            @{ Label = 'current directory .'; InputPath = '.'; ExpectedChild = '.' }
        ) {
            $global:BoltDownloadStarterTestState.TargetAnswers = @($InputPath)

            & $script:DownloadStarterScript *> $null

            $expectedFile = if ($ExpectedChild -eq '.') {
                Join-Path -Path $script:WorkDir -ChildPath 'Invoke-Build.ps1'
            } else {
                Join-Path -Path $script:WorkDir -ChildPath $ExpectedChild | Join-Path -ChildPath 'Invoke-Build.ps1'
            }
            $expectedFile | Should -Exist
        }
    }
}
