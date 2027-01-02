<#
    .SYNOPSIS
    Applies the PowerToys settings of powertoys.json.

    .NOTES
    Written for Windows PowerShell 5.1, which every machine has. Run it without
    administrator rights: PowerToys refuses Keyboard Manager remappings from an
    elevated process, and PowerToys itself must not start elevated.
    README.md explains the format of powertoys.json.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

<#
    .SYNOPSIS
    Finds the directory where PowerToys is installed, for this user or for all users.

    .OUTPUTS
    System.String
#>
function Get-PowerToysDirectory {
    [OutputType([string])]
    [CmdletBinding()]
    param()

    foreach ($parent in @($env:LOCALAPPDATA, $env:ProgramFiles)) {
        $directory = Join-Path $parent 'PowerToys'
        if (Test-Path -LiteralPath (Join-Path $directory 'PowerToys.DSC.exe')) {
            return $directory
        }
    }
    throw 'PowerToys is not installed. Install the applications of win/mise.toml first.'
}

<#
    .SYNOPSIS
    Runs a script block while PowerToys is closed, then starts PowerToys.

    .NOTES
    A running PowerToys saves the settings that it holds in memory over the files.
    It also exits at the start when its instance mutex exists, so keep that mutex
    to stop one that restarts itself, as it does after its installation.
    ref: https://github.com/microsoft/PowerToys/blob/v0.103.3622/src/common/utils/appMutex.h
#>
function Invoke-WhilePowerToysIsClosed {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The directory where PowerToys is installed.
        [string]$Directory,

        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock
    )

    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    while ($true) {
        # Path is empty for the processes of other users and for elevated ones.
        Get-Process |
            Where-Object { "$($_.Path)".StartsWith("$Directory\", [StringComparison]::OrdinalIgnoreCase) } |
            Stop-Process -Force -ErrorAction SilentlyContinue
        $created = $false
        try {
            $mutex = New-Object -TypeName System.Threading.Mutex -ArgumentList @(
                $true, 'Local\PowerToys_Runner_MSI_InstanceMutex', ([ref]$created)
            )
            if ($created) {
                break
            }
            $mutex.Dispose()
        }
        catch {
            # The mutex of an elevated PowerToys denies access.
            if ($_.Exception.GetBaseException() -isnot [UnauthorizedAccessException]) {
                throw
            }
        }
        if ([DateTime]::UtcNow -gt $deadline) {
            throw 'PowerToys is still running. If it runs as administrator, exit it from its tray icon.'
        }
        Start-Sleep -Milliseconds 500
    }
    try {
        & $ScriptBlock
    }
    finally {
        $mutex.Dispose()
        Start-Process -FilePath (Join-Path $Directory 'PowerToys.exe')
    }
}

<#
    .SYNOPSIS
    Replaces the state of one module with PowerToys.DSC.exe.

    .NOTES
    Every value that the state leaves out returns to the default of PowerToys.
    ref: https://github.com/microsoft/PowerToys/blob/v0.103.3622/doc/dsc/overview.md
#>
function Invoke-PowerToysDsc {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The directory where PowerToys is installed.
        [string]$Directory,

        [Parameter(Mandatory = $true)]
        [ValidateSet('settings', 'profile')]
        [string]$Resource,

        [Parameter(Mandatory = $true)]
        [string]$Module,

        [Parameter(Mandatory = $true)]
        # The object that the resource expects under its own name.
        [object]$State
    )

    $json = ConvertTo-Json -InputObject @{ $Resource = $State } -Depth 10 -Compress
    # Windows PowerShell 5.1 does not escape the quotes of native arguments, so
    # build the command line here.
    $escaped = $json -replace '(\\*)"', '$1$1\"'
    $startInfo = New-Object -TypeName System.Diagnostics.ProcessStartInfo -Property @{
        FileName = Join-Path $Directory 'PowerToys.DSC.exe'
        Arguments = "set --resource $Resource --module $Module --input `"$escaped`""
        UseShellExecute = $false
        RedirectStandardOutput = $true
        RedirectStandardError = $true
    }
    $process = [System.Diagnostics.Process]::Start($startInfo)
    $standardError = $process.StandardError.ReadToEndAsync()
    $standardOutput = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) {
        throw (
            "PowerToys rejected the $Resource of $Module (exit $($process.ExitCode)): " +
            "$($standardError.Result)$standardOutput"
        )
    }
    Write-Information "PowerToys: applied the $Resource of $Module."
}

<#
    .SYNOPSIS
    Writes every setting of powertoys.json. PowerToys must not be running.
#>
function Write-PowerToysSetting {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The directory where PowerToys is installed.
        [string]$Directory,

        [Parameter(Mandatory = $true)]
        # The content of powertoys.json.
        [object]$Configuration
    )

    foreach ($module in $Configuration.settings.PSObject.Properties) {
        Invoke-PowerToysDsc -Directory $Directory -Resource settings -Module $module.Name -State $module.Value
    }
    Invoke-PowerToysDsc -Directory $Directory -Resource profile -Module KeyboardManager -State $Configuration.profile

    foreach ($file in $Configuration.files.PSObject.Properties) {
        $path = Join-Path $env:LOCALAPPDATA "Microsoft\PowerToys\$($file.Name)"
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
        # Set-Content of Windows PowerShell 5.1 would add a byte order mark.
        [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $file.Value -Depth 10))
        Write-Information "PowerToys: wrote $($file.Name)."
    }
}

<#
    .SYNOPSIS
    Applies powertoys.json to the PowerToys of the current user and restarts PowerToys.
#>
function Invoke-PowerToysSetup {
    [CmdletBinding()]
    param()

    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run this script without administrator rights.'
    }

    $configuration = ConvertFrom-Json -InputObject (
        Get-Content -LiteralPath (Join-Path $PSScriptRoot 'powertoys.json') -Raw -Encoding UTF8
    )
    $directory = Get-PowerToysDirectory
    Invoke-WhilePowerToysIsClosed -Directory $directory -ScriptBlock {
        Write-PowerToysSetting -Directory $directory -Configuration $configuration
    }
    Write-Information 'PowerToys settings applied.'
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-PowerToysSetup
}
