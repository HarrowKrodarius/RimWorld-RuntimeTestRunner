Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupHistorical','BackupHistoricalProvenance')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Root=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N')))
$Store=Join-Path $Root 'Store'; $Runs=Join-Path $Root 'Runs'; $Id=[Guid]::NewGuid().ToString('N'); $Dir=Join-Path $Runs $Id; $Old=Join-Path $Dir 'OriginalBackup'; $Config=Join-Path $Old 'Config'; $Saves=Join-Path $Old 'Saves'
New-Item -ItemType Directory -Path $Config,$Saves -Force | Out-Null
$Utf8=New-Object Text.UTF8Encoding($false)
$script:Passed=0
function Check($Name,[bool]$Condition) { if (-not $Condition) { throw "Failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Reject($Name,[scriptblock]$Action,[string]$Pattern) { $Message=''; try { $null=& $Action } catch { $Message=$_.Exception.Message }; if ($Message -notlike $Pattern) { throw "Unexpected rejection for ${Name}: $Message" }; Check $Name $true }
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $null=Initialize-BackupStore $Store
    [IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'test',$Utf8)
    [IO.File]::WriteAllText((Join-Path $Old 'Player-before.log'),'log',$Utf8)
    $CM=@(Get-BackupSourceTree $Config); $SM=@(Get-BackupSourceTree $Saves)
    foreach ($Stage in @('before','after')) {
        [IO.File]::WriteAllLines((Join-Path $Dir ('original-config-'+$Stage+'.txt')),[string[]]$CM,$Utf8)
        [IO.File]::WriteAllLines((Join-Path $Dir ('original-saves-'+$Stage+'.txt')),[string[]]$SM,$Utf8)
    }
    $Names=@('Original configuration and saves backed up and verified','Original configuration unchanged','Original saves unchanged')
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.AddDays(-1).ToString('o');Passed=$false;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;Results=@(foreach ($Name in $Names) { [ordered]@{Name=$Name;Passed=$true;Details='Synthetic'} })}
    [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    $Snapshot=[ordered]@{SchemaVersion=1;HashAlgorithm='SHA256';Roots=@((ConvertTo-BackupSnapshotRoot 'original-config' $Config $CM),(ConvertTo-BackupSnapshotRoot 'original-saves' $Saves $SM))}
    $Sid=Get-BackupTextDigest (Get-BackupCanonicalJson $Snapshot)
    $E=Get-BackupHistoricalEvidence $Runs $Id $Snapshot
    $StoreId=(Read-BackupStore $Store).StoreId
    $I=[ordered]@{SchemaVersion=1;StoreId=$StoreId;RunId=$Id;SnapshotId=$Sid;Origin='HistoricalFullBackup';StartedUtc=[DateTime]::UtcNow.ToString('o');OriginalCompletedUtc=$E.OriginalCompletedUtc;OriginalOutcome=$E.OriginalOutcome;Evidence=$E.Evidence}
    $IR='Transactions/'+$Id+'.import.json'; $PR='References/'+$Id+'.historical.json'
    Write-BackupImmutableText $Store $IR (Get-BackupCanonicalJson $I)
    $Ref=New-BackupSnapshot $Store $Id $Config $CM $Saves $SM
    Check 'Intent matches published snapshot' ((Get-BackupHistoricalIntent $Store $Runs $Id).SnapshotId -ceq $Ref.SnapshotId)
    $P=[ordered]@{SchemaVersion=1;StoreId=$StoreId;RunId=$Id;SnapshotId=$Sid;Origin='HistoricalFullBackup';ImportedUtc=[DateTime]::UtcNow.ToString('o');ImportIntentSha256=(Get-BackupHistoricalRecordDigest $Store $IR);ReferenceSha256=(Get-BackupHistoricalRecordDigest $Store ('References/'+$Id+'.json'));OriginalCompletedUtc=$E.OriginalCompletedUtc;OriginalOutcome=$E.OriginalOutcome}
    Write-BackupImmutableText $Store $PR (Get-BackupCanonicalJson $P)
    Check 'Valid historical provenance' ((Get-BackupHistoricalProvenance $Store $Runs $Id).OriginalOutcome -ceq 'Failed')
    $IP=Resolve-BackupStorePath $Store $IR; $PP=Resolve-BackupStorePath $Store $PR
    $IT=[IO.File]::ReadAllText($IP); $PT=[IO.File]::ReadAllText($PP)
    $P.StoreId=[Guid]::NewGuid().ToString('N'); [IO.File]::WriteAllText($PP,(Get-BackupCanonicalJson $P),$Utf8)
    Reject 'Wrong provenance store rejected' { Get-BackupHistoricalProvenance $Store $Runs $Id } '*identity mismatch*'
    $P.StoreId=$StoreId; $P.ReferenceSha256=('0'*64); [IO.File]::WriteAllText($PP,(Get-BackupCanonicalJson $P),$Utf8)
    Reject 'Wrong reference digest rejected' { Get-BackupHistoricalProvenance $Store $Runs $Id } '*digest mismatch*'
    [IO.File]::WriteAllText($PP,$PT,$Utf8)
    $I.StartedUtc=$I.OriginalCompletedUtc; [IO.File]::WriteAllText($IP,(Get-BackupCanonicalJson $I),$Utf8)
    Reject 'Historical timestamp ordering enforced' { Get-BackupHistoricalIntent $Store $Runs $Id } '*must predate*'
    [IO.File]::WriteAllText($IP,$IT,$Utf8)
    $Log=Join-Path $Old 'Player-before.log'; [IO.File]::WriteAllText($Log,'altered',$Utf8)
    Reject 'Altered original evidence rejected' { Get-BackupHistoricalProvenance $Store $Runs $Id } '*intent evidence mismatch*'
    [IO.File]::WriteAllText($Log,'log',$Utf8)
    $P.ReferenceSha256=Get-BackupHistoricalRecordDigest $Store ('References/'+$Id+'.json'); $P.ImportedUtc=$E.OriginalCompletedUtc; [IO.File]::WriteAllText($PP,(Get-BackupCanonicalJson $P),$Utf8)
    Reject 'Publication chronology enforced' { Get-BackupHistoricalProvenance $Store $Runs $Id } '*chronology mismatch*'
    [IO.File]::WriteAllText($PP,$PT,$Utf8)
    Check 'Native outcome remains unpublished' (-not (Test-Path (Join-Path $Store ('References/'+$Id+'.outcome.json'))))
    Check 'Restored fixture validates' ((Get-BackupHistoricalProvenance $Store $Runs $Id).SnapshotId -ceq $Sid)
}
Write-Host "Historical provenance tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 9) { throw 'Unexpected historical provenance test count.' }
