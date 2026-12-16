Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupHistorical','BackupHistoricalProvenance','BackupHistoricalCompletion')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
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
    $P=[ordered]@{SchemaVersion=1;StoreId=$StoreId;RunId=$Id;SnapshotId=$Sid;Origin='HistoricalFullBackup';ImportedUtc=[DateTime]::UtcNow.ToString('o');ImportIntentSha256=(Get-BackupHistoricalRecordDigest $Store $IR);ReferenceSha256=(Get-BackupHistoricalRecordDigest $Store ('References/'+$Id+'.json'));OriginalCompletedUtc=$E.OriginalCompletedUtc;OriginalOutcome=$E.OriginalOutcome}
    Write-BackupImmutableText $Store $PR (Get-BackupCanonicalJson $P)
    $OR='References/'+$Id+'.outcome.json'; $CR='Transactions/'+$Id+'.import.complete.json'
    $O=Get-BackupHistoricalExpectedOutcome $Store $Runs $Id
    Check 'Expected historical outcome preserves original date and failure' ($O.RunOutcome -ceq 'Failed' -and $O.CompletedUtc -ceq $Report.CompletedUtc)
    Check 'Expected outcome validation writes nothing' (-not (Test-Path (Join-Path $Store $OR)))
    Reject 'Missing outcome rejected' { Get-BackupHistoricalOutcome $Store $Runs $Id } '*outcome.json*'
    Write-BackupImmutableText $Store $OR (Get-BackupCanonicalJson $O)
    Check 'Published historical outcome verified' ((Get-BackupHistoricalOutcome $Store $Runs $Id).AcceptanceSha256 -ceq $E.Evidence.AcceptanceSha256)
    Reject 'Missing import completion rejected' { Get-BackupHistoricalCompletion $Store $Runs $Id } '*import.complete.json*'
    $C=[ordered]@{SchemaVersion=1;StoreId=$StoreId;RunId=$Id;SnapshotId=$Sid;CompletedUtc=[DateTime]::UtcNow.ToString('o');ImportIntentSha256=(Get-BackupHistoricalRecordDigest $Store $IR);ProvenanceSha256=(Get-BackupHistoricalRecordDigest $Store $PR);OutcomeSha256=(Get-BackupHistoricalRecordDigest $Store $OR)}
    Write-BackupImmutableText $Store $CR (Get-BackupCanonicalJson $C)
    $State=Get-BackupHistoricalCompletion $Store $Runs $Id
    Check 'Completed historical failure remains protected' ($State.RunOutcome -ceq 'Failed' -and $State.Origin -ceq 'HistoricalFullBackup' -and -not $State.CleanupEligible)
    $OP=Resolve-BackupStorePath $Store $OR; $CP=Resolve-BackupStorePath $Store $CR
    $OT=[IO.File]::ReadAllText($OP); $CT=[IO.File]::ReadAllText($CP)
    $O.RunOutcome='Passed'; [IO.File]::WriteAllText($OP,(Get-BackupCanonicalJson $O),$Utf8)
    Reject 'Changed historical outcome rejected' { Get-BackupHistoricalCompletion $Store $Runs $Id } '*outcome evidence mismatch*'
    [IO.File]::WriteAllText($OP,$OT,$Utf8)
    $C.OutcomeSha256=('0'*64); [IO.File]::WriteAllText($CP,(Get-BackupCanonicalJson $C),$Utf8)
    Reject 'Wrong completion digest rejected' { Get-BackupHistoricalCompletion $Store $Runs $Id } '*completion digest mismatch*'
    $C.OutcomeSha256=Get-BackupHistoricalRecordDigest $Store $OR; $C.CompletedUtc=$Report.CompletedUtc; [IO.File]::WriteAllText($CP,(Get-BackupCanonicalJson $C),$Utf8)
    Reject 'Completion chronology enforced' { Get-BackupHistoricalCompletion $Store $Runs $Id } '*completion chronology mismatch*'
    [IO.File]::WriteAllText($CP,$CT,$Utf8)
    $Interruption='References/'+$Id+'.interrupted.json'
    Write-BackupImmutableText $Store $Interruption '{}'
    Reject 'Conflicting interruption rejected' { Get-BackupHistoricalCompletion $Store $Runs $Id } '*conflicts with interruption*'
    [IO.File]::Move((Join-Path $Store $Interruption),(Join-Path $Root 'interruption.preserved.json'))
    Check 'Restored fixture validates' ((Get-BackupHistoricalCompletion $Store $Runs $Id).SnapshotId -ceq $Sid)
}
Write-Host "Historical completion tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 11) { throw 'Unexpected historical completion test count.' }
