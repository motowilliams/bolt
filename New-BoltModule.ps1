#Requires -Version 7.0
using namespace System.Management.Automation

<#
.SYNOPSIS
    Bolt! Module builder and installer
.DESCRIPTION
    Manages the Bolt PowerShell module installation, uninstallation, and building.
    This script handles creating the module structure, copying files, and managing
    module paths across different platforms (Windows, Linux, macOS).
.PARAMETER Install
    Install Bolt as a PowerShell module for the current user. This enables the
    'bolt' command to be used globally from any directory.
.PARAMETER Uninstall
    Remove Bolt from the PowerShell module installation. Automatically detects all
    installed versions and removes them.
.PARAMETER ModuleOutputPath
    Specify a custom path where the module should be installed. If not provided,
    uses the default user module path. Used with -Install parameter.
.PARAMETER NoImport
    Do not automatically import the module after installation. Used with -Install
    parameter for build and release scenarios.
.PARAMETER Force
    Skip confirmation prompt before uninstalling. Used with -Uninstall parameter.
.EXAMPLE
    .\New-BoltModule.ps1 -Install
    Installs Bolt as a PowerShell module for the current user.
.EXAMPLE
    .\New-BoltModule.ps1 -Install -NoImport
    Installs the module without importing it (useful for build scenarios).
.EXAMPLE
    .\New-BoltModule.ps1 -Install -ModuleOutputPath "C:\Custom\Path"
    Installs the module to a custom path.
.EXAMPLE
    .\New-BoltModule.ps1 -Uninstall
    Removes Bolt from all installed locations.
.EXAMPLE
    .\New-BoltModule.ps1 -Uninstall -Force
    Removes Bolt without confirmation prompt.
#>
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    # Install parameter set
    [Parameter(Mandatory = $true, ParameterSetName = 'Install')]
    [switch]$Install,

    [Parameter(ParameterSetName = 'Install')]
    [string]$ModuleOutputPath,

    [Parameter(ParameterSetName = 'Install')]
    [switch]$NoImport,

    # Uninstall parameter set
    [Parameter(Mandatory = $true, ParameterSetName = 'Uninstall')]
    [switch]$Uninstall,

    [Parameter(ParameterSetName = 'Uninstall')]
    [switch]$Force
)

