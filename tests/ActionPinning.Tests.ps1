#Requires -Version 7.0

# Tests for the actions used by the workflows in .github/workflows (issue #211).
#
# A version tag such as v4 can be moved to new code by whoever owns the action. The release and deploy
# workflows hold write access and secrets, so every action is pinned to a commit. The rules:
#
#   - Every `uses:` line of a GitHub or third-party action ends in @<40 lowercase hex characters>,
#     followed by a comment with the version, for example:
#         uses: actions/checkout@0123456789abcdef0123456789abcdef01234567 # v5.0.0
#     The comment is vN, vN.N or vN.N.N. Local actions (./path) and docker:// references are skipped.
#   - .github/dependabot.yml exists, has `version: 2`, and an entry for `github-actions` with
#     `directory: "/"` and a schedule with an interval, so each pinned SHA gets update pull requests.
#   - Six actions must not be on a major that runs on Node 20. The table below gives the first Node 24
#     major of each. To cover a new action, add one line to the table.
#   - Guards: each of ci.yml, release.yml and worker.yml has at least one `uses:` line, and the matching
#     function rejects a tag, a branch, a short SHA, a long SHA, upper case hex and a missing comment.
#
# The version is read from the comment. If a line has no comment but uses a tag such as @v4, the tag is
# read as the version, so the minimum-major test names the old major instead of a missing comment.
#
# The workflows are read as text. Full-line comments are skipped. No YAML module is needed.

BeforeDiscovery {
    $root = Split-Path -Path $PSScriptRoot -Parent
    $workflowDir = Join-Path -Path $root -ChildPath '.github' | Join-Path -ChildPath 'workflows'

    # One entry per `uses:` line of a non-local action. Plain data, so -ForEach can name each test.
    $script:UsesData = @(
        foreach ($file in (Get-ChildItem -Path $workflowDir -Filter '*.yml' -File -Force)) {
            $number = 0
            foreach ($line in (Get-Content -Path $file.FullName)) {
                $number++
                if ($line -match '^\s*#') { continue }
                if ($line -match '^\s*(?:-\s*)?uses:\s*(\S+)(?:\s+#\s*(.*?))?\s*$') {
                    $spec = $Matches[1].Trim('"', "'")
                    if ($spec.StartsWith('./') -or $spec.StartsWith('docker://')) { continue }
                    $name, $ref = $spec -split '@', 2
                    @{
                        File = $file.Name; Line = $number; Spec = $spec; Name = $name; Ref = $ref
                        Comment = $Matches[2]; Id = "$($file.Name):$number $spec"
                    }
                }
            }
        }
    )

    # First major that runs on Node 24, per action. Lower case names.
    $script:MinimumMajors = @(
        @{ Name = 'actions/checkout'; Minimum = 5 }
        @{ Name = 'actions/cache'; Minimum = 5 }
        @{ Name = 'actions/upload-artifact'; Minimum = 6 }
        @{ Name = 'actions/setup-node'; Minimum = 5 }
        @{ Name = 'softprops/action-gh-release'; Minimum = 3 }
        @{ Name = 'cloudflare/wrangler-action'; Minimum = 4 }
    )

    # Variables of this block are not visible when the tests run, so the counts are put into the data.
    $minimums = $script:MinimumMajors
    $all = $script:UsesData
    $script:MinimumMajors = @(foreach ($m in $minimums) {
            @{ Name = $m.Name; Minimum = $m.Minimum; Found = @($all | Where-Object { $_.Name.ToLowerInvariant() -eq $m.Name }).Count }
        })

    # The uses lines that the minimum table covers, each with its minimum.
    $script:CoveredUses = @(foreach ($u in $all) {
            $m = $minimums | Where-Object { $_.Name -eq $u.Name.ToLowerInvariant() }
            if ($m) { $u + @{ Minimum = $m.Minimum } }
        })

    $script:WorkflowFiles = @(foreach ($f in 'ci.yml', 'release.yml', 'worker.yml') {
            @{ File = $f; Parsed = @($all | Where-Object { $_.File -eq $f }).Count }
        })
}

