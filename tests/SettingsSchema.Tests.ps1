#Requires -Version 7.0

# Tests that bolt.settings.json is checked against bolt.settings.schema.json by
# -ValidateTasks, -ListVariables, -AddVariable and -RemoveVariable.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:BoltScriptSource = Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.ps1'
    $script:SchemaSource = Join-Path -Path $script:ProjectRoot -ChildPath 'bolt.settings.schema.json'
    $script:TempTestRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "BoltSchemaTests_$(Get-Random)"

    function Invoke-Bolt {
        param([string[]]$Arguments)

        $stdoutPath = Join-Path -Path $script:TempTestRoot -ChildPath 'stdout.txt'
        $stderrPath = Join-Path -Path $script:TempTestRoot -ChildPath 'stderr.txt'
        $process = Start-Process -FilePath 'pwsh' `
            -ArgumentList (@('-NoProfile', '-File', (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.ps1')) + $Arguments) `
            -WorkingDirectory $script:TempTestRoot -Wait -NoNewWindow -PassThru `
            -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath

        $stdout = Get-Content -Path $stdoutPath -Raw -ErrorAction SilentlyContinue
        $stderr = Get-Content -Path $stderrPath -Raw -ErrorAction SilentlyContinue
        return [PSCustomObject]@{
            ExitCode = $process.ExitCode
            Output   = "$stdout$stderr"
        }
    }

    function Set-Settings {
        param([string]$Json)
        Set-Content -Path (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.settings.json') -Value $Json -Encoding UTF8
    }

    function Get-SettingsText {
        Get-Content -Path (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.settings.json') -Raw
    }

    New-Item -ItemType Directory -Path $script:TempTestRoot -Force | Out-Null
    Copy-Item -Path $script:BoltScriptSource -Destination (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.ps1') -Force
}

AfterAll {
    if (Test-Path -Path $script:TempTestRoot) {
        Remove-Item -Path $script:TempTestRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "Settings schema validation" -Tag "Core", "Schema" {

    BeforeEach {
        # Fresh project: schema next to bolt.ps1, one valid task, no settings file
        Copy-Item -Path $script:SchemaSource -Destination (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.settings.schema.json') -Force
        Remove-Item -Path (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.settings.json') -Force -ErrorAction SilentlyContinue

        $buildPath = Join-Path -Path $script:TempTestRoot -ChildPath '.build'
        Remove-Item -Path $buildPath -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Path $buildPath -Force | Out-Null
        @'
# TASK: ok
# DESCRIPTION: A valid task
# DEPENDS:

Write-Host "ok"
exit 0
'@ | Set-Content -Path (Join-Path -Path $buildPath -ChildPath 'Invoke-Ok.ps1') -Encoding UTF8
    }

    Context "-ValidateTasks" {
        It "passes when there is no settings file" {
            $r = Invoke-Bolt -Arguments @('-ValidateTasks')
            $r.ExitCode | Should -Be 0
        }

        It "passes for valid settings, including keys the schema does not list" {
            Set-Settings '{ "GoPath": "src", "Environment": "prod", "MyCustomKey": { "n": 5 } }'
            $r = Invoke-Bolt -Arguments @('-ValidateTasks')
            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'Settings:\s+bolt\.settings\.json'
        }

        It "fails when a value has the wrong type and names the key" {
            Set-Settings '{ "GoPath": 5 }'
            $r = Invoke-Bolt -Arguments @('-ValidateTasks')
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'GoPath'
        }

        It "fails when a value is outside an allowed set" {
            Set-Settings '{ "Environment": "qa" }'
            $r = Invoke-Bolt -Arguments @('-ValidateTasks')
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'Environment'
        }

        It "fails when a nested value is outside an allowed set" {
            Set-Settings '{ "Colors": { "Header": "Purple" } }'
            $r = Invoke-Bolt -Arguments @('-ValidateTasks')
            $r.ExitCode | Should -Be 1
        }

        It "fails when the settings file is not valid JSON" {
            Set-Settings '{ "GoPath": '
            $r = Invoke-Bolt -Arguments @('-ValidateTasks')
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'Settings:\s+bolt\.settings\.json'
        }

        It "skips the schema check when the schema file is not present" {
            Remove-Item -Path (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.settings.schema.json') -Force
            Set-Settings '{ "GoPath": 5 }'
            $r = Invoke-Bolt -Arguments @('-ValidateTasks')
            $r.ExitCode | Should -Be 0
        }
    }

    Context "-ListVariables" {
        It "warns about invalid settings but still lists variables" {
            Set-Settings '{ "GoPath": 5, "Other": "x" }'
            $r = Invoke-Bolt -Arguments @('-ListVariables')
            $r.ExitCode | Should -Be 0
            $r.Output | Should -Match 'does not match the schema'
            $r.Output | Should -Match 'GoPath'
            $r.Output | Should -Match 'Other'
        }

        It "prints no schema warning for valid settings" {
            Set-Settings '{ "GoPath": "src" }'
            $r = Invoke-Bolt -Arguments @('-ListVariables')
            $r.ExitCode | Should -Be 0
            $r.Output | Should -Not -Match 'does not match the schema'
        }
    }

    Context "-AddVariable" {
        It "adds a value the schema allows" {
            Set-Settings '{ "GoPath": "src" }'
            $r = Invoke-Bolt -Arguments @('-AddVariable', '-Name', 'Environment', '-Value', 'prod')
            $r.ExitCode | Should -Be 0
            Get-SettingsText | Should -Match '"Environment":\s*"prod"'
        }

        It "adds a custom variable the schema does not list" {
            Set-Settings '{ "GoPath": "src" }'
            $r = Invoke-Bolt -Arguments @('-AddVariable', '-Name', 'DatabaseHost', '-Value', 'localhost')
            $r.ExitCode | Should -Be 0
            Get-SettingsText | Should -Match '"DatabaseHost":\s*"localhost"'
        }

        It "refuses a value outside an allowed set and leaves the file unchanged" {
            Set-Settings '{ "GoPath": "src" }'
            $before = Get-SettingsText
            $r = Invoke-Bolt -Arguments @('-AddVariable', '-Name', 'Environment', '-Value', 'qa')
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'Environment'
            Get-SettingsText | Should -Be $before
        }

        It "refuses an invalid nested value and leaves the file unchanged" {
            Set-Settings '{ "GoPath": "src" }'
            $before = Get-SettingsText
            $r = Invoke-Bolt -Arguments @('-AddVariable', '-Name', 'Colors.Header', '-Value', 'Purple')
            $r.ExitCode | Should -Be 1
            Get-SettingsText | Should -Be $before
        }

        It "accepts a valid nested value" {
            Set-Settings '{ "GoPath": "src" }'
            $r = Invoke-Bolt -Arguments @('-AddVariable', '-Name', 'Colors.Header', '-Value', 'Red')
            $r.ExitCode | Should -Be 0
        }

        It "refuses to write while the file already has an invalid value" {
            Set-Settings '{ "GoPath": 5 }'
            $before = Get-SettingsText
            $r = Invoke-Bolt -Arguments @('-AddVariable', '-Name', 'DatabaseHost', '-Value', 'localhost')
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'GoPath'
            Get-SettingsText | Should -Be $before
        }

        It "works when the schema file is not present" {
            Remove-Item -Path (Join-Path -Path $script:TempTestRoot -ChildPath 'bolt.settings.schema.json') -Force
            Set-Settings '{ "GoPath": "src" }'
            $r = Invoke-Bolt -Arguments @('-AddVariable', '-Name', 'Environment', '-Value', 'qa')
            $r.ExitCode | Should -Be 0
        }
    }

    Context "-RemoveVariable" {
        It "removes a variable and keeps valid settings valid" {
            Set-Settings '{ "GoPath": "src", "Other": "x" }'
            $r = Invoke-Bolt -Arguments @('-RemoveVariable', '-VariableName', 'Other')
            $r.ExitCode | Should -Be 0
            Get-SettingsText | Should -Not -Match 'Other'
        }

        It "lets you fix invalid settings by removing the offending key" {
            Set-Settings '{ "GoPath": 5, "Other": "x" }'
            $r = Invoke-Bolt -Arguments @('-RemoveVariable', '-VariableName', 'GoPath')
            $r.ExitCode | Should -Be 0
            Get-SettingsText | Should -Not -Match 'GoPath'
        }

        It "refuses to write a file that is still invalid and leaves it unchanged" {
            Set-Settings '{ "GoPath": 5, "Other": "x" }'
            $before = Get-SettingsText
            $r = Invoke-Bolt -Arguments @('-RemoveVariable', '-VariableName', 'Other')
            $r.ExitCode | Should -Be 1
            $r.Output | Should -Match 'GoPath'
            Get-SettingsText | Should -Be $before
        }
    }
}
