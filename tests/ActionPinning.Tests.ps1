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
#     Every *.yml and *.yaml file in .github/workflows is read, because GitHub runs both.
#   - .github/dependabot.yml exists and has, as text:
#         version: 2
#         updates:
#           - package-ecosystem: github-actions    (exactly one such entry)
#             directory: /                         (quotes allowed; "directories:" is not accepted)
#             schedule:
#               interval: daily, weekly or monthly (only under schedule: of that entry)
#     The keys of the entry can be in any order. A schedule interval under any other key (groups) does
#     not count.
#   - Six actions must not be on a major that runs on Node 20. The table below gives the first Node 24
#     major of each. To cover a new action, add one line to the table. An action that is not in the
#     table is still checked for the SHA and the comment, but not for a minimum major.
#   - Guards: each of ci.yml, release.yml and worker.yml has at least one `uses:` line, the matching
#     function rejects a tag, a branch, a short SHA, a long SHA, upper case hex and a missing comment,
#     and a .yaml file is picked up.
#
# Not scanned: docker:// references and composite actions under .github/actions/*/action.yml. None
# exist today and #211 does not ask for them.
#
# The version is read from the comment. If a line has no comment but uses a tag such as @v4, the tag is
# read as the version, so the minimum-major test names the old major instead of a missing comment.
#
# The workflows are read as text. Full-line comments are skipped. No YAML module is needed.

