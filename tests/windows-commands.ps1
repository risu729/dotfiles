# Exercise command construction without running the installer or changing a machine.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$installer = Join-Path $PSScriptRoot '../win/install.ps1'
$tokens = $null
$parseErrors = $null
$tree = [System.Management.Automation.Language.Parser]::ParseFile($installer, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -ne 0) {
    throw 'Windows installer did not parse.'
}

# Load only these function definitions, never the installer's top-level statements.
$names = @(
    'Test-MinimumWindowsVersion', 'Get-InstallerUrl', 'Invoke-WslSetupScript', 'Invoke-Installer',
    'Invoke-ExternalCommand', 'Invoke-WSLExecutable', 'Invoke-WSLCommand',
    'Test-WslDistributionInstalled', 'Install-Wsl', 'Test-WslRestartRequired', 'Request-InstallerRestart',
    'Update-Wsl', 'Install-WslDistribution'
)
foreach ($name in $names) {
    $definition = $tree.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $false)
    if ($null -eq $definition) {
        throw "Missing function: $name"
    }
    . ([scriptblock]::Create($definition.Extent.Text))
}

function Assert-Argument {
    param([object[]]$Actual, [object[]]$Expected)
    $actualJson = ConvertTo-Json -Compress -InputObject @($Actual)
    $expectedJson = ConvertTo-Json -Compress -InputObject @($Expected)
    if ($actualJson -cne $expectedJson) {
        throw "Arguments differ: $actualJson; expected $expectedJson"
    }
}

# A real child PowerShell process proves arguments survive native invocation.
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$receiver = Join-Path $scratch 'argument receiver.ps1'
$null = New-Item -ItemType Directory -Path $scratch
try {
    Set-Content -LiteralPath $receiver -Encoding UTF8 -Value @'
$code = [int]$args[0]
if ($args.Count -gt 1) {
    ConvertTo-Json -Compress -InputObject @($args | Select-Object -Skip 1)
}
exit $code
'@
    $executable = (Get-Process -Id $PID).Path
    # Cover the argument forms used by this installer. Windows PowerShell 5.1
    # still uses legacy native marshalling for empty strings and embedded double quotes.
    $payload = @('path with spaces', 'literal;semicolon', '$(throw unexpected)', 'owner/repo')
    $output = Invoke-ExternalCommand -FilePath $executable -ArgumentList (@('-NoProfile', '-File', $receiver, '0') + $payload)
    Assert-Argument -Actual (ConvertFrom-Json $output) -Expected $payload
    $output = Invoke-ExternalCommand -FilePath $executable -ArgumentList @('-NoProfile', '-File', $receiver, '0')
    if ($null -ne $output) {
        throw 'A successful native command without stdout produced output.'
    }
    $failed = $false
    try {
        $null = Invoke-ExternalCommand -FilePath $executable -ArgumentList @('-NoProfile', '-File', $receiver, '17')
    }
    catch {
        $failed = $_.Exception.Message -like '*exit code 17*'
    }
    if (-not $failed) {
        throw 'A failed native command did not propagate its exit code.'
    }
}
finally {
    Remove-Item -LiteralPath $receiver -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $scratch -Force
}

# Replace the one native boundary; every WSL entry point below stays inert.
$calls = [System.Collections.Generic.List[object]]::new()
$nativeOutput = 'fixture output'
$failAtCall = 0
function Invoke-ExternalCommand {
    param([string]$FilePath, [string[]]$ArgumentList)
    $calls.Add(@($FilePath) + $ArgumentList)
    if ($failAtCall -gt 0 -and $calls.Count -eq $failAtCall) {
        throw 'Fixture native failure'
    }
    return $nativeOutput
}

$output = Invoke-WSLExecutable -FilePath '/path with spaces/tool' -ArgumentList @('literal;value', '$(not-code)')
if ($output -ne 'fixture output') {
    throw 'WSL output was not preserved.'
}
Assert-Argument -Actual $calls[0] -Expected @('wsl', '--cd', '/', '--exec', '/path with spaces/tool', 'literal;value', '$(not-code)')

$null = Invoke-WSLExecutable -Root -FilePath '/usr/bin/id'
Assert-Argument -Actual $calls[1] -Expected @('wsl', '--user', 'root', '--cd', '/', '--exec', '/usr/bin/id')

$null = Invoke-WSLCommand -Interactive -Root -Command 'printf %s "literal value"'
Assert-Argument -Actual $calls[2] -Expected @('wsl', '--user', 'root', '--cd', '/', '--exec', '/usr/bin/env', 'bash', '-i', '-c', 'printf %s "literal value"')

