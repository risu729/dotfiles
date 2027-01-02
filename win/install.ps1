# This script must be compatible with PowerShell 5.1 because it is installed by default.
# ref: https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_windows_powershell_5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

<#
    .SYNOPSIS
    Tests if the current Windows version meets the specified minimum build and display version requirements.

    .NOTES
    Throws exceptions on validation failure or inability to retrieve system information.
#>
function Test-MinimumWindowsVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The minimum required Windows build number (e.g., 26100).
        [int]$MinimumBuild,

        [Parameter(Mandatory = $true)]
        # The required Windows DisplayVersion string in NNHN format (e.g., "24H2").
        [string]$RequiredDisplayVersionString
    )

    # Check if running on Windows.
    # The $IsWindows automatic variable might not exist in older PowerShell versions.
    # ref: https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_automatic_variables#iswindows
    # ref: https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_automatic_variables?view=powershell-5.1
    # If $IsWindows doesn't exist, we assume it's Windows.
    if ((Test-Path Variable:\IsWindows) -and ($IsWindows -eq $false)) {
        throw 'This script can only run on Windows.'
    }

    # Derive the numeric version from the required display version string (NNHN format expected)
    if ($RequiredDisplayVersionString -match '^(\d{2})H(\d)$') {
        $requiredVerNum = [int]("$($matches[1])0$($matches[2])")
    }
    else {
        throw (
            'Internal script error: Required DisplayVersion string format ' +
            "'$($RequiredDisplayVersionString)' is invalid. Expected NNHN format."
        )
    }

    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $version = [System.Version]$os.Version
    }
    catch {
        throw 'Could not retrieve operating system version information.'
    }

    # Check for Windows 10 Major version (which Windows 11 uses) and minimum build
    if ($version.Major -ne 10 -or $version.Build -lt $MinimumBuild) {
        throw (
            "This script requires Windows 11 $($RequiredDisplayVersionString) or later (Build $($MinimumBuild)+). " +
            "Detected: $($os.Caption) $($version.ToString())"
        )
    }

    # Further validation using DisplayVersion from registry
    try {
        $displayVersion = Get-ItemPropertyValue `
            -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' `
            -Name 'DisplayVersion' `
            -ErrorAction Stop
    }
    catch {
        throw 'DisplayVersion not found in registry or could not be read. Cannot confirm Windows version details.'
    }

    # Validate DisplayVersion format and check against minimum required numeric version
    if ($displayVersion -match '^(\d{2})H(\d)$') {
        # Convert "NNHN" to NN0N for numeric comparison
        $verNum = [int]("$($matches[1])0$($matches[2])")
        if ($verNum -lt $requiredVerNum) {
            throw "DisplayVersion '$displayVersion' is less than required '$($RequiredDisplayVersionString)'."
        }
    }
    else {
        throw "DisplayVersion format '$displayVersion' is invalid. Expected format like '$($RequiredDisplayVersionString)'."
    }

    Write-Information (
        "Detected Windows version (DisplayVersion '$($displayVersion)', Build $($version.Build)) " +
        "meets minimum requirements ($($RequiredDisplayVersionString) / Build $($MinimumBuild)+)."
    )
}

<#
    .SYNOPSIS
    Builds the URL of an installer script served by the Worker.

    .OUTPUTS
    System.String
#>
function Get-InstallerUrl {
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The origin that served this script (e.g., "https://dot.risunosu.com").
        [string]$ScriptOrigin,

        [Parameter(Mandatory = $true)]
        [ValidateSet('win', 'wsl')]
        # The installer to request.
        [string]$Installer,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        # The Git reference (branch or tag) to use for the setup script.
        [string]$GitRef
    )

    $query = @()
    if ($Installer -eq 'wsl') {
        # Windows is only set up on my own machines, so WSL gets the personal profile.
        $query += 'profile=personal'
    }
    if ($GitRef -ne '') {
        $query += "ref=$([uri]::EscapeDataString($GitRef))"
    }

    $url = [System.UriBuilder]::new($ScriptOrigin)
    $url.Path = "/$Installer"
    $url.Query = $query -join '&'
    # ToString() would include the default port.
    return $url.Uri.AbsoluteUri
}

<#
    .SYNOPSIS
    Checks if the script is running with elevated privileges (Administrator).
    If not, it restarts the script with elevated privileges.
    If already elevated, it continues execution.
#>
function Invoke-ElevatedScript {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The base URL for the setup script.
        [string]$ScriptOrigin,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        # The Git reference (branch or tag) to use for the setup script.
        [string]$GitRef
    )

    $isAdmin = (
        [Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
    if ($isAdmin) {
        return
    }

    Write-Warning 'Administrator privileges required. Restarting script with administrator privileges...'

    $url = Get-InstallerUrl -ScriptOrigin $ScriptOrigin -Installer win -GitRef $GitRef
    # Wait for the user to press Enter before closing the elevated PowerShell window
    $command = (
        "try { Invoke-RestMethod '$url' | Invoke-Expression } " +
        "catch { `$PSItem } " +
        "finally { Read-Host -Prompt 'Press Enter to exit' }"
    )
    Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -Command `"$command`""

    # Exit the current non-elevated process
    exit
}

