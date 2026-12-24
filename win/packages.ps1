# Compatible with Windows PowerShell 5.1 and PowerShell 7.
[CmdletBinding()]
param(
    [ValidateSet('Apply', 'Status')]
    [string]$Action = 'Status',
    [switch]$DryRun,
    [switch]$BootstrapMise
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

<#
    .SYNOPSIS
    Runs a script block with process environment variables and restores them, even if it fails.
#>
function Invoke-WithEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Environment,

        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock
    )

    $previous = @{}
    try {
        foreach ($name in $Environment.Keys) {
            $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
            [Environment]::SetEnvironmentVariable($name, $Environment[$name], 'Process')
        }
        & $ScriptBlock
    }
    finally {
        foreach ($name in $previous.Keys) {
            if ($null -eq $previous[$name]) {
                # PowerShell passes $null as '', which .NET 9 and later would set.
                Remove-Item -LiteralPath "Env:\$name" -ErrorAction SilentlyContinue
            }
            else {
                [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
            }
        }
    }
}

<#
    .SYNOPSIS
    Installs mise with its official script and removes the WinGet package.

    .NOTES
    WinGet lags behind mise releases and disables `mise self-update`. The script
    checks the release's SHA256 and adds ~\.local\bin to the user Path.
    ref: https://mise.jdx.dev/installing-mise.html#windows-script
#>
function Install-Mise {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The mise config whose `min_version` is installed.
        [string]$Config
    )

    $directory = Join-Path $HOME '.local\bin'
    $binary = Join-Path $directory 'mise.exe'
    $version = $null
    if ((Test-Path -LiteralPath $binary) -and (Test-Path -LiteralPath (Join-Path $directory 'mise-shim.exe'))) {
        # `mise self-update` owns the version of an existing binary. The script
        # skips the download then, but still repairs the user Path. An incomplete
        # installation gets the version below instead.
        $version = "$(& $binary --version)".Split(' ')[0]
    }
    if (-not $version) {
        $line = Select-String -LiteralPath $Config -Pattern '^min_version = "(.+)"$'
        if ($null -eq $line) {
            throw "min_version is missing: $Config"
        }
        $version = $line.Matches[0].Groups[1].Value
    }
    Invoke-WithEnvironment -Environment @{
        MISE_VERSION = $version
        MISE_INSTALL_PATH = $binary
        MISE_INSTALL_HELP = '0'
        # Windows PowerShell 5.1 turns this warning on stderr into an exception
        # in the script, which would then download the same version again.
        MISE_DISABLE_UPDATE_WARNING = '1'
    } -ScriptBlock ([scriptblock]::Create((Invoke-RestMethod -Uri 'https://mise.run/powershell')))
    # Come before the WinGet package, which is still on PATH when it is migrated.
    $env:PATH = "$directory;$env:PATH"
    & $binary --version
    if ($LASTEXITCODE -ne 0) {
        throw "The installed mise does not run (exit $LASTEXITCODE): $binary"
    }

    # Remove the package that this repository installed before, so that only one
    # mise is on PATH. Its tools and cache are elsewhere and stay.
    & winget.exe uninstall --id jdx.mise --exact --source winget --silent `
        --accept-source-agreements --disable-interactivity
    # APPINSTALLER_CLI_ERROR_NO_APPLICATIONS_FOUND: nothing to migrate.
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335212) {
        throw "Removing the WinGet mise package failed (exit $LASTEXITCODE). Close programs that use mise and rerun."
    }
}

function Invoke-WindowsPackage {
    [CmdletBinding()]
    param(
        [ValidateSet('Apply', 'Status')]
        [string]$Action,
        [switch]$DryRun,
        [switch]$BootstrapMise
    )

    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        throw 'Run this script in native Windows PowerShell, not WSL.'
    }
    if ($BootstrapMise -and ($Action -ne 'Apply' -or $DryRun)) {
        throw '-BootstrapMise is only allowed with Apply without -DryRun.'
    }
    if ($DryRun -and $Action -eq 'Status') {
        throw 'Status is already read-only; omit -DryRun.'
    }
    if (-not (Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        throw 'winget.exe is required. Install/update App Installer, then reopen PowerShell.'
    }

    $config = Join-Path $PSScriptRoot 'mise.toml'
    if (-not (Test-Path -LiteralPath $config -PathType Leaf)) {
        throw "Windows package configuration is missing: $config"
    }
    if ($BootstrapMise) {
        Install-Mise -Config $config
    }
    if (-not (Get-Command mise.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        # The user Path may have changed since this shell started.
        $env:PATH += ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine') +
        ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
    }
    if (-not (Get-Command mise.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        throw 'Native mise.exe is required. See win/README.md for the bootstrap command.'
    }

    # Load only this directory's config: it replaces the global and system
    # configs, and a unique project filename skips the Unix parent config.
    # Restore all process settings even if mise fails; do not persist any of them.
    $miseArgs = @('--no-hooks', '--no-env', 'bootstrap', 'packages', $Action.ToLowerInvariant())
    if ($Action -eq 'Apply') {
        $miseArgs += @('--manager', 'winget', '--yes')
    }
    if ($DryRun) {
        $miseArgs += '--dry-run'
    }
    Write-Information "Windows packages: $Action (config: $config)."
    Invoke-WithEnvironment -Environment @{
        MISE_GLOBAL_CONFIG_FILE = $config
        MISE_SYSTEM_CONFIG_FILE = $config
        MISE_OVERRIDE_CONFIG_FILENAMES = "dotfiles-$([guid]::NewGuid()).toml"
        MISE_OVERRIDE_TOOL_VERSIONS_FILENAMES = 'none'
        MISE_AUTO_ENV = '0'
        MISE_ENV = 'windows-packages'
        MISE_AUTO_UPDATE = '0'
        MISE_NO_CONFIG = '0'
    } -ScriptBlock { & mise.exe @miseArgs }
    if ($LASTEXITCODE -ne 0) {
        throw "mise packages $Action failed (exit $LASTEXITCODE). See win/README.md."
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    Invoke-WindowsPackage -Action $Action -DryRun:$DryRun -BootstrapMise:$BootstrapMise
}
