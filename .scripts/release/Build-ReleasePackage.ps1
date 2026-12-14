#Requires -Version 7.0

<#
.SYNOPSIS
    Builds the Bolt release package
.DESCRIPTION
    Copies bolt.ps1, its settings schema and example, Download-Starter.ps1 and the
    documentation files into <OutputDirectory>/Bolt. The release workflow then stamps the
    version into the copy of bolt.ps1 (Set-ScriptVersion.ps1) and zips the folder
    (Create-Archive.ps1). Bolt is one script (ADR 0009), so the package holds no module.
    Fails if a file is missing, so a release never ships without one.
.PARAMETER Version
    The version being released (e.g., 0.18.0, 1.0.0-beta). Used in messages only: the
    stamp step writes it into bolt.ps1.
.PARAMETER OutputDirectory
    Where the Bolt folder goes. Defaults to "release" in the current directory.
.PARAMETER SourceRoot
    The repository root to copy from. Defaults to the root that holds this script.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,

    [string]$OutputDirectory = "release",

    [string]$SourceRoot = (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent)
)

$ErrorActionPreference = 'Stop'

$packageDir = Join-Path -Path $OutputDirectory -ChildPath "Bolt"

Write-Host "Building Bolt release package (version: $Version)..." -ForegroundColor Cyan

New-Item -Path $packageDir -ItemType Directory -Force | Out-Null

$files = @(
    "bolt.ps1",
    "bolt.settings.schema.json",
    "bolt.settings.example.json",
    "Download-Starter.ps1",
    "README.md",
    "LICENSE",
    "CHANGELOG.md",
    "CONTRIBUTING.md",
    "SECURITY.md",
    "IMPLEMENTATION.md"
)

$missing = @()
foreach ($file in $files) {
    $source = Join-Path -Path $SourceRoot -ChildPath $file
    if (Test-Path -Path $source -PathType Leaf) {
        Copy-Item -Path $source -Destination $packageDir -Force
        Write-Host "  Copied: $file" -ForegroundColor Gray
    } else {
        $missing += $file
    }
}

if ($missing.Count -gt 0) {
    Write-Error "Release package is missing: $($missing -join ', ')"
    exit 1
}

Write-Host "Release package created at $packageDir" -ForegroundColor Green
exit 0