<#
    .SYNOPSIS
    Runs an executable with an argument array and throws on a nonzero exit code.
#>
function Invoke-ExternalCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [Parameter(Mandatory = $false)]
        [string[]]$ArgumentList = @()
    )

    & $FilePath @ArgumentList
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "Command failed with exit code ${exitCode}: $FilePath $($ArgumentList -join ' ')"
    }
}

<#
    .SYNOPSIS
    Runs an executable in WSL without shell parsing and returns the output.
#>
function Invoke-WSLExecutable {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        # The absolute path of the executable in WSL.
        [string]$FilePath,

        [Parameter(Mandatory = $false)]
        # Arguments passed directly to the executable.
        [string[]]$ArgumentList = @(),

        [Parameter(Mandatory = $false)]
        # If true, the executable is run as root. If false, it is run as the default user.
        [switch]$Root
    )

    $wslArgs = @()

    if ($Root) {
        $wslArgs += '--user'
        $wslArgs += 'root'
    }

    # Without this, WSL starts in the current Windows directory, and mise fails
    # when that directory or one above it has an untrusted mise config. Do not
    # pass `~`: recent PowerShell 7 versions replace it with the Windows home.
    $wslArgs += '--cd'
    $wslArgs += '/'
    $wslArgs += '--exec'
    $wslArgs += $FilePath
    $wslArgs += $ArgumentList

    Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList $wslArgs
}

<#
    .SYNOPSIS
    Runs a command in WSL and returns the output.

    .NOTES
    The command is executed with /usr/bin/env bash -c.
#>
function Invoke-WSLCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        # The command string to execute in WSL. This string will be passed to bash -c
        [string]$Command,

        [Parameter(Mandatory = $false)]
        # If true, the command is executed as root. If false, the command is executed as the default user.
        [switch]$Root,

        [Parameter(Mandatory = $false)]
        # If true, the command is executed in interactive mode.
        [switch]$Interactive
    )

    $argumentList = @('bash')

    if ($Interactive) {
        $argumentList += '-i'
    }

    $argumentList += '-c'
    $argumentList += $Command

    Invoke-WSLExecutable -FilePath '/usr/bin/env' -ArgumentList $argumentList -Root:$Root
}

<#
    .SYNOPSIS
    Checks if a specific WSL distribution is installed.

    .OUTPUTS
    System.Boolean
    Returns $true if the specified distribution is found.
    Returns $false if the distribution is not found, or if the 'wsl --list --verbose' command fails.

    .NOTES
    The function parses the output of 'wsl --list --verbose'.
    It uses a regular expression to extract the distribution name from each line.
    The comparison is case-sensitive, as WSL distribution names are generally case-sensitive.