$null = Install-Wsl
$null = Update-Wsl
Assert-Argument -Actual $calls[3] -Expected @('wsl', '--install', '--no-distribution')
Assert-Argument -Actual $calls[4] -Expected @('wsl', '--set-default-version', '2')
Assert-Argument -Actual $calls[5] -Expected @('wsl', '--update', '--pre-release')

# A failure must not continue updating WSL.
$calls.Clear()
$failAtCall = 1
try {
    $null = Update-Wsl
    throw 'Update-Wsl ignored a native failure.'
}
catch {
    if ($_.Exception.Message -ne 'Fixture native failure') { throw }
}
if ($calls.Count -ne 1) { throw 'Update-Wsl continued after a native failure.' }
$failAtCall = 0

# Exercise the migrated list call, including WSL's embedded NULL characters.
$calls.Clear()
$nativeOutput = @('  NAME STATE VERSION', "* U`0b`0u`0n`0t`0u`0-`026.04 Running 2")
if (-not (Test-WslDistributionInstalled -Name 'Ubuntu-26.04')) {
    throw 'The WSL distribution list was not recognized.'
}
Assert-Argument -Actual $calls[0] -Expected @('wsl', '--list', '--verbose')
if (Test-WslDistributionInstalled -Name 'Absent') { throw 'An absent distribution was found.' }
$calls.Clear()
$failAtCall = 1
if (Test-WslDistributionInstalled -Name 'Ubuntu-26.04') { throw 'A failed WSL list command was accepted.' }
$failAtCall = 0

# Load the actual distribution orchestration, but replace user creation itself.
function Test-WslDistributionInstalled {
    param([string]$Name)
    if ($Name -ne 'Fixture Distro') { throw 'Unexpected distribution lookup.' }
    return $distributionInstalled
}
function New-WslUser {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Fixture records calls without creating a user'
    )]
    [CmdletBinding()]
    param([string]$Distribution, [string]$Username)
    $calls.Add(@('new-user', $Distribution, $Username))
}
$nativeOutput = $null
$distributionInstalled = $false
$calls.Clear()
$null = Install-WslDistribution -Distribution 'Fixture Distro' -Username 'fixture-user'
Assert-Argument -Actual $calls[0] -Expected @('wsl', '--install', '--distribution', 'Fixture Distro', '--no-launch')
Assert-Argument -Actual $calls[1] -Expected @('wsl', '--set-default', 'Fixture Distro')
Assert-Argument -Actual $calls[2] -Expected @('new-user', 'Fixture Distro', 'fixture-user')
Assert-Argument -Actual $calls[3] -Expected @('wsl', '--manage', 'Fixture Distro', '--set-default-user', 'fixture-user')
if ($calls.Count -ne 4) { throw 'Unexpected new-distribution operations.' }

$distributionInstalled = $true
$calls.Clear()
$null = Install-WslDistribution -Distribution 'Fixture Distro' -Username 'fixture-user'
Assert-Argument -Actual $calls[0] -Expected @('wsl', '--set-default', 'Fixture Distro')
if ($calls.Count -ne 1) { throw 'An existing distribution was reinstalled or its user changed.' }

$distributionInstalled = $false
$calls.Clear()
$failAtCall = 2
try {
    $null = Install-WslDistribution -Distribution 'Fixture Distro' -Username 'fixture-user'
    throw 'Distribution setup ignored a native failure.'
}
catch {
    if ($_.Exception.Message -ne 'Fixture native failure') { throw }
}
if ($calls.Count -ne 2) { throw 'Distribution setup continued after a native failure.' }
$failAtCall = 0