function Install-BoltModule {
    <#
    .SYNOPSIS
        Installs Bolt as a PowerShell module for the current user
    .DESCRIPTION
        Creates a PowerShell module in the user module path:
        - Windows: ~/Documents/PowerShell/Modules/Bolt/
        - Linux/macOS: ~/.local/share/powershell/Modules/Bolt/

        The module allows running 'bolt' commands from any directory and
        searches upward from the current directory for .build/ folders.
    .PARAMETER ModuleOutputPath
        Custom path where the module should be installed. If not provided,
        uses the default user module path.
    .PARAMETER NoImport
        Do not automatically import the module after installation. Used for
        build and release scenarios.
    #>
    [CmdletBinding()]
    param(
        [string]$ModuleOutputPath,
        [switch]$NoImport
    )

    Write-Host "Installing Bolt as a PowerShell module..." -ForegroundColor Cyan
    Write-Host ""

    # Determine module installation path (cross-platform)
    $moduleName = "Bolt"

    if ($ModuleOutputPath) {
        # Use custom path
        $userModulePath = Join-Path $ModuleOutputPath $moduleName
        Write-Host "Using custom module path: $userModulePath" -ForegroundColor Gray
    }
    else {
        # Use the first user-writable path from $env:PSModulePath
        # Windows: ~/Documents/PowerShell/Modules (via MyDocuments)
        # Linux/macOS: ~/.local/share/powershell/Modules (via LocalApplicationData)
        if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6 -or (-not $IsLinux -and -not $IsMacOS)) {
            # Windows
            $userModulePath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) "PowerShell" "Modules" $moduleName
        }
        else {
            # Linux/macOS
            $userModulePath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "powershell" "Modules" $moduleName
        }
        Write-Host "Using default module path: $userModulePath" -ForegroundColor Gray
    }

    # Find bolt.ps1 before touching an existing install, so a failed lookup cannot
    # leave a working module deleted. It sits next to this script in a release folder
    # and in a clone; the parent folder is also checked for a script kept in a subfolder.
    $boltScriptPath = $null
    $boltSearchPaths = @(
        (Join-Path -Path $PSScriptRoot -ChildPath "bolt.ps1"),
        (Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath "bolt.ps1")
    )
    foreach ($candidate in $boltSearchPaths) {
        if (Test-Path -Path $candidate -PathType Leaf) {
            $boltScriptPath = $candidate
            break
        }
    }
    if (-not $boltScriptPath) {
        Write-Error "Could not find bolt.ps1. Looked in: $($boltSearchPaths -join ', ')"
        return $false
    }

    # Create module directory (overwrites if exists for idempotency)
    if (Test-Path $userModulePath) {
        Write-Host "Module directory exists, updating..." -ForegroundColor Yellow
        Remove-Item -Path $userModulePath -Recurse -Force
    }

    New-Item -Path $userModulePath -ItemType Directory -Force | Out-Null
    Write-Host "Created module directory: $userModulePath" -ForegroundColor Gray

    # Copy bolt.ps1 to the module directory (so it can be invoked as a script)
    $boltModulePath = Join-Path -Path $userModulePath -ChildPath "bolt.ps1"
    Copy-Item -Path $boltScriptPath -Destination $boltModulePath -Force
    Write-Host "Copied bolt script to module" -ForegroundColor Gray

    # bolt.ps1 checks bolt.settings.json against this schema only when the schema is next to it
    $schemaScriptPath = Join-Path -Path $PSScriptRoot -ChildPath "bolt.settings.schema.json"
    if (Test-Path -Path $schemaScriptPath) {
        Copy-Item -Path $schemaScriptPath -Destination (Join-Path -Path $userModulePath -ChildPath "bolt.settings.schema.json") -Force
        Write-Host "Copied settings schema to module" -ForegroundColor Gray
    }

    # Generate module script (.psm1) that wraps bolt.ps1 with upward directory search
    $moduleScriptPath = Join-Path $userModulePath "$moduleName.psm1"

    $moduleScript = @"
#Requires -Version 7.0
using namespace System.Management.Automation

<#
.SYNOPSIS
    Bolt! Build orchestration for PowerShell (Module Version)
.DESCRIPTION
    PowerShell module version of Bolt that searches upward from the current directory
    for .build/ folders, enabling 'bolt' command usage from any project directory.
#>