#>
function Test-WslDistributionInstalled {
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The name of the WSL distribution to check for (e.g., "Ubuntu-24.04"). This parameter is mandatory.
        [string]$Name
    )

    try {
        $wslOutputLines = Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--list', '--verbose')
    }
    catch {
        return $false
    }

    # - ^\s*: Matches the beginning of the line with optional leading whitespace
    # - (?:\*\s*)?: An optional non-capturing group for an asterisk (default marker) followed by whitespace
    # - (?<DistroName>\S+): Named capture group "DistroName" for one or more non-whitespace characters
    $regex = '^\s*(?:\*\s*)?(?<DistroName>\S+)'

    # Skip the header line and process the rest
    foreach ($line in ($wslOutputLines | Select-Object -Skip 1)) {
        # line might include NULL char so remove it
        $cleanedLine = $line.Replace("`0", '').Trim()
        if ($cleanedLine -match $regex) {
            $foundName = $Matches.DistroName
            if ($foundName -eq $Name) {
                return $true
            }
        }
    }

    return $false
}

<#
    .SYNOPSIS
    Creates a new user with a locked password in the WSL distribution.
#>
function New-WslUser {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'No confirmation needed for this script'
    )]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The name of the WSL distribution to create the user in.
        [string]$Distribution,

        [Parameter(Mandatory = $true)]
        # The username for the new WSL user.
        [string]$Username
    )

    # No need to check the duplicate username because useradd will fail if it exists
    # Omitting --password leaves password authentication locked.
    Invoke-WSLExecutable `
        -Root `
        -FilePath '/usr/sbin/useradd' `
        -ArgumentList @('--create-home', '--', $Username)
    Invoke-WSLExecutable `
        -Root `
        -FilePath '/usr/sbin/usermod' `
        -ArgumentList @('--append', '--groups', 'sudo', '--', $Username)

    # The WSL setup script needs sudo before mise can persist the sudoers policy.
    $sudoersPath = '/etc/sudoers.d/01-users-nopasswd'
    Invoke-WSLExecutable -Root -FilePath '/usr/bin/mkdir' -ArgumentList @('--parents', '/etc/sudoers.d')
    Invoke-WSLCommand -Root -Command (
        "printf '%s\n' 'ALL ALL=(ALL:ALL) NOPASSWD: ALL' > $sudoersPath && " +
        "chmod 0440 $sudoersPath"
    )

    Write-Information (
        "User '$Username' created with a locked password in WSL distribution '$Distribution'."
    )
}

<#
    .SYNOPSIS
    Installs WSL and the Windows components it needs.
#>
function Install-Wsl {
    [CmdletBinding()]
    param()

    Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--install', '--no-distribution')
}

<#
    .SYNOPSIS
    Tests if Windows must restart before WSL can run a distribution.

    .NOTES
    `wsl --install` exits with 0 whether or not a restart is needed, and only its
    localized output tells. Like WSL itself, check the services that the Virtual
    Machine Platform registers during the restart and the state of the component,
    which is EnablePending until then.
    ref: https://github.com/microsoft/WSL/blob/0629695/src/windows/common/wslutil.cpp#L1474-L1493
#>
function Test-WslRestartRequired {
    [OutputType([bool])]
    [CmdletBinding()]
    param()

    foreach ($name in @('HNS', 'vmcompute', 'vfpext')) {
        if ($null -eq (Get-Service -Name $name -ErrorAction SilentlyContinue)) {
            return $true
        }
    }
    $feature = Get-WindowsOptionalFeature -Online -FeatureName 'VirtualMachinePlatform'
    return "$($feature.State)" -ne 'Enabled'
}

<#
    .SYNOPSIS
    Restarts Windows after confirmation and continues the installer at the next sign-in.
