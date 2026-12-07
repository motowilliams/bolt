#Requires -Version 7.0
<#
.SYNOPSIS
    Stamps the release version into the packaged bolt.ps1
.DESCRIPTION
    Replaces the placeholder line `$script:BoltVersion = '0.0.0-dev'` in the given
    bolt.ps1 with the version being released, so `bolt.ps1 -ShowVersion` reports it.
    The release workflow runs this on the staged copy in release/Bolt after the
    module is built and before it is archived. The source in git keeps the placeholder.

    The version comes from a tag name and is written into script source, so only a
    plain semantic version is accepted (1.2.3 or 1.2.3-beta.1). Anything else, a missing
    file, or a file without exactly one placeholder line fails, and the file is left
    exactly as it was.
.PARAMETER Path
    The bolt.ps1 to stamp. Defaults to release/Bolt/bolt.ps1.
.PARAMETER Version
    The version being released (e.g., 0.14.1, 1.0.0-beta.1)
.EXAMPLE
    .\Set-ScriptVersion.ps1 -Version 0.14.1
#>
[CmdletBinding()]
param(
    [string]$Path = (Join-Path -Path "release" -ChildPath "Bolt" | Join-Path -ChildPath "bolt.ps1"),

    [Parameter(Mandatory = $true)]
    [string]$Version
)

# \A ... \z, not ^ ... $, because $ also matches before a trailing newline
$semanticVersion = '\A\d+\.\d+\.\d+(-[0-9A-Za-z]+(\.[0-9A-Za-z]+)*)?\z'
$placeholder = "`$script:BoltVersion = '0.0.0-dev'"

if ($Version -notmatch $semanticVersion) {
    throw "'$Version' is not a valid semantic version (expected 1.2.3 or 1.2.3-beta.1)"
}

if (-not (Test-Path -Path $Path -PathType Leaf)) {
    throw "File '$Path' does not exist"
}

# Read and write the bytes' own encoding, so a BOM and the line endings are kept
$bytes = [System.IO.File]::ReadAllBytes((Resolve-Path -Path $Path).Path)
$hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
$encoding = [System.Text.UTF8Encoding]::new($hasBom)
$text = $encoding.GetString($bytes, $(if ($hasBom) { 3 } else { 0 }), $bytes.Length - $(if ($hasBom) { 3 } else { 0 }))

$count = ([regex]::Matches($text, [regex]::Escape($placeholder))).Count
if ($count -ne 1) {
    throw "Expected exactly one version placeholder line ($placeholder) in '$Path', found $count"
}

$stamped = $text.Replace($placeholder, "`$script:BoltVersion = '$Version'")
[System.IO.File]::WriteAllText((Resolve-Path -Path $Path).Path, $stamped, $encoding)

Write-Host "Stamped version $Version into $Path" -ForegroundColor Green
