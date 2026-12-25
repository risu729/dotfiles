<#
    .SYNOPSIS
    Runs PSScriptAnalyzer on the PowerShell files of this repository.

    .NOTES
    PSScriptAnalyzer runs its rules in parallel, and some of them read the
    parameters of the same command object, which PowerShell does not support.
    Now and then a rule then fails with a NullReferenceException.
    Only errors of the analyzer repeat the analysis. Findings always fail.
    Remove the repetition once a fixed version is released:
    https://github.com/PowerShell/PSScriptAnalyzer/issues/2229
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$maximumAttempts = 3
$findings = @(
    foreach ($directory in 'win', 'tests') {
        $analysis = @{
            Path = Join-Path $repo $directory
            Recurse = $true
            Settings = Join-Path $repo 'win/PSScriptAnalyzerSettings.psd1'
        }
        for ($attempt = 1; $true; $attempt++) {
            $ruleErrors = @()
            $result = Invoke-ScriptAnalyzer @analysis -ErrorAction SilentlyContinue -ErrorVariable ruleErrors
            if ($ruleErrors.Count -eq 0) {
                break
            }
            if ($attempt -eq $maximumAttempts) {
                throw "PSScriptAnalyzer failed $attempt times in ${directory}: $($ruleErrors[0])"
            }
            Write-Warning "Analyzing $directory again after an error: $($ruleErrors[0])"
        }
        $result
    }
)
foreach ($finding in $findings) {
    "$($finding.ScriptPath):$($finding.Line): $($finding.RuleName): $($finding.Message)"
}
if ($findings.Count -ne 0) {
    exit 1
}