#>
function Request-InstallerRestart {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The origin that served this script.
        [string]$ScriptOrigin,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        # The Git reference (branch or tag) to install.
        [string]$GitRef
    )

    $url = Get-InstallerUrl -ScriptOrigin $ScriptOrigin -Installer win -GitRef $GitRef
    # Windows removes the value and then runs the command once, without elevation;
    # the script elevates itself again. The network may not be up yet after the
    # sign-in, so retry the download. Keep the window open to show a failure, such
    # as a declined elevation. The command must not exceed 260 characters.
    # ref: https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
    if (-not (Test-Path -Path $key)) {
        $null = New-Item -Path $key
    }
    $command = "do{try{`$s=irm '$url'}catch{`$_;sleep 5}}until(`$s);iex `$s"
    Set-ItemProperty -Path $key -Name 'dotfiles' -Value "powershell -NoExit -NoProfile -Command `"$command`""

    Write-Warning 'WSL needs a Windows restart. The installer continues after you sign in again.'
    $null = Read-Host -Prompt 'Save your work, then press Enter to restart now (Ctrl+C to restart later)'
    Restart-Computer
}

<#
    .SYNOPSIS
    Updates WSL and makes WSL 2 the default.
#>
function Update-Wsl {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'No confirmation needed for this script'
    )]
    [CmdletBinding()]
    param()

    Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--set-default-version', '2')
    Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--update', '--pre-release')
}

<#
    .SYNOPSIS
    Sets up the WSL distribution.
#>
function Install-WslDistribution {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        # The name of the WSL distribution to install (e.g., "Ubuntu-24.04").
        [string]$Distribution,

        [Parameter(Mandatory = $true)]
        # The username for the new WSL user.
        [string]$Username
    )

    $isDistributionInstalled = Test-WslDistributionInstalled -Name $Distribution

    if ($isDistributionInstalled) {
        Write-Information "WSL distribution '$Distribution' is already installed."
    }
    else {
        # Use no-launch not to require Ctrl+D afterwards
        Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--install', '--distribution', $Distribution, '--no-launch')
    }

    Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--set-default', $Distribution)

    if (-not $isDistributionInstalled) {
        # no-launch skips user creation, so we need to create it manually
        # ref: https://github.com/microsoft/WSL/issues/10386
        New-WslUser -Distribution $Distribution -Username $Username
        # Set the default user to the created user
        Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--manage', $Distribution, '--set-default-user', $Username)
    }
}

<#
    .SYNOPSIS
    Runs a setup script in WSL.
#>
function Invoke-WslSetupScript {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The base URL for the setup script to be executed in WSL.
        [string]$ScriptOrigin,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        # The Git reference (branch or tag) to use for the setup script.
        [string]$GitRef
    )

    $url = Get-InstallerUrl -ScriptOrigin $ScriptOrigin -Installer wsl -GitRef $GitRef
    # Quote the URL because an unquoted `&` would end the curl command in bash.
    Invoke-WSLCommand -Command "bash <(curl -fsSL '$url')"
}

<#
    .SYNOPSIS
    Applies Windows packages with native mise and the built-in WinGet manager.

    .NOTES
    Requires access to the WSL filesystem via \\wsl.localhost.
#>
function Install-WindowsPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The path to the dotfiles repository on the WSL filesystem starting with `\\wsl.localhost`.
        [string]$DotfilesPath
    )

    & "$DotfilesPath\win\packages.ps1" -Action Apply -BootstrapMise
    Write-Information 'Windows packages applied successfully.'

    # Remove the generated shortcuts from the desktop
    Remove-Item -Path "$([Environment]::GetFolderPath('Desktop'))\*.lnk" -Force -ErrorAction SilentlyContinue
    # Some apps create shortcuts in the public desktop
    Remove-Item -Path "$env:PUBLIC\Desktop\*.lnk" -Force -ErrorAction SilentlyContinue
}

<#
    .SYNOPSIS
    Configures the PowerToys settings backup directory to a WSL path.

    .NOTES
    Requires access to the WSL filesystem via \\wsl.localhost.
    This function only sets the registry key for PowerToys settings backup directory.
    It does not restore the settings from the backup.
#>
function Set-PowerToysBackupDirectory {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'No confirmation needed for this script'
    )]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The path to the dotfiles repository on the WSL filesystem starting with `\\wsl.localhost`.
        [string]$DotfilesPath
    )
    $powertoys_backup_dir = "$DotfilesPath\win\powertoys"
    # Use -Force in case the key/value doesn't exist
    # ref: https://github.com/microsoft/PowerToys/blob/75121ca7f3491f769423ba2c141934d6b5402de8/src/settings-ui/Settings.UI.Library/SettingsBackupAndRestoreUtils.cs#L392
    Set-ItemProperty `
        -Path HKCU:Software\Microsoft\PowerToys `
        -Name SettingsBackupAndRestoreDir `
        -Value "$powertoys_backup_dir" `
        -Force

    # Delete existing PowerToys backup directory in Documents
    Remove-Item `
        -Path "$([Environment]::GetFolderPath('MyDocuments'))\PowerToys" `
        -Recurse `
        -Force `
        -ErrorAction SilentlyContinue
    Write-Information 'PowerToys settings backup directory configured.'
}

<#
    .SYNOPSIS
    Applies the PowerToys settings of this repository without administrator rights.

    .NOTES
    Requires access to the WSL filesystem via \\wsl.localhost.
    PowerToys refuses Keyboard Manager remappings from an elevated process, and
    only a scheduled task can leave the elevation of this script.
#>
function Invoke-PowerToysSetup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The path to the dotfiles repository on the WSL filesystem starting with `\\wsl.localhost`.
        [string]$DotfilesPath
    )

    # The task reads local copies: it does not need WSL then.
    $directory = Join-Path ([System.IO.Path]::GetTempPath()) "dotfiles-powertoys-$([guid]::NewGuid())"
    $null = New-Item -ItemType Directory -Path $directory
    try {
        foreach ($name in @('powertoys.ps1', 'powertoys.json')) {
            Copy-Item -LiteralPath "$DotfilesPath\win\$name" -Destination $directory
        }
        Invoke-UnelevatedScript -Path (Join-Path $directory 'powertoys.ps1')
    }
    finally {
        # A leftover copy must not hide why the script failed.
        Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Information 'PowerToys settings applied successfully.'
}

<#
    .SYNOPSIS
    Runs a local PowerShell script as the current user without administrator rights.

    .NOTES
    Writes the output of the script next to it, and throws when the script fails.
#>
function Invoke-UnelevatedScript {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The path to the script on a local drive.
        [string]$Path,

        [Parameter(Mandatory = $false)]
        [int]$TimeoutSeconds = 300
    )

    $log = "$Path.log"
    # cmd also records the error that ends the script.
    $command = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Path`" > `"$log`" 2>&1"
    $task = @{
        TaskName = "dotfiles-$([guid]::NewGuid())"
        Action = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/d /c `"$command`""
        Principal = New-ScheduledTaskPrincipal `
            -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) `
            -LogonType Interactive `
            -RunLevel Limited
        # By default, tasks wait for AC power. Their low priority would also pass
        # on to every application that the script starts.
        Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -Priority 4
    }
    $null = Register-ScheduledTask @task
    try {
        Start-ScheduledTask -TaskName $task.TaskName
        $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
        # SCHED_S_TASK_RUNNING, SCHED_S_TASK_HAS_NOT_RUN and SCHED_S_TASK_QUEUED
        $pending = @(0x41301, 0x41303, 0x41325)
        do {
            if ([DateTime]::UtcNow -gt $deadline) {
                Stop-ScheduledTask -TaskName $task.TaskName
                throw "The script did not finish within $TimeoutSeconds seconds: $Path"
            }
            Start-Sleep -Milliseconds 500
            $result = (Get-ScheduledTaskInfo -TaskName $task.TaskName).LastTaskResult
        } while ($pending -contains $result)
    }
    finally {
        Unregister-ScheduledTask -TaskName $task.TaskName -Confirm:$false
    }

    $output = ''
    if (Test-Path -LiteralPath $log) {
        $output = Get-Content -LiteralPath $log -Raw
    }
    if ($result -ne 0) {
        throw "The script failed (exit $result): $Path`n$output"
    }
    Write-Information "$output"
}

