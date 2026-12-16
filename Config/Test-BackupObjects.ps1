# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'BackupStore.ps1')
. (Join-Path $PSScriptRoot 'BackupObjects.ps1')
$Parent = Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot = Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Store = Join-Path $TestRoot 'Store'
$null = Initialize-BackupStore $Store
$script:Passed = 0
function Assert-Test {
    param([string]$Name,[bool]$Condition)
    if (-not $Condition) { throw "Test failed: $Name" }
    $script:Passed++
    Write-Host "[PASS] $Name"
}
function Assert-Reason {
    param([string]$Name,[scriptblock]$Operation,[string]$Reason)
    $Message = ''
    try { $null = & $Operation } catch { $Message = $_.Exception.Message }
    Assert-Test $Name ($Message -like $Reason)
}
function Digest([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
$A = Join-Path $TestRoot 'a.txt'
$B = Join-Path $TestRoot 'b.txt'
[IO.File]::WriteAllBytes($A, [byte[]]@(1,2,3))
[IO.File]::WriteAllBytes($B, [byte[]]@(1,2,3))
$Hash = Digest $A
$First = Add-BackupObject $Store $A $Hash 3
$Object = Get-BackupObjectPath $Store $Hash
Assert-Test 'New object published' ($First.Created -and [IO.File]::Exists($Object))
Assert-Test 'Published bytes verified independently' ((Digest $Object) -ceq $Hash)
$Second = Add-BackupObject $Store $B $Hash 3
Assert-Test 'Identical source reuses object' (-not $Second.Created)
Assert-Test 'Exactly one physical object' (@(Get-ChildItem -LiteralPath (Join-Path $Store 'Objects') -File -Recurse).Count -eq 1)
[IO.File]::WriteAllBytes($B, [byte[]]@(4,5,6))
Assert-Test 'Changing source does not change object' ((Digest $Object) -ceq $Hash)
Assert-Reason 'Wrong source hash rejected even on reuse' { Add-BackupObject $Store $B $Hash 3 } '*source digest mismatch*'
Assert-Reason 'Wrong source length rejected' { Add-BackupObject $Store $A $Hash 4 } '*source length mismatch*'
Assert-Reason 'Invalid object identifier rejected' { Get-BackupObjectPath $Store '../bad' } '*Invalid backup object SHA256*'
$Other = Digest $B
Assert-Reason 'Missing object rejected' { Assert-BackupObject $Store $Other 3 } '*object missing*'
$null = Add-BackupObject $Store $B $Other 3
Assert-Test 'Changed content creates a distinct object' (@(Get-ChildItem -LiteralPath (Join-Path $Store 'Objects') -File -Recurse).Count -eq 2)
$Empty = Join-Path $TestRoot 'empty.txt'
[IO.File]::WriteAllBytes($Empty, [byte[]]@())
$EmptyHash = Digest $Empty
$null = Add-BackupObject $Store $Empty $EmptyHash 0
Assert-Test 'Empty file stored' ([IO.File]::Exists((Get-BackupObjectPath $Store $EmptyHash)))
Assert-Test 'Successful staging leaves no temporary files' (@(Get-ChildItem -LiteralPath (Join-Path $Store 'Transactions') -Force).Count -eq 0)
# Deliberate corruption of a synthetic object only.
[IO.File]::WriteAllBytes($Object, [byte[]]@(9,9,9))
$CorruptHash = Digest $Object
Assert-Reason 'Same-length corruption rejected' { Add-BackupObject $Store $A $Hash 3 } '*object digest mismatch*'
Assert-Test 'Corrupted object not overwritten' ((Digest $Object) -ceq $CorruptHash)
Assert-Reason 'Source inside store rejected' { Add-BackupObject $Store $Object $Hash 3 } '*source must be outside*'
[IO.File]::WriteAllBytes($Object, [byte[]]@(9))
Assert-Reason 'Truncated object rejected' { Assert-BackupObject $Store $Hash 3 } '*object length mismatch*'
Write-Host "Object storage tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 16) { throw 'Unexpected object test count.' }
