# GrimWorld RuntimeTestRunner
# Author: Harrow Krodarius
#
# Tests integrity helpers without launching RimWorld.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RunnerDirectory = Split-Path -Parent $PSScriptRoot

. (Join-Path $PSScriptRoot "ProtectionSettings.ps1")

$RunnerPath = Join-Path `
    $RunnerDirectory `
    "Run-RuntimeTest.ps1"

$Tokens = $null
$Errors = $null

$Ast = [System.Management.Automation.Language.Parser]::ParseFile(
    $RunnerPath,
    [ref]$Tokens,
    [ref]$Errors
)

if (@($Errors).Count -gt 0) {
    throw "Runtime runner contains syntax errors."
}

Write-Host "=== LOAD ACTUAL RUNNER INTEGRITY HELPERS ==="

$FunctionNames = @(
    "Assert-Condition",
    "Write-Utf8File",
    "Get-FileDigest",
    "Get-TreeManifest",
    "Test-ManifestEqual",
    "Save-TreeManifest",
    "Backup-ProtectedDirectory"
)

foreach ($Name in $FunctionNames) {

    $Matches = @(
        $Ast.FindAll(
            {
                param($Node)

                $Node -is
                    [System.Management.Automation.Language.FunctionDefinitionAst]
            },
            $true
        ) |
        Where-Object { $_.Name -eq $Name }
    )

    if ($Matches.Count -ne 1) {
        throw "Expected one function definition: $Name"
    }

    $Definition = [scriptblock]::Create(
        $Matches[0].Extent.Text
    )

    . $Definition

    Write-Host "[PASS] Loaded helper: $Name"
}

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$TestRoot = Join-Path `
    $RunnerDirectory `
    ("Local/IntegrityTests/" + [Guid]::NewGuid().ToString("N"))

$Original = Join-Path $TestRoot "Original"
$Backup = Join-Path $TestRoot "Backup"

$Nested = Join-Path $Original "Nested"
$Empty = Join-Path $Original "Empty"

foreach ($Path in @($Original, $Nested, $Empty)) {

    New-Item `
        -ItemType Directory `
        -Path $Path `
        -Force |
        Out-Null
}

$FirstFile = Join-Path $Original "First.txt"
$SecondFile = Join-Path $Nested "Second.txt"
$AddedFile = Join-Path $Original "Added.txt"

[System.IO.File]::WriteAllText(
    $FirstFile,
    "Original content",
    $Utf8NoBom
)

[System.IO.File]::WriteAllText(
    $SecondFile,
    "Nested content",
    $Utf8NoBom
)

$script:Passed = 0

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

Write-Host ""
Write-Host "=== VERIFY DIRECTORY INTEGRITY BEHAVIOR ==="

$Before = @(
    Save-TreeManifest `
        $Original `
        (Join-Path $TestRoot "before.txt")
)

# 1. Complete baseline inventory.

Assert-Test `
    "Baseline includes files and directories" `
    ($Before.Count -eq 4)

# 2. Unmodified directory.

Assert-Test `
    "Unchanged directory accepted" `
    (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Original))

# 3. Verified recovery backup.

Backup-ProtectedDirectory `
    $Original `
    $Backup `
    $Before

Assert-Test `
    "Recovery backup matches original baseline" `
    (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Backup))

# 4. Modified file.

[System.IO.File]::WriteAllText(
    $FirstFile,
    "Modified content",
    $Utf8NoBom
)

Assert-Test `
    "Modified file detected" `
    (-not (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Original)))

[System.IO.File]::WriteAllText(
    $FirstFile,
    "Original content",
    $Utf8NoBom
)

# 5. Added file.

[System.IO.File]::WriteAllText(
    $AddedFile,
    "Unexpected file",
    $Utf8NoBom
)

Assert-Test `
    "Added file detected" `
    (-not (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Original)))

Remove-Item -LiteralPath $AddedFile

# 6. Deleted file.

Remove-Item -LiteralPath $SecondFile

Assert-Test `
    "Deleted file detected" `
    (-not (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Original)))

[System.IO.File]::WriteAllText(
    $SecondFile,
    "Nested content",
    $Utf8NoBom
)

# 7. Deleted empty directory.

[System.IO.Directory]::Delete($Empty)

Assert-Test `
    "Deleted empty directory detected" `
    (-not (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Original)))

New-Item `
    -ItemType Directory `
    -Path $Empty |
    Out-Null

# 8. Missing protected root.

$MissingRejected = $false

try {

    $null = Get-TreeManifest `
        (Join-Path $TestRoot "MissingDirectory")
}
catch {

    if ($_.Exception.Message -notlike "Required directory missing:*") {
        throw
    }

    $MissingRejected = $true
}

Assert-Test `
    "Missing protected root rejected" `
    $MissingRejected

# 9. Missing diagnostic installation.

$MissingDiagnosticRejected = $false

try {

    Assert-ProtectionDirectory `
        (Join-Path $TestRoot "MissingDiagnostic")
}
catch {

    if ($_.Exception.Message -notlike "Required protection directory missing:*") {
        throw
    }

    $MissingDiagnosticRejected = $true
}

Assert-Test `
    "Missing diagnostic installation rejected" `
    $MissingDiagnosticRejected

# 10. Simultaneous matching changes must not match baseline.

$DiagnosticSource = Join-Path $TestRoot "DiagnosticSource"
$DiagnosticInstalled = Join-Path $TestRoot "DiagnosticInstalled"

foreach ($Path in @($DiagnosticSource, $DiagnosticInstalled)) {

    New-Item `
        -ItemType Directory `
        -Path $Path |
        Out-Null

    [System.IO.File]::WriteAllText(
        (Join-Path $Path "Diagnostic.txt"),
        "Accepted distribution",
        $Utf8NoBom
    )
}

$DiagnosticBefore = @(
    Get-TreeManifest $DiagnosticSource
)

foreach ($Path in @($DiagnosticSource, $DiagnosticInstalled)) {

    [System.IO.File]::WriteAllText(
        (Join-Path $Path "Diagnostic.txt"),
        "Changed distribution",
        $Utf8NoBom
    )
}

$SourceAfter = @(Get-TreeManifest $DiagnosticSource)
$InstalledAfter = @(Get-TreeManifest $DiagnosticInstalled)

Assert-Test `
    "Matching changes to both diagnostic distributions detected" `
    (
        (Test-ManifestEqual $SourceAfter $InstalledAfter) -and
        (-not (Test-ManifestEqual $DiagnosticBefore $SourceAfter)) -and
        (-not (Test-ManifestEqual $DiagnosticBefore $InstalledAfter))
    )

# 11. Restored synthetic directory matches baseline.

Assert-Test `
    "Restored synthetic directory matches baseline" `
    (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Original))

# 12. Recovery backup remains unchanged.

Assert-Test `
    "Recovery backup remains unchanged" `
    (Test-ManifestEqual `
        $Before `
        @(Get-TreeManifest $Backup))

Write-Host ""
Write-Host "Integrity helper tests: $Passed/12"

if ($Passed -ne 12) {
    throw "Unexpected integrity test count."
}

Write-Host "[PASS] Integrity helper tests completed."
Write-Host "Synthetic test evidence: $TestRoot"
