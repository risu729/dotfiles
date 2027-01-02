<#
    .SYNOPSIS
    Applies the PowerToys settings to a real PowerToys and reads them back.

    .NOTES
    Only for a disposable GitHub-hosted runner: it installs PowerToys and creates
    a user. The runner has no UAC, so its own user is always elevated, and
    PowerToys refuses Keyboard Manager remappings then. A standard user applies
    the settings instead.

    PowerToys ignores unknown settings, so a renamed one fails only here.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$InformationPreference = 'Continue'

if ($env:GITHUB_ACTIONS -ne 'true') {
    throw 'This test changes the machine. Run it only on a disposable GitHub-hosted runner.'
}

$repo = Split-Path -Parent $PSScriptRoot

# Every expected value must exist. PowerToys adds the ones that are not set.
function Assert-Setting {
    param([object]$Actual, [object]$Expected, [string]$Name)
    if ($Expected -is [System.Management.Automation.PSCustomObject]) {
        foreach ($property in $Expected.PSObject.Properties) {
            if ($null -eq $Actual -or $null -eq $Actual.PSObject.Properties[$property.Name]) {
                throw "PowerToys does not know the setting: $Name.$($property.Name)"
            }
            Assert-Setting -Actual $Actual.($property.Name) -Expected $property.Value -Name "$Name.$($property.Name)"
        }
    }
    elseif ($Expected -is [array]) {
        if (@($Actual).Count -ne $Expected.Count) {
            throw "$Name has $(@($Actual).Count) items; expected $($Expected.Count)"
        }
        for ($index = 0; $index -lt $Expected.Count; $index++) {
            Assert-Setting -Actual @($Actual)[$index] -Expected $Expected[$index] -Name "$Name[$index]"
        }
    }
    elseif ($Actual -cne $Expected) {
        throw "$Name is '$Actual'; expected '$Expected'"
    }
}

function Read-Json {
    param([string]$Path)
    return ConvertFrom-Json -InputObject (Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
}

# Load the function that leaves the elevation of the installer.
$tree = [System.Management.Automation.Language.Parser]::ParseFile("$repo\win\install.ps1", [ref]$null, [ref]$null)
$definition = $tree.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-UnelevatedScript'
    }, $false)
. ([scriptblock]::Create($definition.Extent.Text))

# The standard user cannot read the checkout.
$shared = Join-Path $env:PUBLIC 'dotfiles powertoys'
$null = New-Item -ItemType Directory -Path $shared

# A scheduled task must pass on the output and the failure of its script.
$fixture = Join-Path $shared 'task fixture.ps1'
Set-Content -LiteralPath $fixture -Value "Write-Output 'task output'"
$output = Invoke-UnelevatedScript -Path $fixture 6>&1
if ("$output" -notlike '*task output*') {
    throw "The output of the scheduled task is missing: $output"
}
Set-Content -LiteralPath $fixture -Value "throw 'task failure'"
$message = ''
try { Invoke-UnelevatedScript -Path $fixture }
catch { $message = $_.Exception.Message }
if ($message -notlike '*exit 1*task failure*') {
    throw "The scheduled task did not report its failure: $message"
}
if (Get-ScheduledTask -TaskName 'dotfiles-*' -ErrorAction SilentlyContinue) {
    throw 'A scheduled task was left behind.'
}

