# Run in native Windows PowerShell 5.1. Uses real mise and a fake winget.exe.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = Split-Path $PSScriptRoot -Parent
$fixture = Join-Path ([IO.Path]::GetTempPath()) "dotfiles-winget-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $fixture | Out-Null
$originalPath = $env:PATH
$originalEnv = $env:MISE_ENV
$originalYes = $env:MISE_YES
$originalGlobal = $env:MISE_GLOBAL_CONFIG_FILE

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

try {
    # PowerShell 7 cannot emit a native .NET Framework executable with Add-Type.
    & "$env:SystemRoot/System32/WindowsPowerShell/v1.0/powershell.exe" -NoProfile -Command {
        param($Source, $Output)
        Add-Type -Path $Source -OutputAssembly $Output -OutputType ConsoleApplication
    } -Args "$PSScriptRoot/fixtures/winget.cs", "$fixture/winget.exe"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot compile the native WinGet fixture.' }
    $env:PATH = "$fixture;$env:PATH"
    $env:WINGET_TEST_LOG = "$fixture/calls.log"
    $env:MISE_ENV = 'apps,personal'
    $env:MISE_YES = '1'
    $env:MISE_GLOBAL_CONFIG_FILE = "$fixture/poison.toml"
    @'
[bootstrap.packages]
"winget:Must.Not.Run" = "latest"
[hooks]
enter = "exit 99"
'@ | Set-Content $env:MISE_GLOBAL_CONFIG_FILE
    $script = "$repo/win/packages.ps1"

    & $script -Action Status
    $lines = @(Get-Content $env:WINGET_TEST_LOG)
    Assert-True ($lines.Count -eq 14) 'Status must inspect all 14 apps, excluding global/Unix configs.'
    Assert-True (@($lines | Where-Object { $_ -notlike 'list *' }).Count -eq 0) 'Status mutated WinGet.'
    Assert-True ($env:MISE_ENV -eq 'apps,personal') 'Environment was not restored.'
    Assert-True ($env:MISE_GLOBAL_CONFIG_FILE -eq "$fixture/poison.toml") 'Config override leaked.'

    Clear-Content $env:WINGET_TEST_LOG
    & $script -Action Apply
    Assert-True (@(Get-Content $env:WINGET_TEST_LOG | Where-Object { $_ -notlike 'list *' }).Count -eq 0) 'Apply changed installed apps, including newer ones.'

    $env:WINGET_TEST_MISSING = 'Google.Chrome.Beta'
    Clear-Content $env:WINGET_TEST_LOG
    & $script -Action Apply -DryRun
    Assert-True (@(Get-Content $env:WINGET_TEST_LOG | Where-Object { $_ -notlike 'list *' }).Count -eq 0) 'Dry-run mutated WinGet.'
    & $script -Action Apply
    $installs = @(Get-Content $env:WINGET_TEST_LOG | Where-Object { $_ -like 'install *' })
    Assert-True ($installs.Count -eq 1 -and $installs[0] -like 'install --id Google.Chrome.Beta --exact *') 'Missing self-updating app was not installed exactly once.'
    Remove-Item Env:WINGET_TEST_MISSING

    # The documented CrystalDiskInfo upgrade, run outside the checkout while a
    # config declares every app: only the named package may be upgraded.
    $upgradeId = 'CrystalDewWorld.CrystalDiskInfo.AoiEdition'
    $env:MISE_GLOBAL_CONFIG_FILE = "$repo/win/mise.toml"
    Push-Location $fixture
    try {
        Clear-Content $env:WINGET_TEST_LOG
        & mise.exe bootstrap packages upgrade "winget:$upgradeId" --dry-run
        if ($LASTEXITCODE -ne 0) { throw "Upgrade dry-run failed (exit $LASTEXITCODE)." }
        Assert-True (@(Get-Content $env:WINGET_TEST_LOG | Where-Object { $_ -like 'upgrade *' -or $_ -like 'install *' }).Count -eq 0) 'Upgrade dry-run mutated WinGet.'
        Clear-Content $env:WINGET_TEST_LOG
        & mise.exe bootstrap packages upgrade "winget:$upgradeId"
        if ($LASTEXITCODE -ne 0) { throw "Upgrade failed (exit $LASTEXITCODE)." }
    }
    finally {
        Pop-Location
        $env:MISE_GLOBAL_CONFIG_FILE = "$fixture/poison.toml"
    }
    $upgrades = @(Get-Content $env:WINGET_TEST_LOG | Where-Object { $_ -like 'upgrade *' })
    Assert-True ($upgrades.Count -eq 1 -and $upgrades[0] -like "upgrade --id $upgradeId --exact *") 'Upgrade must target exactly the named app.'
    Assert-True (@($upgrades | Where-Object { $_ -match '--all|--force|--version|--include-unknown' }).Count -eq 0) 'Unsafe upgrade flags.'
    Assert-True (@(Get-Content $env:WINGET_TEST_LOG | Where-Object { $_ -like 'install *' }).Count -eq 0) 'Upgrade installed an app.'

    $env:WINGET_TEST_FAIL = '1'
    $failed = $false
    try { & $script -Action Apply } catch { $failed = $true }
    Assert-True $failed 'A WinGet failure was swallowed.'
    Assert-True ($env:MISE_ENV -eq 'apps,personal') 'Environment leaked after failure.'
    Write-Output 'PASS: native mise policy, isolation, adoption, dry-run, named upgrade and failure propagation (fake WinGet).'
}
finally {
    $env:PATH = $originalPath
    $env:MISE_ENV = $originalEnv
    $env:MISE_YES = $originalYes
    $env:MISE_GLOBAL_CONFIG_FILE = $originalGlobal
    Remove-Item Env:WINGET_TEST_LOG, Env:WINGET_TEST_FAIL, Env:WINGET_TEST_MISSING -ErrorAction SilentlyContinue
    Remove-Item $fixture -Recurse -Force
}

# The expected failure above must not become the Actions step exit code.
exit 0
