# GrimWorld RuntimeTestRunner
# Author: Harrow Krodarius

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "ProtectionSettings.ps1")

$RunnerDirectory = Split-Path -Parent $PSScriptRoot

$TestParent = Join-Path `
    $RunnerDirectory `
    "Local/ProtectionTests"

New-Item `
    -ItemType Directory `
    -Path $TestParent `
    -Force |
    Out-Null

$TestRoot = Join-Path `
    $TestParent `
    ([Guid]::NewGuid().ToString("N"))

$GameDirectory = Join-Path $TestRoot "Game"

$ConfigurationPath = Join-Path `
    $TestRoot `
    "local-settings.json"

$FrameworkPath = Join-Path `
    $GameDirectory `
    "Mods/GrimWorld-Framework"

$CorePath = Join-Path `
    $GameDirectory `
    "Mods/Core-Imperialis"

$CustomPath = Join-Path `
    $GameDirectory `
    "Mods/CustomMod"

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$script:Passed = 0

foreach ($Directory in @(
    (Join-Path $FrameworkPath "1.7/Assemblies"),
    (Join-Path $CorePath "1.7/Assemblies"),
    (Join-Path $CustomPath "Assemblies"),
    (Join-Path $TestRoot "OutsideGame")
)) {

    New-Item `
        -ItemType Directory `
        -Path $Directory `
        -Force |
        Out-Null
}

function New-TestConfiguration {

    return [ordered]@{
        SchemaVersion = 1

        ProtectedDirectories = @(
            [ordered]@{
                Id = "framework"
                Label = "Framework distribution"
                RelativePath = "Mods/GrimWorld-Framework/1.7/Assemblies"
            },
            [ordered]@{
                Id = "core"
                Label = "Core distribution"
                RelativePath = "Mods/Core-Imperialis/1.7/Assemblies"
            }
        )

        ExpectedModuleLocations = @(
            [ordered]@{
                PackageId = "grimworld.framework"
                RelativePath = "Mods/GrimWorld-Framework"
            },
            [ordered]@{
                PackageId = "grimworld.core"
                RelativePath = "Mods/Core-Imperialis"
            }
        )
    }
}

function Write-TestConfiguration {

    param($Configuration)

    $Json = ConvertTo-Json `
        -InputObject $Configuration `
        -Depth 10

    [System.IO.File]::WriteAllText(
        $ConfigurationPath,
        $Json,
        $Utf8NoBom
    )
}

function Assert-Test {

    param(
        [string]$Name,
        [bool]$Condition
    )

    if (-not $Condition) {
        throw "Test failed: $Name"
    }

    Write-Host "[PASS] $Name"

    $script:Passed++
}

function Assert-RejectedConfiguration {

    param(
        [string]$Name,
        $Configuration
    )

    Write-TestConfiguration $Configuration

    $Rejected = $false

    try {

        $null = Read-ProtectionSettings `
            -Path $ConfigurationPath `
            -GameDirectory $GameDirectory
    }
    catch {

        $Rejected = $true
    }

    Assert-Test $Name $Rejected
}

Write-Host "=== PROTECTION CONFIGURATION TESTS ==="

# 1. Valid Framework and Core configuration.

$Configuration = New-TestConfiguration

Write-TestConfiguration $Configuration

$Result = Read-ProtectionSettings `
    -Path $ConfigurationPath `
    -GameDirectory $GameDirectory

Assert-Test `
    "Framework and Core protection resolved" `
    (
        @($Result.ProtectedDirectories).Count -eq 2 -and
        @($Result.ExpectedModuleLocations).Count -eq 2 -and
        $Result.ProtectedDirectories[0].Id -eq "framework" -and
        $Result.ProtectedDirectories[1].Id -eq "core"
    )

# 2. Custom module configuration.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories += [ordered]@{
    Id = "custom"
    Label = "Custom distribution"
    RelativePath = "Mods/CustomMod/Assemblies"
}

Write-TestConfiguration $Configuration

$Result = Read-ProtectionSettings `
    -Path $ConfigurationPath `
    -GameDirectory $GameDirectory

Assert-Test `
    "Custom protected directory supported" `
    (@($Result.ProtectedDirectories).Count -eq 3)

# 3. Empty configuration arrays.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories = @()
$Configuration.ExpectedModuleLocations = @()

