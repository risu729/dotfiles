<#
    .SYNOPSIS
    Runs the Windows installer with a real WSL distribution, twice.

    .NOTES
    Only for a disposable GitHub-hosted runner: it installs a WSL distribution
    and changes the registry. The served installers come from the pushed commit,
    while the functions below come from this checkout.

    Not covered, because the runner cannot do it: enabling the Windows features
    and restarting (WSL is already set up there), the Windows applications, and
    the interactive Git setup.
#>
param(
    [Parameter(Mandatory = $true)]
    # The pushed commit to install.
    [string]$GitRef
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

if ($env:GITHUB_ACTIONS -ne 'true') {
    throw 'This test changes the machine. Run it only on a disposable GitHub-hosted runner.'
}

$tokens = $null
$parseErrors = $null
$tree = [System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot '../win/install.ps1'), [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -ne 0) {
    throw 'Windows installer did not parse.'
}
# Load every function, but not the call at the end of the script.
$definitions = $tree.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
    }, $false)
foreach ($definition in $definitions) {
    . ([scriptblock]::Create($definition.Extent.Text))
}

$visitedPaths = [System.Collections.Generic.List[string]]::new()

# tests/windows-winget-smoke.ps1 covers WinGet, and some of the applications do
# not install on Windows Server. Check only that Windows can read the checkout.
function Install-WindowsPackage {
    param([string]$DotfilesPath)
    if (-not (Test-Path -LiteralPath "$DotfilesPath\win\packages.ps1")) {
        throw "Windows cannot read the dotfiles in WSL: $DotfilesPath"
    }
    $visitedPaths.Add($DotfilesPath)
}

# tests/windows-powertoys.ps1 covers the settings with a real PowerToys.
function Invoke-PowerToysSetup {
    param([string]$DotfilesPath)
    if (-not (Test-Path -LiteralPath "$DotfilesPath\win\powertoys.ps1")) {
        throw "Windows cannot read the PowerToys settings in WSL: $DotfilesPath"
    }
}

# It signs in to GitHub with a browser.
function Invoke-GitSetupInWsl {
    param([string]$RepoName)
    Write-Information "Skipping the Git setup of $RepoName."
}

function Assert-WslOutput {
    param([string]$Command, [string]$Expected)
    $actual = (Invoke-WSLCommand -Command $Command) -join "`n"
    if ($actual -cne $Expected) {
        throw "'$Command' returned '$actual'; expected '$Expected'"
    }
}

# Installing PowerToys creates this key.
$powerToysKey = 'HKCU:Software\Microsoft\PowerToys'
$null = New-Item -Path $powerToysKey -Force

# Share the token with WSL so that mise is not rate limited, and tell the shell
# startup files that this is CI. The other two are for verify:installation.
$env:__CI = 'true'
$env:TEST_PROFILE = 'personal'
$env:GIT_COMMIT_SHA = $GitRef
$env:WSLENV = 'GITHUB_TOKEN:__CI:TEST_PROFILE:GIT_COMMIT_SHA'

$installer = @{
    ScriptOrigin = 'https://dot.risunosu.com'
    GitRef = $GitRef
    RepoName = 'risu729/dotfiles'
    Distribution = 'Ubuntu-26.04'
    Username = $env:USERNAME
}

foreach ($run in 1..2) {
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    Invoke-Installer @installer
    Write-Information "Installer run $run took $($stopwatch.Elapsed)."

    # Check a fresh boot of the distribution, not the session that installed it.
    Invoke-ExternalCommand -FilePath 'wsl' -ArgumentList @('--shutdown')
    Assert-WslOutput -Command 'id --user --name' -Expected $env:USERNAME
    Assert-WslOutput -Command 'sudo --non-interactive id --user' -Expected '0'
    Assert-WslOutput -Command 'ps --pid 1 --format comm=' -Expected 'systemd'
    Assert-WslOutput -Command 'systemctl is-active docker.socket' -Expected 'active'
    # The installer trusts only the configs that it uses. `CI` is not set in WSL,
    # because mise would then trust every config and hide a missing one.
    Invoke-WSLCommand -Command (
        'cd ~/.ghr/github.com/risu729/dotfiles && ' +
        '~/.local/bin/mise trust --yes mise/doctor/mise.toml && ' +
        'mise-tasks/verify/installation'
    )
}

if ($visitedPaths.Count -ne 2) {
    throw "Expected two package steps, but found $($visitedPaths.Count)."
}
$backupDirectory = Get-ItemPropertyValue -Path $powerToysKey -Name SettingsBackupAndRestoreDir
if ($backupDirectory -ne "$($visitedPaths[0])\win\powertoys") {
    throw "Unexpected PowerToys backup directory: $backupDirectory"
}