<#
    .SYNOPSIS
    Sets the WSLENV environment variable to share environment variables between Windows and WSL.
#>
function Set-WSLENV {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'No confirmation needed for this script'
    )]
    [CmdletBinding()]
    param()

    # Set WSLENV to share PATHEXT between Windows and WSL
    # ref: https://learn.microsoft.com/en-us/windows/wsl/filesystems#share-environment-variables-between-windows-and-wsl-with-wslenv
    [System.Environment]::SetEnvironmentVariable('WSLENV', 'PATHEXT', [System.EnvironmentVariableTarget]::User)
}

<#
    .SYNOPSIS
    Runs a git setup script in WSL.

    .NOTES
    Requires a browser in Windows to be installed.
#>
function Invoke-GitSetupInWsl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The name of the dotfiles repository to set up in WSL.
        [string]$RepoName
    )

    Invoke-WSLCommand -Interactive -Command "`$HOME/.ghr/github.com/$RepoName/unix/setup-git.ts"
}

<#
    .SYNOPSIS
    Sets up Windows and WSL. Every step must succeed before the next one starts.
#>
function Invoke-Installer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The origin that served this script.
        [string]$ScriptOrigin,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        # The Git reference (branch or tag) to install.
        [string]$GitRef,

        [Parameter(Mandatory = $true)]
        # The name of the dotfiles repository.
        [string]$RepoName,

        [Parameter(Mandatory = $true)]
        # The name of the WSL distribution to install.
        [string]$Distribution,

        [Parameter(Mandatory = $true)]
        # The username for the new WSL user.
        [string]$Username
    )

    Test-MinimumWindowsVersion -MinimumBuild 26100 -RequiredDisplayVersionString '24H2'

    Invoke-ElevatedScript -ScriptOrigin $ScriptOrigin -GitRef $GitRef

    Install-Wsl

    if (Test-WslRestartRequired) {
        Request-InstallerRestart -ScriptOrigin $ScriptOrigin -GitRef $GitRef
        return
    }

    Update-Wsl

    Install-WslDistribution -Distribution $Distribution -Username $Username

    Invoke-WslSetupScript -ScriptOrigin $ScriptOrigin -GitRef $GitRef

    $dotfilesPath = Invoke-WSLCommand -Command "eval `$(~/.local/bin/mise env --shell bash); wslpath -w `$(ghr path $RepoName)"

    Install-WindowsPackage -DotfilesPath $dotfilesPath

    Set-PowerToysBackupDirectory -DotfilesPath $dotfilesPath

    Invoke-PowerToysSetup -DotfilesPath $dotfilesPath

    Set-WSLENV

    # Requires a browser in Windows to be installed, so run in the end
    Invoke-GitSetupInWsl -RepoName $RepoName
}

# ===== Main Script Execution =====

# must be edited by the worker to use the same script as requested by the user
$scriptOrigin = ''
# might be edited by the worker to use a specific ref
$gitRef = ''

# Tests load the functions above from the AST. Do not guard this call with the
# invocation name, which differs when `Invoke-Expression` runs the served script.
Invoke-Installer `
    -ScriptOrigin $scriptOrigin `
    -GitRef $gitRef `
    -RepoName 'risu729/dotfiles' `
    -Distribution 'Ubuntu-26.04' `
    -Username $env:USERNAME
