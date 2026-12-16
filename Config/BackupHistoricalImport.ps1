# Caller must hold the shared operation lock. No cleanup or live restore.
# Load historical completion and its dependencies first.
function Import-BackupHistoricalRun {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    Assert-BackupRunId $RunId
    $Root=Assert-BackupPathSafe $Root
    $RunsRoot=Assert-BackupPathSafe $RunsRoot
    $Store=Read-BackupStore $Root
    $IR='Transactions/'+$RunId+'.import.json'
    $PR='References/'+$RunId+'.historical.json'
    $OR='References/'+$RunId+'.outcome.json'
    $CR='Transactions/'+$RunId+'.import.complete.json'
    if (Test-Path -LiteralPath (Resolve-BackupStorePath $Root $CR)) {
        return (Get-BackupHistoricalCompletion $Root $RunsRoot $RunId)
    }
    foreach ($Rel in @($IR,$PR,$OR,('Transactions/'+$RunId+'.json'),('Transactions/'+$RunId+'.complete.json'),('References/'+$RunId+'.json'),('References/'+$RunId+'.interrupted.json'))) {
        if (Test-Path -LiteralPath (Resolve-BackupStorePath $Root $Rel)) { throw 'Existing or incomplete recovery state; historical import refused.' }
    }
    if (Test-Path -LiteralPath (Resolve-BackupStorePath $RunsRoot ($RunId+'/backup-reference.json'))) { throw 'Native reference evidence exists; historical import refused.' }
    $Old=Resolve-BackupStorePath $RunsRoot ($RunId+'/OriginalBackup')
    $Config=Resolve-BackupStorePath $Old 'Config'
    $Saves=Resolve-BackupStorePath $Old 'Saves'
    $CM=@(Get-BackupSourceTree $Config); $SM=@(Get-BackupSourceTree $Saves)
    $Snapshot=[ordered]@{SchemaVersion=1;HashAlgorithm='SHA256';Roots=@((ConvertTo-BackupSnapshotRoot 'original-config' $Config $CM),(ConvertTo-BackupSnapshotRoot 'original-saves' $Saves $SM))}
    $Sid=Get-BackupTextDigest (Get-BackupCanonicalJson $Snapshot)
    $E=Get-BackupHistoricalEvidence $RunsRoot $RunId $Snapshot
    $Started=[DateTime]::UtcNow.ToString('o')
    if ((Get-BackupHistoricalUtc $E.OriginalCompletedUtc) -ge (Get-BackupHistoricalUtc $Started)) { throw 'Historical completion must predate import.' }
    # Reject overlapping trees before publishing intent.
    foreach ($Path in @($Config,$Saves)) {
        $A=$Root.TrimEnd('\'); $B=$Path.TrimEnd('\')
        if ($A -eq $B -or $A.StartsWith($B+'\',[StringComparison]::OrdinalIgnoreCase) -or $B.StartsWith($A+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Backup source and store trees must not overlap.' }
    }
    $I=[ordered]@{SchemaVersion=1;StoreId=$Store.StoreId;RunId=$RunId;SnapshotId=$Sid;Origin='HistoricalFullBackup';StartedUtc=$Started;OriginalCompletedUtc=$E.OriginalCompletedUtc;OriginalOutcome=$E.OriginalOutcome;Evidence=$E.Evidence}
    Write-BackupImmutableText $Root $IR (Get-BackupCanonicalJson $I)
    $Ref=New-BackupSnapshot $Root $RunId $Config $CM $Saves $SM
    if ($Ref.SnapshotId -cne $Sid) { throw 'Historical snapshot identity changed during import.' }
    $null=Get-BackupHistoricalIntent $Root $RunsRoot $RunId
    $P=[ordered]@{SchemaVersion=1;StoreId=$Store.StoreId;RunId=$RunId;SnapshotId=$Sid;Origin='HistoricalFullBackup';ImportedUtc=[DateTime]::UtcNow.ToString('o');ImportIntentSha256=(Get-BackupHistoricalRecordDigest $Root $IR);ReferenceSha256=(Get-BackupHistoricalRecordDigest $Root ('References/'+$RunId+'.json'));OriginalCompletedUtc=$E.OriginalCompletedUtc;OriginalOutcome=$E.OriginalOutcome}
    Write-BackupImmutableText $Root $PR (Get-BackupCanonicalJson $P)
    $O=Get-BackupHistoricalExpectedOutcome $Root $RunsRoot $RunId
    Write-BackupImmutableText $Root $OR (Get-BackupCanonicalJson $O)
    $null=Get-BackupHistoricalOutcome $Root $RunsRoot $RunId
    $C=[ordered]@{SchemaVersion=1;StoreId=$Store.StoreId;RunId=$RunId;SnapshotId=$Sid;CompletedUtc=[DateTime]::UtcNow.ToString('o');ImportIntentSha256=(Get-BackupHistoricalRecordDigest $Root $IR);ProvenanceSha256=(Get-BackupHistoricalRecordDigest $Root $PR);OutcomeSha256=(Get-BackupHistoricalRecordDigest $Root $OR)}
    if ((Get-BackupHistoricalUtc $C.CompletedUtc) -lt (Get-BackupHistoricalUtc $P.ImportedUtc)) { throw 'Historical completion chronology mismatch.' }
    Write-BackupImmutableText $Root $CR (Get-BackupCanonicalJson $C)
    return (Get-BackupHistoricalCompletion $Root $RunsRoot $RunId)
}
