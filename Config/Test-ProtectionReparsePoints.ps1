# GrimWorld RuntimeTestRunner
# Author: Harrow Krodarius
#
# Verifies protection against Windows directory junctions.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "ProtectionSettings.ps1")

$RunnerDirectory = Split-Path -Parent $PSScriptRoot

$TestParent = Join-Path `
    $RunnerDirectory `
    "Local/ProtectionTests"

$TestRoot = Join-Path `
    $TestParent `
    ([Guid]::NewGuid().ToString("N"))

$GameDirectory = Join-Path $TestRoot "Game"

$ModsDirectory = Join-Path $GameDirectory "Mods"

$OutsideDirectory = Join-Path $TestRoot "OutsideGame"

$OutsideAssemblies = Join-Path `
    $OutsideDirectory `
    "Assemblies"

$JunctionPath = Join-Path `
    $ModsDirectory `
    "ExternalJunction"

$GameJunction = Join-Path `
    $TestRoot `
    "GameJunction"

$NormalDirectory = Join-Path `
    $ModsDirectory `
    "NormalMod/Assemblies"

foreach ($Directory in @(
    $ModsDirectory,
    $OutsideAssemblies,
    $NormalDirectory
)) {

    New-Item `
        -ItemType Directory `
        -Path $Directory `
        -Force |
        Out-Null
}

$script:Passed = 0

function Assert-ReparseRejected {

    param(
        [string]$Name,
        [string]$Root,
        [string]$RelativePath
    )

    $Rejected = $false

    try {

        $null = Resolve-ProtectionDirectory `
            -GameDirectory $Root `
            -RelativePath $RelativePath
    }
    catch {

        if ($_.Exception.Message -notlike "Reparse point not permitted:*") {
            throw
        }

        $Rejected = $true
    }

    if (-not $Rejected) {
        throw "Test failed: $Name"
    }

    Write-Host "[PASS] $Name"

    $script:Passed++
}

Write-Host "=== CREATE SYNTHETIC DIRECTORY JUNCTIONS ==="

New-Item `
    -ItemType Junction `
    -Path $JunctionPath `
    -Target $OutsideDirectory |
    Out-Null

New-Item `
    -ItemType Junction `
    -Path $GameJunction `
    -Target $GameDirectory |
    Out-Null

foreach ($Path in @($JunctionPath, $GameJunction)) {

    $Item = Get-Item -LiteralPath $Path -Force

    if (
        ($Item.Attributes -band
            [System.IO.FileAttributes]::ReparsePoint) -eq 0
    ) {
        throw "Synthetic junction was not created correctly."
    }
}

Write-Host "[PASS] Both synthetic junctions verified."

Write-Host ""
Write-Host "=== VERIFY REPARSE POINT REJECTION ==="

Assert-ReparseRejected `
    -Name "Protected directory junction rejected" `
    -Root $GameDirectory `
    -RelativePath "Mods/ExternalJunction"

Assert-ReparseRejected `
    -Name "Intermediate directory junction rejected" `
    -Root $GameDirectory `
    -RelativePath "Mods/ExternalJunction/Assemblies"

Assert-ReparseRejected `
    -Name "Game root directory junction rejected" `
    -Root $GameJunction `
    -RelativePath "Mods/NormalMod/Assemblies"

Write-Host ""
Write-Host "=== VERIFY NORMAL DIRECTORY ACCEPTANCE ==="

$Resolved = Resolve-ProtectionDirectory `
    -GameDirectory $GameDirectory `
    -RelativePath "Mods/NormalMod/Assemblies"

if (-not (Test-ExpectedModuleLocation `
        -ExpectedPath $NormalDirectory `
        -ActualPath $Resolved)) {

    throw "Normal directory resolution failed."
}

$script:Passed++

Write-Host "[PASS] Ordinary directory accepted."

Write-Host ""
Write-Host "=== VERIFY SYNTHETIC TARGETS UNCHANGED ==="

if (-not (Test-Path `
        -LiteralPath $OutsideAssemblies `
        -PathType Container)) {

    throw "Synthetic external target missing."
}

Write-Host "[PASS] External target remains unchanged."

Write-Host ""
Write-Host "=== REMOVE SYNTHETIC JUNCTIONS ==="

# Remove only the junction entries, never their target directories.
[System.IO.Directory]::Delete($JunctionPath)
[System.IO.Directory]::Delete($GameJunction)

if (
    (Test-Path -LiteralPath $JunctionPath) -or
    (Test-Path -LiteralPath $GameJunction)
) {
    throw "Synthetic junction cleanup failed."
}

if (-not (Test-Path -LiteralPath $OutsideAssemblies -PathType Container)) {
    throw "Synthetic junction target was unexpectedly removed."
}

if (-not (Test-Path -LiteralPath $NormalDirectory -PathType Container)) {
    throw "Synthetic game directory was unexpectedly removed."
}

Write-Host "[PASS] Junction entries removed."
Write-Host "[PASS] Target directories preserved."

Write-Host ""
Write-Host "Reparse protection tests: $Passed/4"

if ($Passed -ne 4) {
    throw "Unexpected reparse protection test count."
}

Write-Host "[PASS] Reparse-point protection verified."
Write-Host "Synthetic test evidence: $TestRoot"
