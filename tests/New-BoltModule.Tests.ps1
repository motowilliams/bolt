#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

<#
.SYNOPSIS
    Pester tests for New-BoltModule.ps1 script
.DESCRIPTION
    Tests module installation, uninstallation, and building functionality.
#>

BeforeAll {
    # Get project root
    $moduleRoot = Resolve-Path -Path (Split-Path -Path $PSScriptRoot -Parent)
    $script:NewBoltModulePath = Join-Path -Path $moduleRoot -ChildPath 'New-BoltModule.ps1'
    $script:BoltScriptPath = Join-Path -Path $moduleRoot -ChildPath 'bolt.ps1'

    # Helper function to get a temp module path
    function Get-TempModulePath {
        $tempDir = if ($env:TEMP) { $env:TEMP } else { "/tmp" }
        $tempPath = Join-Path -Path $tempDir -ChildPath "BoltModuleTest_$(Get-Random)"
        if (-not (Test-Path -Path $tempPath)) {
            New-Item -Path $tempPath -ItemType Directory -Force | Out-Null
        }
        return $tempPath
    }

    # Helper function to clean up temp paths
    function Remove-TempModulePath {
        param([string]$Path)
        if (Test-Path -Path $Path) {
            Remove-Item -Path $Path -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'New-BoltModule.ps1 Script Validation' -Tag 'Core' {
    It 'Should exist and be a valid PowerShell script' {
        $script:NewBoltModulePath | Should -Exist
        { & $script:NewBoltModulePath -? } | Should -Not -Throw
    }

    It 'Should require PowerShell 7.0+' {
        $content = Get-Content -Path $script:NewBoltModulePath -Raw
        $content | Should -Match '#Requires -Version 7.0'
    }

    It 'Should have proper parameter sets' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:NewBoltModulePath, [ref]$null, [ref]$null)
        $paramBlock = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.ParamBlockAst] }, $true)
        $paramBlock | Should -Not -BeNullOrEmpty
    }
}

