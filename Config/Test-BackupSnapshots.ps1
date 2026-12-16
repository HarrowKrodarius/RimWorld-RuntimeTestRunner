# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'BackupStore.ps1')
. (Join-Path $PSScriptRoot 'BackupObjects.ps1')
. (Join-Path $PSScriptRoot 'BackupSnapshots.ps1')
$Parent = Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot = Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Store = Join-Path $TestRoot 'Store'
$Config = Join-Path $TestRoot 'Config'
$Saves = Join-Path $TestRoot 'Saves'
$null = Initialize-BackupStore $Store
New-Item -ItemType Directory -Path (Join-Path $Config 'Empty'),$Saves -Force | Out-Null
$A = Join-Path $Config 'a.txt'
$B = Join-Path $Saves 'b.txt'
[IO.File]::WriteAllText($A,'one')
[IO.File]::WriteAllText($B,'one')
$script:Passed = 0
function Assert-Test([string]$Name,[bool]$Condition) {
    if (-not $Condition) { throw "Test failed: $Name" }
    $script:Passed++
    Write-Host "[PASS] $Name"
}
function Assert-Reason([string]$Name,[scriptblock]$Operation,[string]$Reason) {
    $Message = ''
    try { $null = & $Operation } catch { $Message = $_.Exception.Message }
    Assert-Test $Name ($Message -like $Reason)
}
function New-Id { return [Guid]::NewGuid().ToString('N') }
function Get-Count([string]$Relative) {
    return @(Get-ChildItem -LiteralPath (Join-Path $Store $Relative) -File -Recurse).Count
}
$CM = @(Get-BackupSourceTree $Config)
$SM = @(Get-BackupSourceTree $Saves)
$Id1 = New-Id
$First = New-BackupSnapshot $Store $Id1 $Config $CM $Saves $SM
$Snapshot = Join-Path $Store ('Snapshots/'+$First.SnapshotId+'.json')
Assert-Test 'Snapshot published' ([IO.File]::Exists($Snapshot))
Assert-Test 'Snapshot ID matches file digest' ((Get-FileHash -LiteralPath $Snapshot -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $First.SnapshotId)
$Parsed = Get-Content -LiteralPath $Snapshot -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-Test 'Empty directory represented' ($Parsed.Roots[0].Directories -ccontains 'Empty')
Assert-Test 'Two roots represented' ($Parsed.Roots.Count -eq 2)
Assert-Test 'Shared content stored once' ((Get-Count 'Objects') -eq 1)
Assert-Test 'Pending reference published' ($First.RunOutcome -ceq 'Pending' -and [IO.File]::Exists((Join-Path $Store ('References/'+$Id1+'.json'))))
Assert-Test 'Transaction completion recorded' ([IO.File]::Exists((Join-Path $Store ('Transactions/'+$Id1+'.complete.json'))))
$Reverse = [string[]]$CM.Clone()
[Array]::Reverse($Reverse)
$Second = New-BackupSnapshot $Store (New-Id) $Config $Reverse $Saves $SM
Assert-Test 'Order-independent snapshot reuse' ($Second.SnapshotId -ceq $First.SnapshotId)
Assert-Test 'Distinct run references' ((Get-Count 'References') -eq 2)
Assert-Test 'One immutable snapshot after reuse' ((Get-Count 'Snapshots') -eq 1)
Assert-Reason 'Duplicate run rejected' { New-BackupSnapshot $Store $Id1 $Config $CM $Saves $SM } '*already has recovery state*'
Assert-Reason 'Duplicate manifest path rejected' { ConvertTo-BackupSnapshotRoot 'original-config' $Config @($CM+$CM[0]) } '*Duplicate manifest path*'
Assert-Reason 'Invalid run ID rejected' { New-BackupSnapshot $Store '../bad' $Config $CM $Saves $SM } '*Invalid backup run identifier*'
Assert-Reason 'Overlapping source rejected' { New-BackupSnapshot $Store (New-Id) $Config $CM $Config $CM } '*must not overlap*'
[IO.File]::WriteAllText($A,'two')
$FailedId = New-Id
Assert-Reason 'Changed source rejected' { New-BackupSnapshot $Store $FailedId $Config $CM $Saves $SM } '*source digest mismatch*'
Assert-Test 'Interrupted transaction retained' ([IO.File]::Exists((Join-Path $Store ('Transactions/'+$FailedId+'.json'))) -and -not [IO.File]::Exists((Join-Path $Store ('Transactions/'+$FailedId+'.complete.json'))))
Assert-Test 'Failed transaction has no run reference' (-not [IO.File]::Exists((Join-Path $Store ('References/'+$FailedId+'.json'))))
$CM = @(Get-BackupSourceTree $Config)
$Third = New-BackupSnapshot $Store (New-Id) $Config $CM $Saves $SM
Assert-Test 'Changed content creates new snapshot' ($Third.SnapshotId -cne $First.SnapshotId)
Assert-Test 'Unchanged content reused across snapshots' ((Get-Count 'Objects') -eq 2)
$Extra = Join-Path $Config 'extra.txt'
[IO.File]::WriteAllText($Extra,'extra')
Assert-Reason 'Unexpected source file rejected' { New-BackupSnapshot $Store (New-Id) $Config $CM $Saves $SM } '*source manifest mismatch*'
Assert-Test 'Failed operations did not publish snapshots' ((Get-Count 'Snapshots') -eq 2)
Write-Host "Snapshot tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 21) { throw 'Unexpected snapshot test count.' }
