# ==============================================================================
# Bolt installer: installs the latest stable release into .\Bolt
# ==============================================================================
#   irm https://bolt.motowilliams.com | iex
#
# It asks nothing, so it also works from CI and from `curl ... | sh`
# (install.sh runs it through pwsh). To pick an older release, use Download.ps1,
# which lists every release and prompts.
#
# CODING STANDARD EXCEPTION - REMOTE EXECUTION
# ------------------------------------------------------------------------------
# `irm ... | iex` runs this text in the caller's own session, so the script:
#   - never calls `exit`, which would close the caller's terminal
#   - declares no param block and no [CmdletBinding()]
#   - does not change $ErrorActionPreference, which would leak into the session
# Failures use `throw`, which stops the script and, under `pwsh -Command`, makes
# the process exit non-zero. Write-Error would not stop it, so a failed checksum
# would still go on to extract the archive.
# ==============================================================================

$ProjectUri = "https://api.github.com/repos/motowilliams/bolt"

function Write-Banner {
    param (
        [string] $Message,
        [ConsoleColor] $Color = "Cyan",
        [int] $Width = 80
    )

    Write-Host ("=" * $Width) -ForegroundColor Gray
    Write-Host $Message -ForegroundColor $Color
    Write-Host ("=" * $Width) -ForegroundColor Gray
}

# Refuse early, before downloading anything
$extractPath = Join-Path -Path $PWD -ChildPath "Bolt"

if (Test-Path -Path $extractPath) {
    throw "Directory '$extractPath' already exists. Remove it or run this script from a different location."
}

# GitHub's "latest" is the newest release that is neither a draft nor a prerelease
Write-Host "Finding the latest Bolt release..." -ForegroundColor Cyan

try {
    $release = Invoke-RestMethod -Uri "$ProjectUri/releases/latest" -ErrorAction Stop
} catch {
    throw "Failed to fetch the latest release from GitHub ($ProjectUri/releases/latest): $_"
}

if (-not $release) {
    throw "No releases found at $ProjectUri/releases/latest"
}

$updatedDate = [DateTime]::Parse($release.updated_at).ToString("yyyy-MM-dd")
Write-Host "Installing $($release.name) (Updated: $updatedDate)" -ForegroundColor Green

# Find the zip and its checksum
$zipAsset = $release.assets | Where-Object -FilterScript { $_.name -like "*.zip" } | Select-Object -First 1
$shaAsset = $release.assets | Where-Object -FilterScript { $_.name -like "*.zip.sha256" } | Select-Object -First 1

if (-not $zipAsset) {
    throw "No zip file found in the assets of release $($release.name)"
}
if (-not $shaAsset) {
    throw "No SHA256 checksum file found in the assets of release $($release.name). Cannot proceed without validation."
}

$tempDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "bolt-download-$([Guid]::NewGuid())"
New-Item -Path $tempDir -ItemType Directory -Force | Out-Null

try {
    $zipPath = Join-Path -Path $tempDir -ChildPath $zipAsset.name
    Write-Host "`nDownloading $($zipAsset.name)..." -ForegroundColor Cyan
    try {
        Invoke-WebRequest -Uri $zipAsset.browser_download_url -OutFile $zipPath -ErrorAction Stop
    } catch {
        throw "Failed to download $($zipAsset.name): $_"
    }

    $shaPath = Join-Path -Path $tempDir -ChildPath $shaAsset.name
    Write-Host "Downloading $($shaAsset.name)..." -ForegroundColor Cyan
    try {
        Invoke-WebRequest -Uri $shaAsset.browser_download_url -OutFile $shaPath -ErrorAction Stop
    } catch {
        throw "Failed to download $($shaAsset.name): $_"
    }

    Write-Host "`nValidating SHA256 checksum..." -ForegroundColor Cyan
    $actualHash = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
    $expectedHash = ((Get-Content -Path $shaPath -Raw) -split "\s+")[0].Trim()

    if ($actualHash -ne $expectedHash) {
        throw "SHA256 checksum validation failed!`nExpected: $expectedHash`nActual:   $actualHash"
    }

    Write-Banner -Color Green "✓ SHA256 checksum validated"

    Write-Host "`nExtracting to the current directory..." -ForegroundColor Cyan
    try {
        Expand-Archive -Path $zipPath -DestinationPath $PWD -ErrorAction Stop
    } catch {
        throw "Failed to extract the archive: $_"
    }

    Write-Banner -Color Green "✓ Installed $($release.name) to: $extractPath"
    Write-Host "`nNext steps:" -ForegroundColor Cyan
    Write-Host "  1. cd Bolt" -ForegroundColor White
    Write-Host "  2. .\New-BoltModule.ps1 -Install" -ForegroundColor White
    Write-Host ""
} finally {
    if (Test-Path -Path $tempDir) {
        try {
            Remove-Item -Path $tempDir -Recurse -Force -ErrorAction Stop
        } catch {
            Write-Host "`n⚠ Could not remove the temporary directory: $tempDir" -ForegroundColor Yellow
        }
    }
}