& winget.exe install --id Microsoft.PowerToys --exact --source winget --scope machine --silent `
    --accept-package-agreements --accept-source-agreements --disable-interactivity
if ($LASTEXITCODE -ne 0) {
    throw "PowerToys was not installed (exit $LASTEXITCODE)."
}

# The installer starts PowerToys, whose restart must not survive this.
. "$repo\win\powertoys.ps1"
$directory = Get-PowerToysDirectory
Set-Item -Path 'Function:\Start-Process' -Value { Write-Output "start $($args[1])" }
$output = Invoke-WhilePowerToysIsClosed -Directory $directory -ScriptBlock {
    Start-Sleep -Seconds 10
    Write-Output "running: $(@(Get-Process -Name PowerToys -ErrorAction SilentlyContinue).Count)"
}
Remove-Item -Path 'Function:\Start-Process'
if ("$output" -ne "running: 0 start $directory\PowerToys.exe") {
    throw "PowerToys was not stopped and started again: $output"
}

Copy-Item -Path "$repo\win\powertoys.*" -Destination $shared
Set-Content -LiteralPath "$shared\test.ps1" -Value @'
param([string]$Directory)
$ErrorActionPreference = 'Stop'
& "$PSScriptRoot\powertoys.ps1"

# PowerToys must start its modules with these settings and keep them.
$modules = @('PowerToys.AlwaysOnTop', 'PowerToys.Awake', 'PowerToys.KeyboardManagerEngine')
$deadline = [DateTime]::UtcNow.AddSeconds(60)
do {
    Start-Sleep -Seconds 2
    $missing = @($modules | Where-Object { -not (Get-Process -Name $_ -ErrorAction SilentlyContinue) })
} while ($missing.Count -ne 0 -and [DateTime]::UtcNow -lt $deadline)
if ($missing.Count -ne 0) {
    throw "PowerToys did not start: $missing"
}
if (Get-Process -Name 'PowerToys.FancyZones', 'PowerToys.ColorPickerUI' -ErrorAction SilentlyContinue) {
    throw 'PowerToys started a disabled module.'
}

$configuration = ConvertFrom-Json (Get-Content -LiteralPath "$PSScriptRoot\powertoys.json" -Raw -Encoding UTF8)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
foreach ($module in $configuration.settings.PSObject.Properties.Name) {
    & "$Directory\PowerToys.DSC.exe" get --resource settings --module $module |
        Set-Content -LiteralPath "$PSScriptRoot\$module.result.json" -Encoding UTF8
}
& "$Directory\PowerToys.DSC.exe" get --resource profile --module KeyboardManager |
    Set-Content -LiteralPath "$PSScriptRoot\profile.result.json" -Encoding UTF8
'@

$name = 'dotfiles-test'
$password = New-Object -TypeName System.Security.SecureString
"$([guid]::NewGuid())aA1!".ToCharArray() | ForEach-Object { $password.AppendChar($_) }
$null = New-LocalUser -Name $name -Password $password
Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $name
& icacls.exe $shared /grant "${name}:(OI)(CI)M" | Out-Null
$process = Start-Process -FilePath powershell.exe -PassThru -LoadUserProfile -WorkingDirectory $shared `
    -Credential (New-Object -TypeName pscredential -ArgumentList $name, $password) `
    -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$shared\test.ps1`" -Directory `"$directory`"" `
    -RedirectStandardOutput "$shared\output.log" -RedirectStandardError "$shared\error.log"
# Without this, ExitCode is empty.
$null = $process.Handle
# PowerToys keeps running, so do not wait for the child processes.
$finished = $process.WaitForExit(180000)
Get-Process -Name 'PowerToys*' | Stop-Process -Force -ErrorAction SilentlyContinue
Get-Content -LiteralPath "$shared\output.log", "$shared\error.log"
if (-not $finished -or $process.ExitCode -ne 0) {
    throw 'The PowerToys settings were not applied.'
}

$configuration = Read-Json -Path "$repo\win\powertoys.json"
$data = "$env:SystemDrive\Users\$name\AppData\Local\Microsoft\PowerToys"
# Nothing reads the copied files back, so look for the name of each setting in
# the library that reads them.
$library = [IO.File]::ReadAllText("$directory\PowerToys.Settings.UI.Lib.dll", [Text.Encoding]::GetEncoding(28591))
foreach ($module in $configuration.settings.PSObject.Properties) {
    $result = Read-Json -Path "$shared\$($module.Name).result.json"
    Assert-Setting -Actual $result.settings -Expected $module.Value -Name $module.Name
}
foreach ($file in $configuration.files.PSObject.Properties) {
    $result = Read-Json -Path "$data\$($file.Name)"
    Assert-Setting -Actual $result -Expected $file.Value -Name $file.Name
    $settings = $file.Value
    if ($null -ne $settings.PSObject.Properties['properties']) {
        $settings = $settings.properties
    }
    foreach ($setting in $settings.PSObject.Properties.Name) {
        if (-not $library.Contains($setting)) {
            throw "PowerToys does not know the setting: $($file.Name) $setting"
        }
    }
}
$result = Read-Json -Path "$shared\profile.result.json"
# PowerToys sorts the remaps by key code, so their order is not compared.
foreach ($remap in 'keys', 'shortcuts') {
    Assert-Setting -Actual @($result.profile.$remap | Sort-Object -Property from) `
        -Expected @($configuration.profile.$remap | Sort-Object -Property from) -Name "profile.$remap"
}

# An empty shortcut must not fall back to the default one.
$properties = (Read-Json -Path "$data\AlwaysOnTop\settings.json").properties
foreach ($shortcut in 'increase-opacity-hotkey', 'decrease-opacity-hotkey') {
    if ($properties.$shortcut.value.code -ne 0) {
        throw "AlwaysOnTop still has the shortcut: $shortcut"
    }
}
# A new module has its own default until powertoys.json decides on it.
$known = $configuration.settings.App.enabled.PSObject.Properties.Name
foreach ($module in (Read-Json -Path "$shared\App.result.json").settings.enabled.PSObject.Properties) {
    if ($known -notcontains $module.Name) {
        Write-Warning "win/powertoys.json does not list the PowerToys module $($module.Name) (default: $($module.Value))."
    }
}
Write-Output 'PASS: PowerToys applied and kept every setting of win/powertoys.json.'
