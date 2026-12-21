#Requires -Version 7.0

# Tests for the token permissions of .github/workflows/ci.yml (issue #210).
#
# ci.yml only reads the repository, so its token needs `contents: read` and nothing more. Without a
# `permissions:` block the token gets the repository default, which may be read and write. The rule:
#
#   - ci.yml has a top-level `permissions:` block, before `jobs:`.
#   - The block has exactly one entry: `contents: read`.
#   - No permissions block anywhere in the file (top level or inside a job) grants write access, and
#     none uses write-all, read-all or {} (read-all is broader than contents: read).
#   - Guard: no pull_request_target trigger and no secrets. reference. If one is ever needed, change
#     this test on purpose.
#
# If a job ever needs more, give that job its own block. The top-level block stays read-only.
#
# The workflow is read as text, with comments removed, so a commented-out block does not count. No YAML
# module is needed.

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:Workflow = Join-Path -Path $script:ProjectRoot -ChildPath '.github' | Join-Path -ChildPath 'workflows' | Join-Path -ChildPath 'ci.yml'

    # The lines of the file without comments and without blank lines. Keeps the indentation.
    function Get-WorkflowLine {
        param([string]$Path)
        foreach ($line in (Get-Content -Path $Path)) {
            $code = $line -replace '(^|\s)#.*$', ''
            if ($code.Trim().Length -gt 0) { $code.TrimEnd() }
        }
    }

    # Finds every `permissions:` key. Returns its indent, its inline value (such as write-all) and the
    # lines under it that are indented deeper.
    function Get-PermissionsBlock {
        param([string[]]$Lines)
        for ($i = 0; $i -lt $Lines.Count; $i++) {
            if ($Lines[$i] -match '^(\s*)permissions:\s*(.*)$') {
                $indent = $Matches[1].Length
                $inline = $Matches[2].Trim()
                $body = [System.Collections.Generic.List[string]]::new()
                for ($j = $i + 1; $j -lt $Lines.Count; $j++) {
                    $depth = ($Lines[$j] -replace '^(\s*).*$', '$1').Length
                    if ($depth -le $indent) { break }
                    $body.Add($Lines[$j].Trim())
                }
                [PSCustomObject]@{ Line = $i; Indent = $indent; Inline = $inline; Entries = @($body) }
            }
        }
    }

    if (Test-Path -Path $script:Workflow) {
        $script:Lines = @(Get-WorkflowLine -Path $script:Workflow)
        $script:Blocks = @(Get-PermissionsBlock -Lines $script:Lines)
        $script:TopBlocks = @($script:Blocks | Where-Object { $_.Indent -eq 0 })
        $script:JobsLine = [array]::IndexOf($script:Lines, ($script:Lines | Where-Object { $_ -match '^jobs:\s*$' } | Select-Object -First 1))
    }
}

Describe "ci.yml token permissions" -Tag "Core", "Workflow" {

    It "has the workflow file" {
        $script:Workflow | Should -Exist
    }

    It "has a top-level permissions block" {
        $script:TopBlocks.Count | Should -Be 1 -Because 'ci.yml needs one top-level permissions: block, or the token gets the repository default'
    }

    It "puts the top-level permissions block before the jobs" {
        $script:TopBlocks.Count | Should -Be 1
        $script:JobsLine | Should -BeGreaterThan -1
        $script:TopBlocks[0].Line | Should -BeLessThan $script:JobsLine
    }

    It "lists the permissions as a block, not as a single value such as write-all or read-all" {
        $script:TopBlocks.Count | Should -Be 1
        $script:TopBlocks[0].Inline | Should -BeNullOrEmpty -Because 'permissions: <value> (write-all, read-all) is not least privilege'
    }

    It "grants exactly contents: read at the top level, and nothing else" {
        $script:TopBlocks.Count | Should -Be 1
        $script:TopBlocks[0].Entries | Should -Be @('contents: read')
    }

    It "grants no write permission in any permissions block, top level or in a job" {
        $writes = @(foreach ($block in $script:Blocks) {
                if ($block.Inline -match 'write') { "permissions: $($block.Inline)" }
                $block.Entries | Where-Object { $_ -match ':\s*write\b' }
            })
        $writes | Should -BeNullOrEmpty -Because 'ci.yml only reads the repository'
    }

    It "does not use write-all, read-all or an empty {} map as a permissions value" {
        $wide = @(foreach ($block in $script:Blocks) {
                if ($block.Inline -match '^(write-all|read-all|\{.*\})$') { "permissions: $($block.Inline)" }
            })
        $wide | Should -BeNullOrEmpty
    }

    It "has no pull_request_target trigger and no secrets reference" {
        $script:Lines | Where-Object { $_ -match '\bpull_request_target\b' } | Should -BeNullOrEmpty
        $script:Lines | Where-Object { $_ -match '\bsecrets\.' } | Should -BeNullOrEmpty
    }
}