function Find-BuildDirectory {
    <#
    .SYNOPSIS
        Searches upward from current directory for .build folder
    .DESCRIPTION
        Recursively searches parent directories for .build folder, similar to how
        git searches for .git directory. Returns the path to .build if found.
    .PARAMETER StartPath
        The directory to start searching from. Defaults to current location.
    .PARAMETER TaskDirectory
        The directory name to search for. Defaults to '.build'.
    #>
    [CmdletBinding()]
    param(
        [string]`$StartPath = (Get-Location).Path,
        [string]`$TaskDirectory = '.build'
    )

    `$currentPath = `$StartPath
    `$iterations = 0
    `$maxIterations = 100  # Prevent infinite loops

    while (`$currentPath -and `$iterations -lt `$maxIterations) {
        `$buildPath = Join-Path `$currentPath `$TaskDirectory

        Write-Verbose "Searching for '`$TaskDirectory' in: `$currentPath"

        if (Test-Path `$buildPath -PathType Container) {
            Write-Verbose "Found '`$TaskDirectory' at: `$buildPath"
            return `$buildPath
        }

        # Move to parent directory
        `$parent = Split-Path `$currentPath -Parent

        # Check if we've reached the root
        if (`$parent -eq `$currentPath -or [string]::IsNullOrEmpty(`$parent)) {
            break
        }

        `$currentPath = `$parent
        `$iterations++
    }

    Write-Verbose "'`$TaskDirectory' not found in any parent directory"
    return `$null
}

function Invoke-Bolt {
    <#
    .SYNOPSIS
        Bolt! Build orchestration
    .DESCRIPTION
        Executes Bolt build tasks. When running as a module, searches upward from
        the current directory for .build/ folder.
    .PARAMETER Task
        One or more task names to execute
    .PARAMETER ListTasks
        Display all available tasks
    .PARAMETER Only
        Skip task dependencies
    .PARAMETER Outline
        Show task execution plan without running
    .PARAMETER TaskDirectory
        Override the default .build directory name
    .PARAMETER NewTask
        Create a new task file
    .PARAMETER ValidateTasks
        Check every task file and bolt.settings.json, and print a report
    .PARAMETER ListVariables
        Show the built-in and user-defined variables tasks receive as `$BoltConfig
    .PARAMETER AddVariable
        Add or change a variable in bolt.settings.json. Use with -Name and -Value
    .PARAMETER Name
        The variable name for -AddVariable
    .PARAMETER Value
        The variable value for -AddVariable
    .PARAMETER RemoveVariable
        Remove a variable from bolt.settings.json. Use with -VariableName
    .PARAMETER VariableName
        The variable name for -RemoveVariable
    .PARAMETER ShowVersion
        Print the Bolt version and exit. Works outside a project
    .PARAMETER Arguments
        Additional arguments to pass to tasks
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string[]]`$Task,

        [Alias('Help')]
        [switch]`$ListTasks,

        [switch]`$Only,

        [switch]`$Outline,

        [string]`$TaskDirectory = '.build',

        [string]`$NewTask,

        [switch]`$ValidateTasks,

        [switch]`$ListVariables,

        [switch]`$AddVariable,

        [string]`$Name,

        [AllowEmptyString()]
        [string]`$Value,

        [switch]`$RemoveVariable,

        [string]`$VariableName,

        [switch]`$ShowVersion,

        [Parameter(ValueFromRemainingArguments)]
        [string[]]`$Arguments
    )

    # -ShowVersion needs no project, so answer it before looking for a .build folder. Only when
    # it is the only parameter (common parameters such as -Verbose do not count): bolt.ps1 does
    # not allow it together with anything else, so a combined call goes on to bolt.ps1, which
    # reports the error the way the script does.
    `$commonParameterNames = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
    `$otherParameters = @(`$PSBoundParameters.Keys | Where-Object -FilterScript { `$_ -ne 'ShowVersion' -and `$_ -notin `$commonParameterNames })
    if (`$ShowVersion -and `$otherParameters.Count -eq 0) {
        & (Join-Path `$PSScriptRoot "bolt.ps1") -ShowVersion
        return
    }

    # Find the project root with .build directory. -ShowVersion combined with other parameters
    # needs no project: skip the search so bolt.ps1 reports its own parameter-set error.
    if (`$ShowVersion) {
        `$buildPath = (Get-Location).Path
        `$projectRoot = `$buildPath
    } else {
        `$buildPath = Find-BuildDirectory -TaskDirectory `$TaskDirectory
    }

    if (-not `$buildPath) {
        Write-Error "Could not find '`$TaskDirectory' directory in current path or any parent directory."
        Write-Host "Searched from: `$(Get-Location)" -ForegroundColor Yellow
        Write-Host "Make sure you're in a directory within a project that has a '`$TaskDirectory' folder." -ForegroundColor Yellow
        return
    }

    # Get the project root (parent of .build)
    if (-not `$ShowVersion) {
        `$projectRoot = Split-Path `$buildPath -Parent
    }

    Write-Verbose "Project root: `$projectRoot"
    Write-Verbose "Build path: `$buildPath"

    # Get path to the bolt.ps1 script in this module
    `$boltScriptPath = Join-Path `$PSScriptRoot "bolt.ps1"

    # Build parameter hashtable for splatting
    `$boltParams = @{}
    if (`$Task) { `$boltParams['Task'] = `$Task }
    if (`$ListTasks) { `$boltParams['ListTasks'] = `$true }
    if (`$Only) { `$boltParams['Only'] = `$true }
    if (`$Outline) { `$boltParams['Outline'] = `$true }
    if (`$PSBoundParameters.ContainsKey('TaskDirectory')) { `$boltParams['TaskDirectory'] = `$TaskDirectory }
    if (`$NewTask) { `$boltParams['NewTask'] = `$NewTask }
    if (`$ShowVersion) { `$boltParams['ShowVersion'] = `$true }
    if (`$ValidateTasks) { `$boltParams['ValidateTasks'] = `$true }
    if (`$ListVariables) { `$boltParams['ListVariables'] = `$true }
    if (`$AddVariable) { `$boltParams['AddVariable'] = `$true }
    if (`$PSBoundParameters.ContainsKey('Name')) { `$boltParams['Name'] = `$Name }
    if (`$PSBoundParameters.ContainsKey('Value')) { `$boltParams['Value'] = `$Value }
    if (`$RemoveVariable) { `$boltParams['RemoveVariable'] = `$true }
    if (`$PSBoundParameters.ContainsKey('VariableName')) { `$boltParams['VariableName'] = `$VariableName }
    if (`$Arguments) { `$boltParams['Arguments'] = `$Arguments }

    # Execute bolt.ps1 from the project root directory
    # Set environment variable to signal module mode and pass the project root
    try {
        Push-Location `$projectRoot

        # Set environment variable to tell bolt.ps1 it's running in module mode
        `$env:BOLT_PROJECT_ROOT = `$projectRoot

        # Execute bolt.ps1 with proper parameter splatting
        try {
            & `$boltScriptPath @boltParams
        } catch [System.Management.Automation.ParameterBindingException] {
            # bolt.ps1 rejected the parameter combination (for example a task name with
            # -AddVariable). That error sets no exit code and `$? stays true, so a CI step
            # would pass. Throw, so pwsh -File and -Command exit 1. Do not call exit: it would
            # close an interactive console, while a throw only stops the command and the caller
            # can catch it.
            throw
        }

        # Propagate exit code
        if (`$LASTEXITCODE -ne 0 -and `$null -ne `$LASTEXITCODE) {
            exit `$LASTEXITCODE
        }

    } finally {
        # Clean up environment variable
        Remove-Item Env:BOLT_PROJECT_ROOT -ErrorAction SilentlyContinue
        Pop-Location
    }
}