Write-TestConfiguration $Configuration

$Result = Read-ProtectionSettings `
    -Path $ConfigurationPath `
    -GameDirectory $GameDirectory

Assert-Test `
    "Explicit empty protection arrays supported" `
    (
        @($Result.ProtectedDirectories).Count -eq 0 -and
        @($Result.ExpectedModuleLocations).Count -eq 0
    )

# 4. No local configuration file.

$Result = Read-ProtectionSettings `
    -Path (Join-Path $TestRoot "nonexistent.json") `
    -GameDirectory $GameDirectory

Assert-Test `
    "Absent local configuration supported" `
    (
        @($Result.ProtectedDirectories).Count -eq 0 -and
        @($Result.ExpectedModuleLocations).Count -eq 0
    )

# 5. Duplicate identifier.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories[1].Id = "FRAMEWORK"

Assert-RejectedConfiguration `
    "Duplicate protection identifier rejected" `
    $Configuration

# 6. Duplicate directory.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories[1].RelativePath =
    $Configuration.ProtectedDirectories[0].RelativePath

Assert-RejectedConfiguration `
    "Duplicate protected directory rejected" `
    $Configuration

# 7. Reserved identifier.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories[0].Id = "original-config"

Assert-RejectedConfiguration `
    "Reserved identifier rejected" `
    $Configuration

# 8. Invalid identifier.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories[0].Id = "../invalid"

Assert-RejectedConfiguration `
    "Invalid protection identifier rejected" `
    $Configuration

# 9. Missing protected directory.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories[0].RelativePath =
    "Mods/Nonexistent/Assemblies"

Assert-RejectedConfiguration `
    "Missing protected directory rejected" `
    $Configuration

# 10. Relative path traversal.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories[0].RelativePath =
    "../OutsideGame"

Assert-RejectedConfiguration `
    "Relative path traversal rejected" `
    $Configuration

# 11. Absolute path.

$Configuration = New-TestConfiguration

$Configuration.ProtectedDirectories[0].RelativePath =
    $FrameworkPath

Assert-RejectedConfiguration `
    "Absolute protection path rejected" `
    $Configuration

# 12. Duplicate expected package.

$Configuration = New-TestConfiguration

$Configuration.ExpectedModuleLocations[1].PackageId =
    "GRIMWORLD.FRAMEWORK"

Assert-RejectedConfiguration `
    "Duplicate expected package rejected" `
    $Configuration

# 13. Missing expected module directory.

$Configuration = New-TestConfiguration

$Configuration.ExpectedModuleLocations[0].RelativePath =
    "Mods/Nonexistent"

Assert-RejectedConfiguration `
    "Missing expected module location rejected" `
    $Configuration

# 14. Missing protected directory array.

$Configuration = New-TestConfiguration

$Configuration.Remove("ProtectedDirectories")

Assert-RejectedConfiguration `
    "Missing protection array rejected" `
    $Configuration

# 15. Null expected module array.

$Configuration = New-TestConfiguration

$Configuration.ExpectedModuleLocations = $null

Assert-RejectedConfiguration `
    "Null module location array rejected" `
    $Configuration

# 16. Incorrect configuration schema.

$Configuration = New-TestConfiguration

$Configuration.SchemaVersion = 999

Assert-RejectedConfiguration `
    "Unsupported configuration schema rejected" `
    $Configuration

# 17. Correct module location.

Assert-Test `
    "Matching module location accepted" `
    (Test-ExpectedModuleLocation `
        -ExpectedPath $FrameworkPath `
        -ActualPath $FrameworkPath)

# 18. Incorrect module location.

Assert-Test `
    "Incorrect module location rejected" `
    (-not (Test-ExpectedModuleLocation `
        -ExpectedPath $FrameworkPath `
        -ActualPath $CorePath))

# 19. Windows case-insensitive path comparison.

Assert-Test `
    "Case-insensitive Windows path comparison" `
    (Test-ExpectedModuleLocation `
        -ExpectedPath $FrameworkPath `
        -ActualPath $FrameworkPath.ToUpperInvariant())

Write-Host ""
Write-Host "Protection configuration tests: $Passed/19"

if ($Passed -ne 19) {
    throw "Unexpected protection test count."
}

Write-Host "[PASS] Protection configuration tests completed."
Write-Host "Synthetic test evidence: $TestRoot"