BeforeAll {
    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:WorkflowDir = Join-Path -Path $script:ProjectRoot -ChildPath '.github' | Join-Path -ChildPath 'workflows'
    $script:Dependabot = Join-Path -Path $script:ProjectRoot -ChildPath '.github' | Join-Path -ChildPath 'dependabot.yml'

    # True when the ref is a full commit SHA: exactly 40 lowercase hex characters.
    function Test-PinnedRef {
        param([AllowNull()][string]$Ref)
        return [bool]($Ref -cmatch '^[0-9a-f]{40}$')
    }

    # True when the comment is a version: v4, v4.1 or v4.1.0.
    function Test-VersionComment {
        param([AllowNull()][string]$Comment)
        return [bool]($Comment -cmatch '^v\d+(\.\d+){0,2}$')
    }

    # The match function applied to a whole line: pinned, and followed by a version comment.
    function Test-PinnedUsesLine {
        param([string]$Line)
        if ($Line -notmatch '^\s*(?:-\s*)?uses:\s*(\S+)(?:\s+#\s*(.*?))?\s*$') { return $false }
        $name, $ref = $Matches[1] -split '@', 2
        return ((Test-PinnedRef -Ref $ref) -and (Test-VersionComment -Comment $Matches[2]))
    }

    # The major version of an action: from the comment, or from a plain tag such as v4. -1 if unknown.
    function Get-ActionMajor {
        param([AllowNull()][string]$Comment, [AllowNull()][string]$Ref)
        foreach ($text in @($Comment, $Ref)) {
            if ($text -cmatch '^v(\d+)(\.\d+){0,2}$') { return [int]$Matches[1] }
        }
        return -1
    }

    # The entries under `updates:` in dependabot.yml: ecosystem, directory and interval.
    function Get-DependabotUpdate {
        param([string]$Path)
        $lines = foreach ($line in (Get-Content -Path $Path)) {
            $code = $line -replace '(^|\s)#.*$', ''
            if ($code.Trim().Length -gt 0) { $code.TrimEnd() }
        }
        $entries = [System.Collections.Generic.List[object]]::new()
        $current = $null
        foreach ($line in $lines) {
            if ($line -match '^\s*-\s*package-ecosystem:\s*["'']?([^"''\s]+)["'']?\s*$') {
                $current = [PSCustomObject]@{ Ecosystem = $Matches[1]; Directory = $null; Interval = $null }
                $entries.Add($current)
            }
            elseif ($null -ne $current -and $line -match '^\s+directory:\s*["'']?([^"''\s]+)["'']?\s*$') {
                $current.Directory = $Matches[1]
            }
            elseif ($null -ne $current -and $line -match '^\s+interval:\s*["'']?([^"''\s]+)["'']?\s*$') {
                $current.Interval = $Matches[1]
            }
        }
        return , @($entries)
    }
}

Describe "Actions are pinned to commit SHAs" -Tag "Core", "Workflow" {

    It "pins <Id> to a full 40-character lowercase hex SHA" -ForEach $script:UsesData {
        Test-PinnedRef -Ref $Ref | Should -BeTrue -Because "'$Spec' uses a tag or branch, which can move. Pin it to a commit SHA"
    }

    It "gives <Id> a version comment such as # v4.1.0" -ForEach $script:UsesData {
        Test-VersionComment -Comment $Comment | Should -BeTrue -Because "the comment after the SHA names the version. Found: '$Comment'"
    }
}

Describe "Actions run on Node 24" -Tag "Core", "Workflow" {

    It "uses <Id> at or above its first Node 24 major" -ForEach $script:CoveredUses {
        $minimum = $Minimum
        $major = Get-ActionMajor -Comment $Comment -Ref $Ref
        $major | Should -BeGreaterOrEqual $minimum -Because "'$Name' v$minimum is the first major on Node 24. Version read: '$Comment' / '$Ref' (major $major, -1 means unreadable)"
    }

    It "covers <Name> with at least one uses line" -ForEach $script:MinimumMajors {
        $Found | Should -BeGreaterThan 0 -Because 'a table entry that matches no workflow is probably a typo'
    }
}