# Create alias first, then export
Set-Alias -Name bolt -Value Invoke-Bolt
Export-ModuleMember -Function Invoke-Bolt -Alias bolt

# Register argument completer for tab completion
`$taskCompleter = {
    param(`$commandName, `$parameterName, `$wordToComplete, `$commandAst, `$fakeBoundParameters)

    # Check if -TaskDirectory was specified in the command
    `$taskDir = '.build'
    if (`$fakeBoundParameters.ContainsKey('TaskDirectory')) {
        `$taskDir = `$fakeBoundParameters['TaskDirectory']
    }

    # Find the build directory by searching upward
    `$buildPath = Find-BuildDirectory -TaskDirectory `$taskDir

    if (-not `$buildPath) {
        return @()
    }

    # Scan for project-specific tasks in task directory
    `$projectTasks = @()
    if (Test-Path `$buildPath) {
        `$buildFiles = Get-ChildItem `$buildPath -Filter '*.ps1' -File -Force
        foreach (`$file in `$buildFiles) {
            # Extract task name from file
            `$lines = Get-Content `$file.FullName -First 20 -ErrorAction SilentlyContinue
            `$content = `$lines -join "``n"
            if (`$content -match '(?m)^#\s*TASK:\s*(.+)`$') {
                `$taskNames = `$Matches[1] -split ',' | ForEach-Object { `$_.Trim() }
                `$projectTasks += `$taskNames
            } else {
                # If there is no TASK tag, use the noun portion of the filename as the task name
                `$parts = `$file.BaseName -split '-'
                if (`$parts.Count -gt 1) {
                    `$taskName = (`$parts[1..(`$parts.Count-1)] -join '-').ToLower()
                } else {
                    `$taskName = `$parts[0].ToLower()
                }
                `$projectTasks += `$taskName
            }
        }
    }

    # Core tasks (defined in bolt.ps1)
    `$coreTasks = @('check-index', 'check')

    # Combine and get unique task names
    `$allTasks = (`$coreTasks + `$projectTasks) | Select-Object -Unique | Sort-Object

    # Return matching completions
    `$allTasks | Where-Object { `$_ -like "`$wordToComplete*" } |
    ForEach-Object {
        [System.Management.Automation.CompletionResult]::new(`$_, `$_, 'ParameterValue', `$_)
    }
}

Register-ArgumentCompleter -CommandName 'Invoke-Bolt' -ParameterName 'Task' -ScriptBlock `$taskCompleter
Register-ArgumentCompleter -CommandName 'bolt' -ParameterName 'Task' -ScriptBlock `$taskCompleter
"@

    $moduleScript | Out-File -FilePath $moduleScriptPath -Encoding UTF8 -Force
    Write-Host "Created module script: $moduleName.psm1" -ForegroundColor Gray

    Write-Host ""
    Write-Host "✓ Bolt module installed successfully!" -ForegroundColor Green
    Write-Host ""

    if (-not $NoImport) {
        # Import the module automatically
        Write-Host "Importing module..." -ForegroundColor Gray
        try {
            Import-Module $userModulePath -Force
            Write-Host "✓ Module imported successfully!" -ForegroundColor Green
            Write-Host ""
            Write-Host "You can now use 'bolt' command from any directory." -ForegroundColor Yellow
            Write-Host "Examples:" -ForegroundColor Gray
            Write-Host "  bolt build" -ForegroundColor Gray
            Write-Host "  bolt -ListTasks" -ForegroundColor Gray
            Write-Host "  bolt format lint build -Only" -ForegroundColor Gray
        }
        catch {
            Write-Host "⚠ Module installed but import failed. You may need to restart PowerShell." -ForegroundColor Yellow
            Write-Host "To import manually: Import-Module '$userModulePath' -Force" -ForegroundColor Gray
        }
    }
    else {
        Write-Host "Module installation complete (not imported due to -NoImport flag)." -ForegroundColor Yellow
        Write-Host "To use the module, run: Import-Module '$userModulePath' -Force" -ForegroundColor Gray
        Write-Host ""
        Write-Host "Examples (after importing):" -ForegroundColor Gray
        Write-Host "  bolt build" -ForegroundColor Gray
        Write-Host "  bolt -ListTasks" -ForegroundColor Gray
        Write-Host "  bolt format lint build -Only" -ForegroundColor Gray
    }

    Write-Host ""
    Write-Host "The module searches upward from your current directory to find .build/ folders," -ForegroundColor Yellow
    Write-Host "so you can run bolt from any subdirectory within your project!" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Module location: $userModulePath" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "To update the module after modifying bolt.ps1, run: .\New-BoltModule.ps1 -Install" -ForegroundColor DarkGray

    return $true
}

function Invoke-UninstallBoltModule {
    <#
    .SYNOPSIS
        Removes Bolt from all installed module locations
    .DESCRIPTION
        Uninstalls Bolt from the PowerShell module installation. Automatically detects
        and removes all installed versions from default user paths. If removal fails,
        creates a recovery file with manual removal instructions.
    .PARAMETER Force
        Skip confirmation prompt before uninstalling
    #>
    [CmdletBinding()]
    param(
        [switch]$Force
    )

    Write-Host "Bolt Module Uninstallation" -ForegroundColor Cyan
    Write-Host ""

    # Detect all Bolt module installations (current platform only)
    $moduleName = "Bolt"
    $installLocations = @()

    # Build list of potential installation paths based on current platform
    if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6 -or (-not $IsLinux -and -not $IsMacOS)) {
        # Windows: Check Documents\PowerShell\Modules
        $userModulePath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) "PowerShell" "Modules" $moduleName
        try {
            if (Test-Path $userModulePath -ErrorAction Stop) {
                $installLocations += $userModulePath
            }
        }
        catch {
            # Ignore permission errors when checking for module existence
            Write-Verbose "Unable to check path $userModulePath : $($_.Exception.Message)"
        }
    }
    else {
        # Linux/macOS: Check .local/share/powershell/Modules
        $userModulePath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "powershell" "Modules" $moduleName
        try {
            if (Test-Path $userModulePath -ErrorAction Stop) {
                $installLocations += $userModulePath
            }
        }
        catch {
            # Ignore permission errors when checking for module existence
            Write-Verbose "Unable to check path $userModulePath : $($_.Exception.Message)"
        }
    }

    # Check for installed module in PSModulePath
    $modulePaths = $env:PSModulePath -split [System.IO.Path]::PathSeparator
    foreach ($modulePath in $modulePaths) {
        $boltModulePath = Join-Path $modulePath $moduleName
        try {
            if ((Test-Path $boltModulePath -ErrorAction Stop) -and $boltModulePath -notin $installLocations) {
                $installLocations += $boltModulePath
            }
        }
        catch {
            # Ignore permission errors when checking for module existence
            Write-Verbose "Unable to check path $boltModulePath : $($_.Exception.Message)"
        }
    }

    if ($installLocations.Count -eq 0) {
        Write-Host "⚠ Bolt module is not installed in any known location." -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Checked paths:" -ForegroundColor Gray
        if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6 -or (-not $IsLinux -and -not $IsMacOS)) {
            $userModulePath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) "PowerShell" "Modules" $moduleName
            Write-Host "  - $userModulePath" -ForegroundColor Gray
        }
        else {
            $userModulePath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "powershell" "Modules" $moduleName
            Write-Host "  - $userModulePath" -ForegroundColor Gray
        }
        Write-Host ""
        return $false
    }

    # Display installations found
    Write-Host "Found $($installLocations.Count) Bolt installation(s):" -ForegroundColor Yellow
    Write-Host ""
    foreach ($location in $installLocations) {
        Write-Host "  - $location" -ForegroundColor Gray
    }
    Write-Host ""

    # Confirm uninstallation
    if (-not $Force) {
        $response = Read-Host "Uninstall Bolt from all locations? (y/n)"
        if ($response -ne 'y' -and $response -ne 'Y') {
            Write-Host "Uninstallation cancelled." -ForegroundColor Yellow
            return $false
        }
    }

    Write-Host ""
    Write-Host "Uninstalling Bolt..." -ForegroundColor Cyan

    # Track removal status
    $successCount = 0
    $failureLocations = @()

    # Remove module from memory if currently imported
    $boltModule = Get-Module -Name $moduleName -ErrorAction SilentlyContinue
    if ($boltModule) {
        Write-Host "Removing Bolt module from current session..." -ForegroundColor Gray
        Remove-Module -Name $moduleName -Force -ErrorAction SilentlyContinue
    }

    # Remove each installation
    foreach ($location in $installLocations) {
        try {
            # Remove the directory
            Write-Host "Removing: $location" -ForegroundColor Gray
            Remove-Item -Path $location -Recurse -Force -ErrorAction Stop
            Write-Host "  ✓ Successfully removed" -ForegroundColor Green
            $successCount++
        }
        catch {
            Write-Host "  ✗ Failed to remove: $($_.Exception.Message)" -ForegroundColor Red
            $failureLocations += @{
                Path = $location
                Error = $_.Exception.Message
            }
        }
    }

    Write-Host ""

    # Handle results
    if ($failureLocations.Count -eq 0) {
        # Complete success
        Write-Host "✓ Bolt module uninstalled successfully from all locations!" -ForegroundColor Green
        Write-Host ""
        Write-Host "The 'bolt' command will no longer be available." -ForegroundColor Yellow
        Write-Host "You may need to restart PowerShell for changes to take effect." -ForegroundColor Yellow
        Write-Host ""
        return $true
    }
    else {
        # Partial or complete failure - create recovery file
        Write-Host "⚠ Partial uninstallation failure - cleaning up what we can" -ForegroundColor Yellow
        Write-Host ""

        # Create recovery instruction file
        $recoveryPath = Join-Path $env:TEMP "Bolt-Uninstall-Manual.txt"
        $recoveryContent = @"
BOLT UNINSTALLATION - MANUAL CLEANUP REQUIRED
==============================================

Automatic uninstallation failed for the following locations.
Please remove them manually:

"@

        foreach ($failure in $failureLocations) {
            $recoveryContent += "Location: $($failure.Path)$([Environment]::NewLine)"
            $recoveryContent += "Error: $($failure.Error)$([Environment]::NewLine)"
            $recoveryContent += [Environment]::NewLine
            $recoveryContent += "To remove manually:$([Environment]::NewLine)"
            $recoveryContent += "  - Use your file manager to navigate to: $(Split-Path $failure.Path)$([Environment]::NewLine)"
            $recoveryContent += "  - Delete the 'Bolt' folder at that location.$([Environment]::NewLine)"
            $recoveryContent += [Environment]::NewLine
        }

        $recoveryContent += "Locations successfully removed: $successCount$([Environment]::NewLine)"
        $recoveryContent += [Environment]::NewLine
        $recoveryContent += "After removing the above locations manually, you may need to:$([Environment]::NewLine)"
        $recoveryContent += "  - Restart PowerShell$([Environment]::NewLine)"
        $recoveryContent += "  - Clear the module cache by running:$([Environment]::NewLine)"
        $recoveryContent += "    Remove-Item -Path (Join-Path `$env:TEMP 'PowerShellModuleCache') -Force -Recurse$([Environment]::NewLine)"
        $recoveryContent += [Environment]::NewLine
        $recoveryContent += "For more help, visit: https://github.com/motowilliams/bolt$([Environment]::NewLine)"

        try {
            $recoveryContent | Out-File -FilePath $recoveryPath -Encoding UTF8 -Force
            Write-Host "Recovery instructions saved to:" -ForegroundColor Yellow
            Write-Host "  $recoveryPath" -ForegroundColor Gray
            Write-Host ""
            Write-Host "Please follow the manual cleanup instructions in that file." -ForegroundColor Yellow
        }
        catch {
            Write-Host "Could not create recovery file: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host ""
            Write-Host "Failed locations:" -ForegroundColor Yellow
            foreach ($failure in $failureLocations) {
                Write-Host "  - $($failure.Path)" -ForegroundColor Gray
                Write-Host "    Error: $($failure.Error)" -ForegroundColor Gray
            }
        }

        Write-Host ""
        return $false
    }
}

# Main script execution
switch ($PSCmdlet.ParameterSetName) {
    'Install' {
        $result = Install-BoltModule -ModuleOutputPath $ModuleOutputPath -NoImport:$NoImport
        exit $(if ($result) { 0 } else { 1 })
    }
    'Uninstall' {
        $result = Invoke-UninstallBoltModule -Force:$Force
        exit $(if ($result) { 0 } else { 1 })
    }
}

exit 0