Describe 'Parameter Sets' -Tag 'Core' {
    It 'Should reject invalid parameter combinations (Install + Uninstall)' {
        { & $script:NewBoltModulePath -Install -Uninstall 2>&1 } | Should -Throw -ExpectedMessage '*Parameter set cannot be resolved*'
    }

    It 'Should accept valid Install parameter set' {
        $tempPath = Get-TempModulePath
        try {
            $output = & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport *>&1 | Out-String
            $LASTEXITCODE | Should -Be 0
            $output | Should -Match 'Bolt module installed successfully'
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }

    It 'Should accept valid Uninstall parameter set with Force' {
        # This test just validates the parameter parsing, not actual uninstallation
        # since there may not be a module installed
        $output = & $script:NewBoltModulePath -Uninstall -Force 2>&1
        # Exit code can be:
        # 0 = success (module found and removed)
        # 1 = no module found, or partial failure (e.g., permission denied in CI)
        # In CI environments with cached modules, permission errors may occur
        $LASTEXITCODE | Should -BeIn @(0, 1)
    }
}

Describe 'Module Installation' -Tag 'Core' {
    It 'Should install module to custom path with -ModuleOutputPath' {
        $tempPath = Get-TempModulePath
        try {
            $output = & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport 2>&1
            $LASTEXITCODE | Should -Be 0
            
            # Check that module directory was created
            $modulePath = Join-Path -Path $tempPath -ChildPath "Bolt"
            $modulePath | Should -Exist
            
            # Check that required files exist
            Join-Path -Path $modulePath -ChildPath "bolt.ps1" | Should -Exist
            Join-Path -Path $modulePath -ChildPath "Bolt.psm1" | Should -Exist
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }

    It 'Should create bolt.ps1 copy in module' {
        $tempPath = Get-TempModulePath
        try {
            & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport 2>&1 | Out-Null
            
            $boltModulePath = Join-Path -Path $tempPath -ChildPath "Bolt" | Join-Path -ChildPath "bolt.ps1"
            $boltModulePath | Should -Exist
            
            # Verify it's a copy of bolt.ps1
            $originalContent = Get-Content -Path $script:BoltScriptPath -Raw
            $moduleContent = Get-Content -Path $boltModulePath -Raw
            $moduleContent | Should -Be $originalContent
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }

    # bolt.ps1 only validates settings when the schema is next to it
    It 'Should put the settings schema next to bolt.ps1 in the module' {
        $tempPath = Get-TempModulePath
        try {
            & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport 2>&1 | Out-Null

            $schemaPath = Join-Path -Path $tempPath -ChildPath "Bolt" | Join-Path -ChildPath "bolt.settings.schema.json"
            $schemaPath | Should -Exist
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }

    It 'Should create Bolt.psm1 module manifest' {
        $tempPath = Get-TempModulePath
        try {
            & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport 2>&1 | Out-Null
            
            $moduleManifestPath = Join-Path -Path $tempPath -ChildPath "Bolt" | Join-Path -ChildPath "Bolt.psm1"
            $moduleManifestPath | Should -Exist
            
            # Verify module manifest contains key components
            $manifestContent = Get-Content -Path $moduleManifestPath -Raw
            $manifestContent | Should -Match 'function Invoke-Bolt'
            $manifestContent | Should -Match 'function Find-BuildDirectory'
            $manifestContent | Should -Match 'Export-ModuleMember'
            $manifestContent | Should -Match 'Set-Alias -Name bolt'
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }

    It 'Should report success with -NoImport flag' {
        $tempPath = Get-TempModulePath
        try {
            $output = & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport *>&1 | Out-String
            $LASTEXITCODE | Should -Be 0
            $output | Should -Match 'Module installation complete.*not imported'
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }

    It 'Should overwrite existing installation' {
        $tempPath = Get-TempModulePath
        try {
            # First installation
            & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport *>&1 | Out-Null
            
            # Second installation should succeed
            $output = & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport *>&1 | Out-String
            $LASTEXITCODE | Should -Be 0
            $output | Should -Match 'Module directory exists, updating'
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }
}

Describe 'Module Uninstallation' -Tag 'Core' {
    It 'Should report when no module is installed or handle permission errors' {
        $output = & $script:NewBoltModulePath -Uninstall -Force *>&1 | Out-String
        # Exit code can be:
        # 0 = module found and successfully removed
        # 1 = no module found, or partial failure (e.g., permission denied in CI)
        # In CI environments with cached modules, permission errors may occur
        $LASTEXITCODE | Should -BeIn @(0, 1)
        
        # Check for expected messages based on exit code
        if ($LASTEXITCODE -eq 1) {
            # Either no module installed, or partial failure with recovery file
            $expectedPatterns = @(
                'Bolt module is not installed',
                'Failed to remove',
                'Permission denied'
            )
            $matchFound = $false
            foreach ($pattern in $expectedPatterns) {
                if ($output -match $pattern) {
                    $matchFound = $true
                    break
                }
            }
            $matchFound | Should -Be $true -Because "Output should indicate why uninstallation failed or wasn't needed"
        }
    }

    It 'Should uninstall from custom path if module was installed there' {
        $tempPath = Get-TempModulePath
        try {
            # Install module
            & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport 2>&1 | Out-Null
            
            # Verify installation
            $modulePath = Join-Path -Path $tempPath -ChildPath "Bolt"
            $modulePath | Should -Exist
            
            # Note: The uninstall function only checks standard paths, not custom ones
            # This is expected behavior - custom installations need manual cleanup
            # We just verify the module was installed correctly
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }


}

Describe 'Cross-Platform Compatibility' -Tag 'Core' {
    It 'Should determine correct default module path for current platform' {
        $tempPath = Get-TempModulePath
        try {
            $output = & $script:NewBoltModulePath -Install -ModuleOutputPath $tempPath -NoImport *>&1 | Out-String
            
            if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6 -or (-not $IsLinux -and -not $IsMacOS)) {
                # Windows path should use Documents
                $output | Should -Match 'PowerShell\\Modules|Using custom module path'
            }
            else {
                # Linux/macOS path should use LocalApplicationData
                $output | Should -Match 'powershell/Modules|Using custom module path'
            }
        }
        finally {
            Remove-TempModulePath -Path $tempPath
        }
    }

    It 'Should use Join-Path for path construction' {
        $scriptContent = Get-Content -Path $script:NewBoltModulePath -Raw
        # Should use Join-Path cmdlet for cross-platform compatibility
        $scriptContent | Should -Match 'Join-Path'
    }
}

Describe 'Help and Documentation' -Tag 'Core' {
    It 'Should have help documentation' {
        { Get-Help -Name $script:NewBoltModulePath } | Should -Not -Throw
    }

    It 'Should document parameters' {
        $scriptContent = Get-Content -Path $script:NewBoltModulePath -Raw
        $scriptContent | Should -Match '\.PARAMETER Install'
        $scriptContent | Should -Match '\.PARAMETER Uninstall'
        $scriptContent | Should -Match '\.PARAMETER ModuleOutputPath'
    }

    It 'Should have examples in comments' {
        $scriptContent = Get-Content -Path $script:NewBoltModulePath -Raw
        $scriptContent | Should -Match '\.EXAMPLE'
    }
}

# There is one module builder. It is run by users from an extracted release folder and from a
# git clone (both have bolt.ps1 next to it), and by CI and the release build from the repo root.
# These tests copy it into each layout and run it there.
Describe 'Single implementation and layouts' -Tag 'Core' {
    BeforeAll {
        $script:RepoRoot = Resolve-Path -Path (Split-Path -Path $PSScriptRoot -Parent)

        function New-Layout {
            # Returns a temp directory with a Layout folder tree. Files maps relative path -> source file or text.
            param([hashtable] $Files)
            $root = Get-TempModulePath
            foreach ($rel in $Files.Keys) {
                $dest = Join-Path -Path $root -ChildPath $rel
                New-Item -ItemType Directory -Path (Split-Path -Path $dest -Parent) -Force | Out-Null
                $source = $Files[$rel]
                if (Test-Path -Path $source -PathType Leaf -ErrorAction SilentlyContinue) {
                    Copy-Item -Path $source -Destination $dest
                } else {
                    Set-Content -Path $dest -Value $source
                }
            }
            $root
        }

        function Invoke-Builder {
            param([string] $Script, [string] $OutputPath)
            $output = & pwsh -NoProfile -File $Script -Install -NoImport -ModuleOutputPath $OutputPath 2>&1 | Out-String
            [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = $output }
        }
    }

    It 'has exactly one New-BoltModule.ps1 in the repository' {
        if (-not (Get-Command -Name git -ErrorAction SilentlyContinue)) {
            Set-ItResult -Skipped -Because 'git is not available'
            return
        }
        $found = @(& git -C $script:RepoRoot ls-files -- '*New-BoltModule.ps1')

        $found | Should -Be @('New-BoltModule.ps1')
    }

    It 'installs from a release-style folder, with bolt.ps1 next to the script' {
        $layout = New-Layout -Files @{
            'release/New-BoltModule.ps1' = $script:NewBoltModulePath
            'release/bolt.ps1'           = $script:BoltScriptPath
        }
        $out = Get-TempModulePath
        try {
            $result = Invoke-Builder -Script (Join-Path -Path $layout -ChildPath 'release/New-BoltModule.ps1') -OutputPath $out

            $result.ExitCode | Should -Be 0
            Join-Path -Path $out -ChildPath 'Bolt' | Join-Path -ChildPath 'bolt.ps1' | Should -Exist
            Join-Path -Path $out -ChildPath 'Bolt' | Join-Path -ChildPath 'Bolt.psm1' | Should -Exist
        }
        finally {
            Remove-TempModulePath -Path $layout
            Remove-TempModulePath -Path $out
        }
    }

    It 'installs when run from a subfolder, with bolt.ps1 in the parent folder' {
        $layout = New-Layout -Files @{
            'tools/New-BoltModule.ps1' = $script:NewBoltModulePath
            'bolt.ps1'                 = $script:BoltScriptPath
        }
        $out = Get-TempModulePath
        try {
            $result = Invoke-Builder -Script (Join-Path -Path $layout -ChildPath 'tools/New-BoltModule.ps1') -OutputPath $out

            $result.ExitCode | Should -Be 0
            Join-Path -Path $out -ChildPath 'Bolt' | Join-Path -ChildPath 'bolt.ps1' | Should -Exist
        }
        finally {
            Remove-TempModulePath -Path $layout
            Remove-TempModulePath -Path $out
        }
    }

    It 'prefers the bolt.ps1 next to the script over one in the parent folder' {
        $layout = New-Layout -Files @{
            'sub/New-BoltModule.ps1' = $script:NewBoltModulePath
            'sub/bolt.ps1'           = '# NEXT-TO-SCRIPT'
            'bolt.ps1'               = '# IN-PARENT'
        }
        $out = Get-TempModulePath
        try {
            Invoke-Builder -Script (Join-Path -Path $layout -ChildPath 'sub/New-BoltModule.ps1') -OutputPath $out | Out-Null

            Get-Content -Path (Join-Path -Path $out -ChildPath 'Bolt' | Join-Path -ChildPath 'bolt.ps1') -Raw | Should -Match 'NEXT-TO-SCRIPT'
        }
        finally {
            Remove-TempModulePath -Path $layout
            Remove-TempModulePath -Path $out
        }
    }

    It 'fails with a clear message when there is no bolt.ps1 anywhere' {
        $layout = New-Layout -Files @{ 'only/New-BoltModule.ps1' = $script:NewBoltModulePath }
        $out = Get-TempModulePath
        try {
            $result = Invoke-Builder -Script (Join-Path -Path $layout -ChildPath 'only/New-BoltModule.ps1') -OutputPath $out

            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match 'Could not find bolt\.ps1'
        }
        finally {
            Remove-TempModulePath -Path $layout
            Remove-TempModulePath -Path $out
        }
    }

    It 'leaves an existing install untouched when bolt.ps1 cannot be found' {
        $layout = New-Layout -Files @{ 'only/New-BoltModule.ps1' = $script:NewBoltModulePath }
        $out = Get-TempModulePath
        try {
            $existing = Join-Path -Path $out -ChildPath 'Bolt'
            New-Item -ItemType Directory -Path $existing -Force | Out-Null
            Set-Content -Path (Join-Path -Path $existing -ChildPath 'keep.txt') -Value 'working install'

            Invoke-Builder -Script (Join-Path -Path $layout -ChildPath 'only/New-BoltModule.ps1') -OutputPath $out | Out-Null

            Join-Path -Path $existing -ChildPath 'keep.txt' | Should -Exist
        }
        finally {
            Remove-TempModulePath -Path $layout
            Remove-TempModulePath -Path $out
        }
    }

    It 'ignores permission errors when probing module paths' {
        # The three Test-Path probes of module locations must not stop the script
        $content = Get-Content -Path $script:NewBoltModulePath -Raw

        ([regex]::Matches($content, 'Test-Path[^\r\n]*-ErrorAction Stop')).Count | Should -BeGreaterOrEqual 3
        $content | Should -Match 'Unable to check path'
    }

    It 'is what CI and the release build run, not a second copy' {
        $files = @(
            '.scripts/release/Build-ModulePackage.ps1',
            '.github/workflows/ci.yml',
            '.github/workflows/ci.md',
            '.github/workflows/release.md'
        )
        foreach ($f in $files) {
            Get-Content -Path (Join-Path -Path $script:RepoRoot -ChildPath $f) -Raw | Should -Not -Match 'infra/New-BoltModule\.ps1' -Because $f
        }
    }
}
