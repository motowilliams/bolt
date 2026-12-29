#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

<#
.SYNOPSIS
    Tests that tab completion does not read task files from a -TaskDirectory outside the project (issue #226)
.DESCRIPTION
    Tab completion runs before PowerShell validates script parameters. When -TaskDirectory is typed
    on the command line, the completer must apply the same path validation and project-root
    containment check before reading any Invoke-*.ps1 headers, and return no completions when it
    fails.
#>

BeforeAll {
    $script:SourceBolt = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'bolt.ps1'
    $script:TempBase = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-tabcontain-$(Get-Random)"
    $script:ProjRoot = Join-Path -Path $script:TempBase -ChildPath 'proj'
    $script:OutsideSibling = Join-Path -Path $script:TempBase -ChildPath 'proj-x'
    $script:OutsidePlain = Join-Path -Path $script:TempBase -ChildPath 'outside'

    function New-CompletionTask {
        param([string]$Folder, [string]$TaskName)
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        Set-Content -Path (Join-Path -Path $Folder -ChildPath "Invoke-$TaskName.ps1") -Value @"
# TASK: $TaskName
# DESCRIPTION: completion test task
exit 0
"@
    }

    New-Item -ItemType Directory -Path $script:ProjRoot -Force | Out-Null
    Copy-Item -Path $script:SourceBolt -Destination (Join-Path -Path $script:ProjRoot -ChildPath 'bolt.ps1')
    New-CompletionTask -Folder (Join-Path -Path $script:ProjRoot -ChildPath '.build') -TaskName 'default-task'
    New-CompletionTask -Folder (Join-Path -Path $script:ProjRoot -ChildPath 'custom') -TaskName 'custom-task'
    New-CompletionTask -Folder (Join-Path -Path $script:ProjRoot -ChildPath 'proj-x') -TaskName 'inside-sibling-named'
    New-CompletionTask -Folder $script:OutsideSibling -TaskName 'leaked-sibling-task'
    New-CompletionTask -Folder $script:OutsidePlain -TaskName 'leaked-outside-task'

    $script:TempBolt = Join-Path -Path $script:ProjRoot -ChildPath 'bolt.ps1'
    . $script:TempBolt

    $boltContent = Get-Content -Path $script:TempBolt -Raw
    if ($boltContent -match '\$taskCompleter\s*=\s*\{([\s\S]+?)\r?\n\}\s*\r?\n\s*Register-ArgumentCompleter') {
        $script:CompleterBlock = [ScriptBlock]::Create("using namespace System.Management.Automation`n" + $Matches[1])
    } else {
        throw "Could not extract taskCompleter script block from bolt.ps1"
    }

    function Invoke-DirectCompleter {
        param([hashtable]$FakeBoundParameters = @{})
        Push-Location -Path $script:ProjRoot
        try {
            $ast = [System.Management.Automation.Language.Parser]::ParseInput(
                '.\bolt.ps1 ',
                [ref]$null,
                [ref]$null
            )
            $cmdAst = $ast.EndBlock.Statements[0].PipelineElements[0]
            $results = & $script:CompleterBlock 'bolt.ps1' 'Task' '' $cmdAst $FakeBoundParameters
            return @($results | ForEach-Object { $_.CompletionText })
        } finally {
            Pop-Location
        }
    }

    function Get-TaskCompletionsInProj {
        param([string]$CommandLine)
        Push-Location -Path $script:ProjRoot
        try {
            $result = [System.Management.Automation.CommandCompletion]::CompleteInput(
                $CommandLine,
                $CommandLine.Length,
                $null
            )
            return @(
                $result.CompletionMatches |
                    Where-Object -FilterScript {
                        $_.ResultType -eq [System.Management.Automation.CompletionResultType]::ParameterValue
                    } |
                    Select-Object -ExpandProperty CompletionText
            )
        } finally {
            Pop-Location
        }
    }
}

AfterAll {
    $tempRoot = [System.IO.Path]::GetTempPath()
    if ($script:TempBase -and $script:TempBase.StartsWith($tempRoot) -and (Split-Path -Path $script:TempBase -Leaf) -like 'bolt-tabcontain-*') {
        Remove-Item -Path $script:TempBase -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "Tab completion -TaskDirectory containment" -Tag "Core" {

    Context "outside or invalid -TaskDirectory values" {

        It "returns no completions for <Label>" -ForEach @(
            @{ Label = 'parent traversal ..\outside'; Arg = '..\outside' }
            @{ Label = 'forward-slash traversal ../outside'; Arg = '../outside' }
            @{ Label = 'sibling sharing project prefix ..\proj-x'; Arg = '..\proj-x' }
            @{ Label = 'forward-slash sibling ../proj-x'; Arg = '../proj-x' }
            @{ Label = 'nested traversal custom\..\..\proj-x'; Arg = 'custom\..\..\proj-x' }
            @{ Label = 'absolute path to outside folder'; Arg = '__ABS_OUTSIDE__' }
            @{ Label = 'absolute path to sibling prefix folder'; Arg = '__ABS_SIBLING__' }
        ) {
            $dirArg = switch ($Arg) {
                '__ABS_OUTSIDE__' { $script:OutsidePlain }
                '__ABS_SIBLING__' { $script:OutsideSibling }
                default { $Arg }
            }
            $completions = Get-TaskCompletionsInProj -CommandLine ".\bolt.ps1 -TaskDirectory '$dirArg' "
            $completions | Should -BeNullOrEmpty
        }
    }

    Context "valid -TaskDirectory values inside the project" {

        It "completes tasks from the default .build folder" {
            $completions = Get-TaskCompletionsInProj -CommandLine ".\bolt.ps1 "
            $completions | Should -Contain 'default-task'
            $completions | Should -Contain 'check'
        }

        It "completes tasks from a custom subfolder inside the project" {
            $completions = Get-TaskCompletionsInProj -CommandLine ".\bolt.ps1 -TaskDirectory custom "
            $completions | Should -Contain 'custom-task'
            $completions | Should -Not -Contain 'leaked-outside-task'
        }

        It "completes tasks from an in-project folder named like a sibling (proj-x)" {
            $completions = Get-TaskCompletionsInProj -CommandLine ".\bolt.ps1 -TaskDirectory proj-x "
            $completions | Should -Contain 'inside-sibling-named'
            $completions | Should -Not -Contain 'leaked-sibling-task'
        }
    }

    Context "direct completer script block with varied fakeBoundParameters" {

        It "returns empty when TaskDirectory in fakeBoundParameters is <Kind>" -ForEach @(
            @{ Kind = 'empty string'; Value = '' }
            @{ Kind = 'whitespace'; Value = '   ' }
            @{ Kind = 'array of values'; Value = @('custom', '.build') }
            @{ Kind = 'sibling with invisible U+200D suffix'; Value = ('../proj' + [char]0x200D) }
        ) {
            $direct = Invoke-DirectCompleter -FakeBoundParameters @{ TaskDirectory = $Value }
            $direct | Should -BeNullOrEmpty
        }

        It "returns in-project tasks when TaskDirectory is '.'" {
            New-CompletionTask -Folder $script:ProjRoot -TaskName 'root-level-task'
            $direct = Invoke-DirectCompleter -FakeBoundParameters @{ TaskDirectory = '.' }
            $direct | Should -Contain 'root-level-task'
            $direct | Should -Contain 'check'
        }
    }
}
