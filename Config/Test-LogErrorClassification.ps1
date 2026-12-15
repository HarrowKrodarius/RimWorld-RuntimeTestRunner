# GrimWorld external development tools
# Author: Harrow Krodarius

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "LogErrorClassification.ps1")

$Allowlist = Read-KnownLogErrorAllowlist (
    Join-Path $PSScriptRoot "known-log-errors.json"
)

$KnownMessage =
    "Tried loading mod with the same packageId multiple times: LWM.DeepStorage. Ignoring the duplicates."

$LogPrefix =
    "2026-12-15 14:26:27.937 ERROR [Verse] "

$DefaultPackages = @(
    "brrainz.harmony",
    "ludeon.rimworld",
    "grimworld.framework"
)

$Cases = @(
    @{
        Name = "Known inactive duplicate in standalone profile"
        Line = $LogPrefix + $KnownMessage
        Profile = "framework-standalone"
        Packages = $DefaultPackages
        Expected = $true
    },
    @{
        Name = "Known inactive duplicate in integration profile"
        Line = $LogPrefix + $KnownMessage
        Profile = "framework-core"
        Packages = $DefaultPackages + "grimworld.core"
        Expected = $true
    },
    @{
        Name = "Known duplicate in normal mod list"
        Line = $LogPrefix + $KnownMessage
        Profile = "normal-modlist"
        Packages = $DefaultPackages
        Expected = $false
    },
    @{
        Name = "Duplicate package is active"
        Line = $LogPrefix + $KnownMessage
        Profile = "framework-standalone"
        Packages = $DefaultPackages + "LWM.DeepStorage"
        Expected = $false
    },
    @{
        Name = "Duplicate GrimWorld Framework"
        Line = $LogPrefix +
            "Tried loading mod with the same packageId multiple times: Grimworld.Framework. Ignoring the duplicates."
        Profile = "framework-standalone"
        Packages = $DefaultPackages
        Expected = $false
    },
    @{
        Name = "Different duplicate package"
        Line = $LogPrefix +
            "Tried loading mod with the same packageId multiple times: Other.Mod. Ignoring the duplicates."
        Profile = "framework-standalone"
        Packages = $DefaultPackages
        Expected = $false
    },
    @{
        Name = "Unknown Harmony exception"
        Line = $LogPrefix +
            "Failed to initialize shield apparel rendering patches."
        Profile = "framework-standalone"
        Packages = $DefaultPackages
        Expected = $false
    },
    @{
        Name = "Known message with unexpected additional text"
        Line = $LogPrefix +
            $KnownMessage +
            " Additional unexpected failure."
        Profile = "framework-standalone"
        Packages = $DefaultPackages
        Expected = $false
    },
    @{
        Name = "Known message without valid log header"
        Line = $KnownMessage
        Profile = "framework-standalone"
        Packages = $DefaultPackages
        Expected = $false
    }
)

$Passed = 0

foreach ($Case in $Cases) {

    $Result = Get-KnownLogError `
        -Line $Case.Line `
        -ProfileName $Case.Profile `
        -ActivePackages $Case.Packages `
        -Allowlist $Allowlist

    $Actual = $null -ne $Result

    if ($Actual -ne $Case.Expected) {

        throw (
            "Classification failed: " +
            $Case.Name +
            "; expected " +
            $Case.Expected +
            "; actual " +
            $Actual
        )
    }

    Write-Host "[PASS] $($Case.Name)"

    $Passed++
}

Write-Host ""
Write-Host "Classification tests: $Passed/$($Cases.Count)"
Write-Host "[PASS] Known-error classification verified."
