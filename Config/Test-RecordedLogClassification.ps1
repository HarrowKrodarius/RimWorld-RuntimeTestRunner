# GrimWorld RuntimeTestRunner
# Author: Harrow Krodarius

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[a-fA-F0-9]{32}$')]
    [string]$RunId,

    [ValidateRange(0, 2147483647)]
    [int]$ExpectedKnown = 1,

    [ValidateRange(0, 2147483647)]
    [int]$ExpectedUnexpected = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot

. (Join-Path $PSScriptRoot "LogErrorClassification.ps1")

$Allowlist = Read-KnownLogErrorAllowlist (
    Join-Path $PSScriptRoot "known-log-errors.json"
)

$Run = Join-Path (Join-Path $Root "Runs") $RunId

$Request = Get-Content `
    -LiteralPath (Join-Path $Run "gw-runtime-request.json") `
    -Raw |
    ConvertFrom-Json

$Acceptance = Get-Content `
    -LiteralPath (Join-Path $Run "acceptance.json") `
    -Raw |
    ConvertFrom-Json

if ($Request.RunId -ne $RunId -or
    $Acceptance.RunId -ne $RunId) {

    throw "Recorded runtime evidence identifier mismatch."
}

$Log = Join-Path `
    $Run `
    "CollectedLogs/engine-default-Player.log"

Write-Host "=== VERIFY RECORDED RUNTIME EVIDENCE ==="

Write-Host "Run ID: $RunId"
Write-Host "Profile: $($Acceptance.Profile)"

$ErrorEntries = @(
    Select-String `
        -LiteralPath $Log `
        -Pattern '\s(ERROR|FATAL|ERR)\s+\[',
                 'Error in static constructor',
                 'Exception from (long|asynchronous) event',
                 'Critical error in root',
                 'Root level exception',
                 'Diagnostic initialization failed',
                 'Failed to initialize shield apparel'
)

$Known = 0
$Unexpected = 0

foreach ($Entry in $ErrorEntries) {

    $Classification = Get-KnownLogError `
        -Line $Entry.Line `
        -ProfileName $Acceptance.Profile `
        -ActivePackages @($Request.ExpectedMods) `
        -Allowlist $Allowlist

    if ($null -ne $Classification) {

        Write-Host "[KNOWN] $($Classification.Id)"
        Write-Host $Entry.Line
        Write-Host $Classification.Reason

        $Known++
    }
    else {

        Write-Host "[UNEXPECTED] $($Entry.Line)"

        $Unexpected++
    }
}

Write-Host ""
Write-Host "Known environment errors: $Known"
Write-Host "Unexpected error markers: $Unexpected"

if ($Known -ne $ExpectedKnown -or
    $Unexpected -ne $ExpectedUnexpected) {

    throw (
        "Unexpected classification counts. " +
        "Expected known: $ExpectedKnown; actual: $Known. " +
        "Expected unexpected: $ExpectedUnexpected; actual: $Unexpected."
    )
}

Write-Host ""
Write-Host "[PASS] Recorded runtime errors classified correctly."