# The top-level call must stay the only statement that does work, and the Worker
# must keep finding exactly one empty assignment for each substituted value.
$statements = @($tree.EndBlock.Statements | Where-Object {
        $_ -isnot [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $_ -isnot [System.Management.Automation.Language.AssignmentStatementAst]
    } | ForEach-Object { ($_.Extent.Text -split '\s+')[0] })
Assert-Argument -Actual $statements -Expected @('Set-StrictMode', 'Invoke-Installer')
$call = $tree.EndBlock.Statements[-1].Extent.Text
foreach ($name in @('scriptOrigin', 'gitRef')) {
    if ($call -notmatch "-$name \`$$name\b") { throw "The installer call does not pass $name." }
    $assignments = [regex]::Matches($tree.Extent.Text, "(?i)$name\s*=\s*[`"']{2}")
    if ($assignments.Count -ne 1) { throw "Expected one empty assignment of $name." }
}

$origin = 'https://installer.example'
$url = Get-InstallerUrl -ScriptOrigin $origin -Installer win -GitRef ''
if ($url -cne "$origin/win") { throw "Unexpected Windows URL: $url" }
$url = Get-InstallerUrl -ScriptOrigin $origin -Installer win -GitRef 'fix/a-b'
if ($url -cne "$origin/win?ref=fix%2Fa-b") { throw "Unexpected Windows URL with a ref: $url" }
$url = Get-InstallerUrl -ScriptOrigin $origin -Installer wsl -GitRef ''
if ($url -cne "$origin/wsl?profile=personal") { throw "Unexpected WSL URL: $url" }
$url = Get-InstallerUrl -ScriptOrigin 'http://localhost:8080' -Installer wsl -GitRef 'main'
if ($url -cne 'http://localhost:8080/wsl?profile=personal&ref=main') { throw "Unexpected WSL URL with a ref: $url" }

$calls.Clear()
$null = Invoke-WslSetupScript -ScriptOrigin $origin -GitRef 'fix/a-b'
Assert-Argument -Actual $calls[0] -Expected @(
    'wsl', '--cd', '/', '--exec', '/usr/bin/env', 'bash', '-c',
    "bash <(curl -fsSL '$origin/wsl?profile=personal&ref=fix%2Fa-b')"
)

# Windows version checks, with the operating system replaced by fixtures.
Set-Item -Path 'Function:\Get-CimInstance' -Value { return [pscustomobject]@{ Version = $osVersion; Caption = 'Fixture Windows' } }
Set-Item -Path 'Function:\Get-ItemPropertyValue' -Value { return $osDisplayVersion }
# PowerShell 7 on Linux runs these fixtures too, where the first check would stop.
if ((Test-Path Variable:\IsWindows) -and -not $IsWindows) {
    Set-Variable -Name IsWindows -Value $true -Force
}
$versions = @(
    @{ Version = '10.0.26100'; Display = '24H2'; Accepted = $true }
    @{ Version = '10.0.26200'; Display = '25H2'; Accepted = $true }
    @{ Version = '10.0.22631'; Display = '23H2'; Accepted = $false }
    @{ Version = '10.0.26100'; Display = '23H2'; Accepted = $false }
    @{ Version = '10.0.26100'; Display = 'unknown'; Accepted = $false }
)
foreach ($case in $versions) {
    $osVersion = $case.Version
    $osDisplayVersion = $case.Display
    $accepted = $true
    try { Test-MinimumWindowsVersion -MinimumBuild 26100 -RequiredDisplayVersionString '24H2' 6>$null }
    catch { $accepted = $false }
    if ($accepted -ne $case.Accepted) {
        throw "Windows $($case.Version) ($($case.Display)): accepted is $accepted."
    }
}

# A restart is needed until the Virtual Machine Platform and its services are ready.
Set-Item -Path 'Function:\Get-Service' -Value {
    [CmdletBinding()]
    param([string]$Name)
    if ($services -contains $Name) { return [pscustomobject]@{ Name = $Name } }
}
$services = @('HNS', 'vmcompute', 'vfpext')
Set-Item -Path 'Function:\Get-WindowsOptionalFeature' -Value { return [pscustomobject]@{ State = $featureState } }
$featureState = 'Enabled'
if (Test-WslRestartRequired) { throw 'A restart was required although WSL is ready.' }
$featureState = 'EnablePending'
if (-not (Test-WslRestartRequired)) { throw 'A pending component did not require a restart.' }
$featureState = 'Enabled'
$services = @('HNS', 'vmcompute')
if (-not (Test-WslRestartRequired)) { throw 'A missing service did not require a restart.' }

# The restart must be confirmed after the installer is registered to continue.
$keyExists = $false
Set-Item -Path 'Function:\Test-Path' -Value { return $keyExists }
foreach ($name in @('New-Item', 'Set-ItemProperty', 'Read-Host', 'Restart-Computer')) {
    Set-Item -Path "Function:\$name" -Value ([scriptblock]::Create("`$calls.Add(@('$name') + `$args)"))
}
$calls.Clear()
Request-InstallerRestart -ScriptOrigin $origin -GitRef 'fix/a-b' 3>$null
Assert-Argument -Actual @($calls | ForEach-Object { $_[0] }) -Expected @('New-Item', 'Set-ItemProperty', 'Read-Host', 'Restart-Computer')
$runOnce = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
Assert-Argument -Actual $calls[1] -Expected @(
    'Set-ItemProperty', '-Path', $runOnce, '-Name', 'dotfiles', '-Value',
    "powershell -NoExit -NoProfile -Command `"do{try{`$s=irm '$origin/win?ref=fix%2Fa-b'}catch{`$_;sleep 5}}until(`$s);iex `$s`""
)
if ($calls[1][-1].Length -gt 260) { throw 'The RunOnce command is longer than Windows allows.' }
$keyExists = $true
$calls.Clear()
Request-InstallerRestart -ScriptOrigin $origin -GitRef '' 3>$null
Assert-Argument -Actual @($calls | ForEach-Object { $_[0] }) -Expected @('Set-ItemProperty', 'Read-Host', 'Restart-Computer')
Remove-Item -Path 'Function:\Test-Path', 'Function:\New-Item', 'Function:\Set-ItemProperty', 'Function:\Read-Host', 'Function:\Restart-Computer', 'Function:\Get-Service', 'Function:\Get-WindowsOptionalFeature'

# Replace every installation step to check their order and arguments.
$steps = @(
    'Test-MinimumWindowsVersion', 'Invoke-ElevatedScript', 'Install-Wsl', 'Test-WslRestartRequired',
    'Update-Wsl', 'Install-WslDistribution', 'Invoke-WslSetupScript', 'Invoke-WSLCommand', 'Install-WindowsPackage',
    'Set-PowerToysBackupDirectory', 'Invoke-PowerToysSetup', 'Set-WSLENV', 'Invoke-GitSetupInWsl'
)
$failAtStep = ''
$replies = @{ 'Test-WslRestartRequired' = $false; 'Invoke-WSLCommand' = '\\wsl.localhost\Fixture\dotfiles' }
foreach ($step in $steps + 'Request-InstallerRestart') {
    Set-Item -Path "Function:\$step" -Value ([scriptblock]::Create(@"
`$record = @('$step')
for (`$i = 0; `$i -lt `$args.Count; `$i++) { `$record += [string]`$args[`$i] }
`$calls.Add(`$record)
if (`$failAtStep -eq '$step') { throw 'Fixture step failure' }
return `$replies['$step']
"@))
}
$parameters = @{
    ScriptOrigin = $origin
    GitRef = 'fix/a-b'
    RepoName = 'owner/repo'
    Distribution = 'Fixture Distro'
    Username = 'fixture-user'
}
$calls.Clear()
$null = Invoke-Installer @parameters
Assert-Argument -Actual @($calls | ForEach-Object { $_[0] }) -Expected $steps
Assert-Argument -Actual $calls[0] -Expected @('Test-MinimumWindowsVersion', '-MinimumBuild', '26100', '-RequiredDisplayVersionString', '24H2')
Assert-Argument -Actual $calls[7] -Expected @(
    'Invoke-WSLCommand', '-Command', 'eval $(~/.local/bin/mise env --shell bash); wslpath -w $(ghr path owner/repo)'
)
Assert-Argument -Actual $calls[1] -Expected @('Invoke-ElevatedScript', '-ScriptOrigin', $origin, '-GitRef', 'fix/a-b')
Assert-Argument -Actual $calls[5] -Expected @('Install-WslDistribution', '-Distribution', 'Fixture Distro', '-Username', 'fixture-user')
Assert-Argument -Actual $calls[6] -Expected @('Invoke-WslSetupScript', '-ScriptOrigin', $origin, '-GitRef', 'fix/a-b')
foreach ($index in 8, 9, 10) {
    Assert-Argument -Actual $calls[$index] -Expected @($steps[$index], '-DotfilesPath', $replies['Invoke-WSLCommand'])
}
Assert-Argument -Actual $calls[12] -Expected @('Invoke-GitSetupInWsl', '-RepoName', 'owner/repo')

# A pending restart ends this run before anything needs a distribution.
$replies['Test-WslRestartRequired'] = $true
$calls.Clear()
$null = Invoke-Installer @parameters
Assert-Argument -Actual @($calls | ForEach-Object { $_[0] }) -Expected ($steps[0..3] + 'Request-InstallerRestart')
Assert-Argument -Actual $calls[4] -Expected @('Request-InstallerRestart', '-ScriptOrigin', $origin, '-GitRef', 'fix/a-b')
$replies['Test-WslRestartRequired'] = $false

for ($index = 0; $index -lt $steps.Count; $index++) {
    $failAtStep = $steps[$index]
    $calls.Clear()
    $failed = $false
    try { $null = Invoke-Installer @parameters }
    catch { $failed = $_.Exception.Message -eq 'Fixture step failure' }
    if (-not $failed -or $calls.Count -ne $index + 1) {
        throw "The installer continued after $failAtStep failed."
    }
}

Write-Output 'Windows command construction checks passed.'

# The expected child process failure above must not become the Actions step exit code.
exit 0