BeforeDiscovery {
    # The helper functions. Discovery and the tests both use them, so they are written once here and
    # run in both places. The global variable is removed in AfterAll.
    $global:ActionPinHelpers = {
        # The .yml and .yaml files of a folder.
        function Get-WorkflowFile {
            [CmdletBinding()]
            param([string]$Directory)
            Get-ChildItem -Path $Directory -File -Force | Where-Object { $_.Extension -in '.yml', '.yaml' } | Sort-Object -Property Name
        }

        # The parts of a `uses:` line of a non-local action, or $null for any other line (a comment,
        # a local ./ action, a docker:// reference, a line that is not a uses line).
        function Get-UsesFromLine {
            [CmdletBinding()]
            param([AllowNull()][string]$Line)
            if ($Line -match '^\s*#') { return $null }
            if ($Line -notmatch '^\s*(?:-\s*)?uses:\s*(\S+)(?:\s+#\s*(.*?))?\s*$') { return $null }
            $comment = $Matches[2]
            $spec = $Matches[1].Trim('"', "'")
            if ($spec.StartsWith('./') -or $spec.StartsWith('docker://')) { return $null }
            $name, $ref = $spec -split '@', 2
            return [PSCustomObject]@{ Spec = $spec; Name = $name; Ref = $ref; Comment = $comment }
        }

        # True when the ref is a full commit SHA: exactly 40 lowercase hex characters.
        function Test-PinnedRef {
            [CmdletBinding()]
            param([AllowNull()][string]$Ref)
            return [bool]($Ref -cmatch '^[0-9a-f]{40}$')
        }

        # True when the comment is a version: v4, v4.1 or v4.1.0.
        function Test-VersionComment {
            [CmdletBinding()]
            param([AllowNull()][string]$Comment)
            return [bool]($Comment -cmatch '^v\d+(\.\d+){0,2}$')
        }

        # The match function applied to a whole line: pinned, and followed by a version comment.
        function Test-PinnedUsesLine {
            [CmdletBinding()]
            param([AllowNull()][string]$Line)
            $uses = Get-UsesFromLine -Line $Line
            if ($null -eq $uses) { return $false }
            return ((Test-PinnedRef -Ref $uses.Ref) -and (Test-VersionComment -Comment $uses.Comment))
        }

        # The major version of an action: from the comment, or from a plain tag such as v4. -1 if unknown.
        function Get-ActionMajor {
            [CmdletBinding()]
            param([AllowNull()][string]$Comment, [AllowNull()][string]$Ref)
            foreach ($text in @($Comment, $Ref)) {
                if ($text -cmatch '^v(\d+)(\.\d+){0,2}$') { return [int]$Matches[1] }
            }
            return -1
        }

        # Reads the lines of dependabot.yml: the version, whether updates: exists at the top level, and the
        # entries under it. Each entry has the ecosystem, the directory and the interval. The interval
        # counts only when it is a child of that entry's schedule: key.
        function Get-DependabotInfo {
            [CmdletBinding()]
            param([AllowNull()][AllowEmptyCollection()][string[]]$Lines)

            $code = @(foreach ($line in $Lines) {
                    $text = $line -replace '(^|\s)#.*$', ''
                    if ($text.Trim().Length -gt 0) { $text.TrimEnd() }
                })
            $unquote = { param($v) $v.Trim().Trim('"', "'") }
            $indentOf = { param($s) ($s -replace '^(\s*).*$', '$1').Length }

            $version = $null
            $hasUpdates = $false
            $entries = [System.Collections.Generic.List[object]]::new()
            $inUpdates = $false
            $itemIndent = -1
            $keyIndent = -1
            $current = $null
            $currentKey = $null
            $scheduleIndent = -1

            foreach ($line in $code) {
                $indent = & $indentOf $line
                if ($indent -eq 0 -and $line -notmatch '^-') {
                    $inUpdates = $false
                    $current = $null
                    if ($line -match '^version:\s*(.*)$') { $version = & $unquote $Matches[1] }
                    if ($line -match '^updates:\s*$') { $hasUpdates = $true; $inUpdates = $true; $itemIndent = -1 }
                    continue
                }
                if (-not $inUpdates) { continue }

                $body = $line
                if ($line -match '^(\s*-\s+)(.*)$') {
                    if ($itemIndent -lt 0) { $itemIndent = $indent }
                    if ($indent -eq $itemIndent) {
                        $current = [PSCustomObject]@{ Ecosystem = $null; Directory = $null; Interval = $null }
                        $entries.Add($current)
                        $keyIndent = $Matches[1].Length
                        $currentKey = $null
                        $body = (' ' * $keyIndent) + $Matches[2]
                        $indent = $keyIndent
                    }
                }
                if ($null -eq $current) { continue }

                if ($indent -eq $keyIndent -and $body -match '^\s*([A-Za-z0-9_-]+):\s*(.*)$') {
                    $currentKey = $Matches[1]
                    $value = & $unquote $Matches[2]
                    switch ($currentKey) {
                        'package-ecosystem' { $current.Ecosystem = $value }
                        'directory' { $current.Directory = $value }
                        'schedule' { $scheduleIndent = -1 }
                    }
                }
                elseif ($indent -gt $keyIndent -and $currentKey -eq 'schedule' -and $body -match '^\s*interval:\s*(.*)$') {
                    if ($scheduleIndent -lt 0) { $scheduleIndent = $indent }
                    if ($indent -eq $scheduleIndent) { $current.Interval = & $unquote $Matches[1] }
                }
                elseif ($indent -gt $keyIndent -and $currentKey -eq 'schedule' -and $scheduleIndent -lt 0) {
                    $scheduleIndent = $indent
                }
            }
            return [PSCustomObject]@{ Version = $version; HasUpdates = $hasUpdates; Entries = @($entries) }
        }
    }
    . $global:ActionPinHelpers

    $root = Split-Path -Path $PSScriptRoot -Parent
    $workflowDir = Join-Path -Path $root -ChildPath '.github' | Join-Path -ChildPath 'workflows'

    # One entry per `uses:` line of a non-local action. Plain data, so -ForEach can name each test.
    $script:UsesData = @(
        foreach ($file in (Get-WorkflowFile -Directory $workflowDir)) {
            $number = 0
            foreach ($line in (Get-Content -Path $file.FullName)) {
                $number++
                $uses = Get-UsesFromLine -Line $line
                if ($null -eq $uses) { continue }
                @{
                    File = $file.Name; Line = $number; Spec = $uses.Spec; Name = $uses.Name; Ref = $uses.Ref
                    Comment = $uses.Comment; Id = "$($file.Name):$number $($uses.Spec)"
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
    . $global:ActionPinHelpers

    $script:ProjectRoot = Split-Path -Path $PSScriptRoot -Parent
    $script:WorkflowDir = Join-Path -Path $script:ProjectRoot -ChildPath '.github' | Join-Path -ChildPath 'workflows'
    $script:Dependabot = Join-Path -Path $script:ProjectRoot -ChildPath '.github' | Join-Path -ChildPath 'dependabot.yml'
}

AfterAll {
    Remove-Variable -Name ActionPinHelpers -Scope Global -ErrorAction SilentlyContinue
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
        $major = Get-ActionMajor -Comment $Comment -Ref $Ref
        $major | Should -BeGreaterOrEqual $Minimum -Because "'$Name' v$Minimum is the first major on Node 24. Version read: '$Comment' / '$Ref' (major $major, -1 means unreadable)"
    }

    It "covers <Name> with at least one uses line" -ForEach $script:MinimumMajors {
        $Found | Should -BeGreaterThan 0 -Because 'a table entry that matches no workflow is probably a typo'
    }
}

Describe "Dependabot keeps the pinned actions current" -Tag "Core", "Workflow" {

    BeforeAll {
        if (Test-Path -Path $script:Dependabot) {
            $script:Info = Get-DependabotInfo -Lines @(Get-Content -Path $script:Dependabot)
            $script:ActionEntries = @($script:Info.Entries | Where-Object { $_.Ecosystem -eq 'github-actions' })
        }
    }

    It "has .github/dependabot.yml" {
        $script:Dependabot | Should -Exist
    }

    It "declares version 2" {
        $script:Dependabot | Should -Exist
        $script:Info.Version | Should -Be '2'
    }

    It "has a top-level updates list" {
        $script:Dependabot | Should -Exist
        $script:Info.HasUpdates | Should -BeTrue
        $script:Info.Entries.Count | Should -BeGreaterThan 0
    }

    It "has exactly one github-actions entry" {
        $script:Dependabot | Should -Exist
        $script:ActionEntries.Count | Should -Be 1
    }

    It "updates the github-actions entry for directory /" {
        $script:ActionEntries.Count | Should -Be 1
        $script:ActionEntries[0].Directory | Should -Be '/'
    }

    It "sets a daily, weekly or monthly interval under schedule in the github-actions entry" {
        $script:ActionEntries.Count | Should -Be 1
        $script:ActionEntries[0].Interval | Should -BeIn @('daily', 'weekly', 'monthly')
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

    It "picks up .yml and .yaml files and nothing else" {
        $dir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-actionpin-$(Get-Random)"
        try {
            New-Item -ItemType Directory -Path $dir | Out-Null
            Set-Content -Path (Join-Path -Path $dir -ChildPath 'a.yml') -Value 'x'
            Set-Content -Path (Join-Path -Path $dir -ChildPath 'b.yaml') -Value '      - uses: actions/checkout@v4'
            Set-Content -Path (Join-Path -Path $dir -ChildPath 'c.txt') -Value 'x'
            $files = @(Get-WorkflowFile -Directory $dir)
            $files.Name | Should -Be @('a.yml', 'b.yaml')
            # The unpinned action in the .yaml file is seen and rejected.
            $line = Get-Content -Path (Join-Path -Path $dir -ChildPath 'b.yaml')
            (Get-UsesFromLine -Line $line).Name | Should -Be 'actions/checkout'
            Test-PinnedUsesLine -Line $line | Should -BeFalse
        }
        finally {
            if ($dir.StartsWith([System.IO.Path]::GetTempPath()) -and (Split-Path -Path $dir -Leaf) -like 'bolt-actionpin-*') {
                Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It "reads the real workflows with the same function the guards use" {
        $real = @(Get-WorkflowFile -Directory $script:WorkflowDir | ForEach-Object { Get-Content -Path $_.FullName } |
                ForEach-Object { Get-UsesFromLine -Line $_ } | Where-Object { $null -ne $_ })
        $real.Count | Should -BeGreaterThan 0
        # Every line the guard function calls pinned must also be pinned by the same rules on the data.
        foreach ($u in $real) {
            (Test-PinnedRef -Ref $u.Ref) | Should -Be ($u.Ref -cmatch '^[0-9a-f]{40}$')
        }
    }

    It "skips comments, local actions and docker references" {
        Get-UsesFromLine -Line '      # - uses: actions/checkout@v4' | Should -BeNullOrEmpty
        Get-UsesFromLine -Line '      - uses: ./.github/actions/x' | Should -BeNullOrEmpty
        Get-UsesFromLine -Line '        uses: docker://alpine:3.20' | Should -BeNullOrEmpty
        Get-UsesFromLine -Line '        run: echo uses' | Should -BeNullOrEmpty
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

    Context "the dependabot reader" {

        It "accepts <Case>" -ForEach @(
            @{ Case = 'the standard file'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /`n    schedule:`n      interval: weekly" }
            @{ Case = 'quoted values and comments'; Text = "# top`nversion: 2 # v2`nupdates:`n  - package-ecosystem: `"github-actions`"`n    directory: `"/`"`n    schedule:`n      interval: 'daily' # often" }
            @{ Case = 'the keys in another order'; Text = "version: 2`nupdates:`n  - directory: /`n    schedule:`n      interval: monthly`n    package-ecosystem: github-actions" }
            @{ Case = 'a list item written at the same indent as updates'; Text = "version: 2`nupdates:`n- package-ecosystem: github-actions`n  directory: /`n  schedule:`n    interval: weekly" }
            @{ Case = 'another ecosystem next to github-actions'; Text = "version: 2`nupdates:`n  - package-ecosystem: npm`n    directory: /web`n    schedule:`n      interval: hourly`n  - package-ecosystem: github-actions`n    directory: /`n    schedule:`n      interval: weekly" }
            @{ Case = 'a groups key after the schedule'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /`n    schedule:`n      interval: weekly`n    groups:`n      all:`n        patterns: ['*']" }
        ) {
            $info = Get-DependabotInfo -Lines ($Text -split "`n")
            $entry = @($info.Entries | Where-Object { $_.Ecosystem -eq 'github-actions' })
            $info.Version | Should -Be '2'
            $info.HasUpdates | Should -BeTrue
            $entry.Count | Should -Be 1
            $entry[0].Directory | Should -Be '/'
            $entry[0].Interval | Should -BeIn @('daily', 'weekly', 'monthly')
        }

        It "does not read a valid github-actions entry from <Case>" -ForEach @(
            @{ Case = 'an empty file'; Text = '' }
            @{ Case = 'a comment-only file'; Text = '# version: 2' }
            @{ Case = 'a one-line file with the wrong version'; Text = 'version: 3' }
            @{ Case = 'a file with no updates key'; Text = "version: 2`n- package-ecosystem: github-actions`n  directory: /`n  schedule:`n    interval: weekly" }
            @{ Case = 'an entry with no schedule'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /" }
            @{ Case = 'an interval that is not under schedule'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /`n    interval: weekly" }
            @{ Case = 'an interval under groups'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /`n    schedule:`n      day: monday`n    groups:`n      all:`n        interval: weekly" }
            @{ Case = 'an interval value that is not daily, weekly or monthly'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /`n    schedule:`n      interval: hourly" }
            @{ Case = 'directories instead of directory'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directories: [/]`n    schedule:`n      interval: weekly" }
            @{ Case = 'a directory other than /'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /src`n    schedule:`n      interval: weekly" }
            @{ Case = 'the directory of another entry'; Text = "version: 2`nupdates:`n  - package-ecosystem: npm`n    directory: /`n    schedule:`n      interval: weekly`n  - package-ecosystem: github-actions`n    schedule:`n      interval: weekly" }
            @{ Case = 'the interval of another entry'; Text = "version: 2`nupdates:`n  - package-ecosystem: github-actions`n    directory: /`n  - package-ecosystem: npm`n    directory: /`n    schedule:`n      interval: weekly" }
        ) {
            $info = Get-DependabotInfo -Lines ($Text -split "`n")
            $entry = @($info.Entries | Where-Object { $_.Ecosystem -eq 'github-actions' })
            $valid = ($info.Version -eq '2') -and $info.HasUpdates -and ($entry.Count -eq 1) -and
            ($entry[0].Directory -eq '/') -and ($entry[0].Interval -in @('daily', 'weekly', 'monthly'))
            $valid | Should -BeFalse
        }
    }
}