Describe "Dependabot keeps the pinned actions current" -Tag "Core", "Workflow" {

    It "has .github/dependabot.yml" {
        $script:Dependabot | Should -Exist
    }

    It "declares version 2" {
        $script:Dependabot | Should -Exist
        (Get-Content -Path $script:Dependabot) -match '^version:\s*2\s*(#.*)?$' | Should -Not -BeNullOrEmpty
    }

    It "has a github-actions entry for directory / with a schedule interval" {
        $script:Dependabot | Should -Exist
        $entries = Get-DependabotUpdate -Path $script:Dependabot
        $actions = @($entries | Where-Object { $_.Ecosystem -eq 'github-actions' })
        $actions.Count | Should -Be 1 -Because 'one github-actions entry is needed'
        $actions[0].Directory | Should -Be '/'
        $actions[0].Interval | Should -Not -BeNullOrEmpty -Because 'the entry needs schedule: interval:'
    }
}

Describe "Guards for the action pinning tests" -Tag "Core", "Workflow" {

    It "finds at least one uses line in <File>" -ForEach $script:WorkflowFiles {
        $path = Join-Path -Path $script:WorkflowDir -ChildPath $File
        $path | Should -Exist
        @(Get-Content -Path $path | Where-Object { $_ -match '^\s*(?:-\s*)?uses:' }).Count | Should -BeGreaterThan 0
    }

    It "parses the uses lines of <File> into the test data" -ForEach $script:WorkflowFiles {
        $Parsed | Should -BeGreaterThan 0 -Because "the parser found no uses line in $File, so the pinning tests would check nothing for it"
    }

    Context "the matching function" {

        BeforeAll {
            $script:Sha = '0123456789abcdef0123456789abcdef01234567'
        }

        It "accepts a full SHA with a version comment" {
            Test-PinnedUsesLine -Line "        uses: actions/checkout@$($script:Sha) # v5.0.0" | Should -BeTrue
            Test-PinnedUsesLine -Line "      - uses: actions/checkout@$($script:Sha) # v5" | Should -BeTrue
        }

        It "rejects <Case>" -ForEach @(
            @{ Case = 'a major tag'; Line = '        uses: actions/checkout@v4' }
            @{ Case = 'a major tag with a comment'; Line = '        uses: actions/checkout@v4 # v4' }
            @{ Case = 'a branch'; Line = '        uses: actions/checkout@main' }
            @{ Case = 'a SHA with 39 characters'; Line = '        uses: actions/checkout@0123456789abcdef0123456789abcdef0123456 # v5.0.0' }
            @{ Case = 'a SHA with 41 characters'; Line = '        uses: actions/checkout@0123456789abcdef0123456789abcdef012345678 # v5.0.0' }
            @{ Case = 'upper case hex'; Line = '        uses: actions/checkout@0123456789ABCDEF0123456789ABCDEF01234567 # v5.0.0' }
            @{ Case = 'a SHA with a non-hex character'; Line = '        uses: actions/checkout@0123456789abcdef0123456789abcdef0123456g # v5.0.0' }
            @{ Case = 'a SHA without a comment'; Line = '        uses: actions/checkout@0123456789abcdef0123456789abcdef01234567' }
            @{ Case = 'a SHA with an empty comment'; Line = '        uses: actions/checkout@0123456789abcdef0123456789abcdef01234567 #' }
            @{ Case = 'a SHA with a comment that is not a version'; Line = '        uses: actions/checkout@0123456789abcdef0123456789abcdef01234567 # latest' }
            @{ Case = 'a line with no ref'; Line = '        uses: actions/checkout' }
        ) {
            Test-PinnedUsesLine -Line $Line | Should -BeFalse
        }

        It "reads the major version from the comment, or from a plain tag" {
            Get-ActionMajor -Comment 'v5.0.1' -Ref $script:Sha | Should -Be 5
            Get-ActionMajor -Comment 'v6' -Ref $script:Sha | Should -Be 6
            Get-ActionMajor -Comment $null -Ref 'v4' | Should -Be 4
            Get-ActionMajor -Comment $null -Ref $script:Sha | Should -Be -1
            Get-ActionMajor -Comment 'latest' -Ref $script:Sha | Should -Be -1
        }
    }
}
