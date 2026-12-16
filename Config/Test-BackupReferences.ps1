Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Parent=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot=Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$script:Passed=0
function Check([string]$Label,[bool]$Condition) { if (-not $Condition) { throw "Test failed: $Label" }; $script:Passed++; Write-Host "[PASS] $Label" }
function Reject([string]$Label,[scriptblock]$Operation,[string]$Reason) { $Message=''; try { $null=& $Operation } catch { $Message=$_.Exception.Message }; if ($Message -notlike $Reason) { throw "Unexpected rejection for ${Label}: $Message" }; Check $Label $true }
function New-Fixture {
    $Base=Join-Path $TestRoot ([Guid]::NewGuid().ToString('N'))
    $Store=Join-Path $Base 'Store'; $Config=Join-Path $Base 'Config'; $Saves=Join-Path $Base 'Saves'
    New-Item -ItemType Directory -Path $Config,$Saves -Force | Out-Null
    $null=Initialize-BackupStore $Store
    [IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
    $Id=[Guid]::NewGuid().ToString('N')
    $Ref=New-BackupSnapshot $Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
    return [PSCustomObject]@{Store=$Store;Id=$Id;SnapshotId=$Ref.SnapshotId;T=('Transactions/'+$Id+'.json');R=('References/'+$Id+'.json');C=('Transactions/'+$Id+'.complete.json')}
}
function Preserve($F,[string]$Relative) { $Path=Resolve-BackupStorePath $F.Store $Relative; [IO.File]::Move($Path,($Path+'.preserved')) }
function Mutate($F,[string]$Relative,[string]$Field,$Value) {
    $Metadata=Read-BackupLifecycleJson $F.Store $Relative
    $Metadata.$Field=$Value
    Preserve $F $Relative
    Write-BackupImmutableText $F.Store $Relative (Get-BackupCanonicalJson $Metadata)
}
$F=New-Fixture; Preserve $F $F.T
Reject 'Reference without transaction rejected' { Get-BackupTransactionState $F.Store $F.Id } '*without transaction*'
$F=New-Fixture; Preserve $F $F.R
Reject 'Completion without reference rejected' { Get-BackupTransactionState $F.Store $F.Id } '*without backup reference*'
$F=New-Fixture; Mutate $F $F.T 'StoreId' ([Guid]::NewGuid().ToString('N'))
Reject 'Wrong transaction store rejected' { Get-BackupTransactionState $F.Store $F.Id } '*store identity mismatch*'
$F=New-Fixture; Mutate $F $F.T 'RunId' ([Guid]::NewGuid().ToString('N'))
Reject 'Wrong transaction run rejected' { Get-BackupTransactionState $F.Store $F.Id } '*run identity mismatch*'
$F=New-Fixture; Mutate $F $F.T 'SnapshotId' ('0'*64)
Reject 'Embedded digest mismatch rejected' { Get-BackupTransactionState $F.Store $F.Id } '*snapshot digest mismatch*'
$F=New-Fixture; Mutate $F $F.R 'SnapshotId' ('0'*64)
Reject 'Wrong reference snapshot rejected' { Get-BackupTransactionState $F.Store $F.Id } '*Reference identity mismatch*'
$F=New-Fixture; Mutate $F $F.C 'SnapshotId' ('0'*64)
Reject 'Wrong completion snapshot rejected' { Get-BackupTransactionState $F.Store $F.Id } '*Completion snapshot identity mismatch*'
$F=New-Fixture; Mutate $F $F.R 'Pinned' 'false'
Reject 'Invalid pin type rejected' { Get-BackupTransactionState $F.Store $F.Id } '*Invalid original backup reference state*'
$F=New-Fixture; Mutate $F $F.T 'SchemaVersion' 2
Reject 'Unsupported lifecycle schema rejected' { Get-BackupTransactionState $F.Store $F.Id } '*Unsupported lifecycle metadata schema*'
$F=New-Fixture; Preserve $F ('Snapshots/'+$F.SnapshotId+'.json')
Reject 'Missing published snapshot rejected' { Get-BackupTransactionState $F.Store $F.Id } '*Snapshots*'
$F=New-Fixture; $S=Read-BackupSnapshot $F.Store $F.SnapshotId; $Obj=Get-BackupObjectPath $F.Store $S.Roots[0].Files[0].Sha256
[IO.File]::Move($Obj,($Obj+'.preserved')); [IO.File]::WriteAllText($Obj,'broken')
$Message=''; try { $null=Get-BackupTransactionState $F.Store $F.Id } catch { $Message=$_.Exception.Message }
Check 'Corrupt object rejected' ($Message -match 'digest|hash|integrity')
$F=New-Fixture; Preserve $F $F.R; Preserve $F $F.C
$State=Get-BackupTransactionState $F.Store $F.Id
Check 'Existing snapshot does not complete transaction' ($State.TransactionState -ceq 'Incomplete' -and -not $State.CleanupEligible)
$F=New-Fixture; Mutate $F $F.R 'Pinned' $true
$State=Get-BackupTransactionState $F.Store $F.Id
Check 'Pinned reference remains protected' ($State.Pinned -and -not $State.CleanupEligible)
$Unknown=Join-Path $F.Store 'Transactions/unknown.txt'; [IO.File]::WriteAllText($Unknown,'preserve')
$null=Get-BackupTransactionState $F.Store $F.Id
Check 'Unknown artifact unchanged by inspection' ([IO.File]::ReadAllText($Unknown) -ceq 'preserve')
Write-Host "Reference regression tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 14) { throw 'Unexpected reference test count.' }
