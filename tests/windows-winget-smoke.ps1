# Disposable native Windows runner only. Installs Microsoft.Edit, not all apps.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = Split-Path $PSScriptRoot -Parent
$fixture = Join-Path ([IO.Path]::GetTempPath()) "dotfiles-winget-real-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $fixture | Out-Null
try {
    # Upgrade runs from $fixture, outside the directory holding this mise.toml.
    New-Item -ItemType Directory -Path "$fixture/win" | Out-Null
    Copy-Item "$repo/win/packages.ps1" "$fixture/win/packages.ps1"
    $minVersion = (Select-String -LiteralPath "$repo/win/mise.toml" -Pattern '^min_version = "(.+)"$').Matches[0].Groups[1].Value
    @"
min_version = "$minVersion"
[bootstrap.packages]
"winget:Microsoft.Edit" = { os = "windows" }
"@ | Set-Content "$fixture/win/mise.toml"
    & winget.exe --version
    if ($LASTEXITCODE -ne 0) { throw 'WinGet unavailable.' }
    # Read-only dry runs deliberately cannot accept source agreements. Accept
    # them explicitly once on this disposable runner without installing an app.
    & winget.exe list --id Microsoft.Edit --exact --accept-source-agreements --disable-interactivity
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335212) { throw 'WinGet sources unavailable.' }
    # Machines set up before had mise from WinGet. The first run must replace it
    # with the official binary; later runs must keep that binary.
    $mise = Join-Path $HOME '.local/bin/mise.exe'
    $installed = Get-Item -LiteralPath $mise -ErrorAction SilentlyContinue
    if ($null -eq $installed) {
        & winget.exe install --id jdx.mise --exact --source winget --silent --accept-package-agreements --disable-interactivity
        if ($LASTEXITCODE -ne 0) { throw 'Cannot prepare the WinGet mise package.' }
    }
    else {
        # Mark the binary. A reinstall restores its size but also its timestamps.
        [IO.File]::AppendAllText($installed.FullName, 'marker')
        $installed.Refresh()
    }
    & "$fixture/win/packages.ps1" -Action Apply -BootstrapMise
    if ("$(& $mise --version)".Split(' ')[0] -ne $minVersion) { throw "mise $minVersion was not installed." }
    if (Test-Path -Path Env:\MISE_VERSION) { throw 'MISE_VERSION leaked into the session.' }
    if ((Get-Command mise.exe -CommandType Application)[0].Source -ne (Get-Item -LiteralPath $mise).FullName) {
        throw 'The official mise is not first on PATH.'
    }
    if ($null -ne $installed -and (Get-Item -LiteralPath $mise).Length -ne $installed.Length) {
        throw 'An existing official mise was replaced.'
    }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -split ';' -notcontains (Split-Path -Parent $mise)) {
        throw 'The official mise is not on the user Path.'
    }
    & winget.exe list --id jdx.mise --exact --source winget --disable-interactivity
    if ($LASTEXITCODE -ne -1978335212) { throw 'The WinGet mise package was not removed.' }
    & "$fixture/win/packages.ps1" -Action Apply -DryRun
    & "$fixture/win/packages.ps1" -Action Apply
    & "$fixture/win/packages.ps1" -Action Apply
    & "$fixture/win/packages.ps1" -Action Status
    # The documented named-package upgrade, previewed outside the checkout.
    Push-Location $fixture
    try {
        & mise.exe bootstrap packages upgrade winget:Microsoft.Edit --dry-run
        if ($LASTEXITCODE -ne 0) { throw "Upgrade dry-run failed (exit $LASTEXITCODE)." }
    }
    finally {
        Pop-Location
    }
    & winget.exe list --id Microsoft.Edit --exact --source winget --disable-interactivity
    if ($LASTEXITCODE -ne 0) { throw 'Microsoft.Edit was not installed.' }
    Write-Output 'PASS: real WinGet install, rerun, status and upgrade dry-run for Microsoft.Edit.'
    if ($PSVersionTable.PSVersion.Major -eq 5) {
        # Query/preview the complete inventory, without installing the other apps.
        & "$repo/win/packages.ps1" -Action Status
        & "$repo/win/packages.ps1" -Action Apply -DryRun
        Write-Output 'PASS: full inventory status and dry runs with real WinGet.'
    }
}
finally {
    Remove-Item $fixture -Recurse -Force
}
