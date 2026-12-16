# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "BackupStore.ps1")

$RunnerDirectory = Split-Path -Parent $PSScriptRoot

$TestParent = Assert-BackupPathSafe (
    Join-Path $RunnerDirectory "Local/BackupStoreTests"
)

$TestRoot = Join-Path `
    $TestParent `
    ([Guid]::NewGuid().ToString("N"))

New-Item `
    -ItemType Directory `
    -Path $TestRoot `
    -Force |
    Out-Null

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

function Assert-Rejected {
    param(
        [string]$Name,
        [scriptblock]$Operation
    )

    $Rejected = $false

    try {
        $null = & $Operation
    }
    catch {
        $Rejected = $true
    }

    Assert-Test $Name $Rejected
}

$Store = Join-Path $TestRoot "Store"
$First = Initialize-BackupStore $Store

Assert-Test `
    "Store schema initialized" `
    ($First.SchemaVersion -eq 1)

Assert-Test `
    "SHA256 selected" `
    ($First.HashAlgorithm -ceq "SHA256")

$Second = Initialize-BackupStore $Store

Assert-Test `
    "Store identity preserved on initialization" `
    ($First.StoreId -ceq $Second.StoreId)

$Sentinel = Join-Path $Store "Recovery/sentinel.txt"

[System.IO.File]::WriteAllText(
    $Sentinel,
    "Preserved content"
)

$null = Initialize-BackupStore $Store

Assert-Test `
    "Existing store content preserved" `
    ([System.IO.File]::ReadAllText($Sentinel) -ceq
        "Preserved content")

$Valid = Resolve-BackupStorePath `
    $Store "Objects/sha256/example"

Assert-Test `
    "Valid relative object path accepted" `
    ($Valid -eq (
        Join-Path $Store "Objects\sha256\example"
    ))

foreach ($Invalid in @(
    "../outside",
    "Objects/../../outside",
    "C:/outside",
    "Objects//file",
    "Objects/./file",
    "Objects/file.",
    "Objects/file ",
    "Objects/CON.txt",
    "Objects/file:stream"
)) {
    Assert-Rejected `
        "Unsafe relative path rejected: $Invalid" `
        {
            Resolve-BackupStorePath $Store $Invalid
        }
}

$Unknown = Join-Path $TestRoot "Unknown"

New-Item `
    -ItemType Directory `
    -Path $Unknown |
    Out-Null

$UnknownFile = Join-Path $Unknown "unknown.txt"

[System.IO.File]::WriteAllText(
    $UnknownFile,
    "Do not overwrite"
)

Assert-Rejected `
    "Unrecognized nonempty store rejected" `
    {
        Initialize-BackupStore $Unknown
    }

Assert-Test `
    "Unknown store content unchanged" `
    ([System.IO.File]::ReadAllText($UnknownFile) -ceq
        "Do not overwrite")

Assert-Rejected `
    "File used as store root rejected" `
    {
        Initialize-BackupStore $UnknownFile
    }

$Incomplete = Join-Path $TestRoot "Incomplete"

$null = Initialize-BackupStore $Incomplete

[System.IO.Directory]::Delete(
    (Join-Path $Incomplete "Recovery")
)

Assert-Rejected `
    "Incomplete existing store rejected" `
    {
        Initialize-BackupStore $Incomplete
    }

$Corrupt = Join-Path $TestRoot "Corrupt"

$null = Initialize-BackupStore $Corrupt

$CorruptMetadata = Join-Path $Corrupt "Store.json"

[System.IO.File]::WriteAllText(
    $CorruptMetadata,
    "invalid-json"
)

Assert-Rejected `
    "Corrupted metadata rejected" `
    {
        Initialize-BackupStore $Corrupt
    }

Assert-Test `
    "Corrupted metadata not overwritten" `
    ([System.IO.File]::ReadAllText($CorruptMetadata) -ceq
        "invalid-json")


function Assert-Reason {
    param([string]$Name, [scriptblock]$Operation, [string]$Reason)
    $Message = ''
    try { $null = & $Operation }
    catch { $Message = $_.Exception.Message }
    Assert-Test $Name ($Message -like $Reason)
}

$StrictStore = Join-Path $TestRoot 'StrictMetadata'
$null = Initialize-BackupStore $StrictStore
$MetadataFile = Join-Path $StrictStore 'Store.json'
$OriginalMetadata = [IO.File]::ReadAllText($MetadataFile)
foreach ($Case in @(
    @{Name='String schema'; Property='SchemaVersion'; Value='1'; Reason='*schema or property type*'},
    @{Name='Boolean schema'; Property='SchemaVersion'; Value=$true; Reason='*schema or property type*'},
    @{Name='Future schema'; Property='SchemaVersion'; Value=2; Reason='*schema or property type*'},
    @{Name='Wrong hash algorithm'; Property='HashAlgorithm'; Value='sha256'; Reason='*schema or property type*'},
    @{Name='Invalid store ID'; Property='StoreId'; Value='invalid'; Reason='*identifier*'},
    @{Name='Invalid UTC timestamp'; Property='CreatedUtc'; Value='yesterday'; Reason='*timestamp*'},
    @{Name='Unexpected field'; Property='Unknown'; Value=1; Reason='*metadata properties*'}
)) {
    $Candidate = $OriginalMetadata | ConvertFrom-Json
    $Candidate | Add-Member -NotePropertyName $Case.Property -NotePropertyValue $Case.Value -Force
    [IO.File]::WriteAllText($MetadataFile, ($Candidate | ConvertTo-Json))
    Assert-Reason $Case.Name { Initialize-BackupStore $StrictStore } $Case.Reason
}
[IO.File]::WriteAllText($MetadataFile, $OriginalMetadata)
Assert-Test 'Valid metadata still readable' ($null -ne (Read-BackupStore $StrictStore))

foreach ($Invalid in @('relative', 'C:relative', '\\?\C:\example', 'C:\a\..\b')) {
    Assert-Reason "Ambiguous absolute path rejected: $Invalid" { Assert-BackupPathSafe $Invalid } '*backup path*'
}
$Reserved = 'Objects/COM' + [char]0x00B9 + '.txt'
Assert-Reason 'Superscript device name rejected' { Resolve-BackupStorePath $Store $Reserved } '*path segment*'
Assert-Reason 'File ancestor rejected' { Assert-BackupPathSafe (Join-Path $Sentinel 'child') } '*ancestor is not a directory*'
Assert-Reason 'Drive root store rejected' { Initialize-BackupStore ([IO.Path]::GetPathRoot($Store)) } '*drive root*'

$Target = Join-Path $TestRoot 'JunctionTarget'
$Link = Join-Path $TestRoot 'Junction'
New-Item -ItemType Directory -Path $Target | Out-Null
$TargetFile = Join-Path $Target 'sentinel.txt'
[IO.File]::WriteAllText($TargetFile, 'Preserve target')
New-Item -ItemType Junction -Path $Link -Target $Target | Out-Null
try {
    Assert-Reason 'Junction store root rejected' { Initialize-BackupStore $Link } '*reparse point*'
    Assert-Reason 'Junction ancestor rejected' { Assert-BackupPathSafe (Join-Path $Link 'missing/child') } '*reparse point*'
    Assert-Test 'Junction target unchanged' ([IO.File]::ReadAllText($TargetFile) -ceq 'Preserve target')
}
finally {
    # Remove the synthetic junction entry only, never its target.
    [IO.Directory]::Delete($Link)
}

Write-Host ""
Write-Host "Foundation tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"

if ($script:Passed -ne 38) {
    throw "Unexpected foundation test count."
}
