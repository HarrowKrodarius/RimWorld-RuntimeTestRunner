# Read-only historical outcome and completion validation.
# Caller holds the operation lock; load BackupHistoricalProvenance first.
function Get-BackupHistoricalExpectedOutcome {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    $P=Get-BackupHistoricalProvenance $Root $RunsRoot $RunId
    $I=Get-BackupHistoricalIntent $Root $RunsRoot $RunId
    $Parsed=Read-BackupAcceptanceReport $RunsRoot $RunId -Historical
    if ($Parsed.AcceptanceSha256 -cne $I.Evidence.AcceptanceSha256) { throw 'Historical acceptance digest mismatch.' }
    if (Test-Path -LiteralPath (Resolve-BackupStorePath $Root ('References/'+$RunId+'.interrupted.json'))) { throw 'Historical import conflicts with interruption record.' }
    return [ordered]@{SchemaVersion=1;StoreId=$P.StoreId;RunId=$RunId;SnapshotId=$P.SnapshotId;AcceptanceSha256=$Parsed.AcceptanceSha256;CompletedUtc=$P.OriginalCompletedUtc;RunOutcome=$P.OriginalOutcome;ForcedShutdown=$Parsed.Report.ForcedShutdown}
}
function Get-BackupHistoricalOutcome {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    $Expected=Get-BackupHistoricalExpectedOutcome $Root $RunsRoot $RunId
    $Record=Read-BackupLifecycleJson $Root ('References/'+$RunId+'.outcome.json')
    Assert-BackupFields $Record @($Expected.Keys)
    if ((Get-BackupCanonicalJson $Record) -cne (Get-BackupCanonicalJson $Expected)) { throw 'Historical outcome evidence mismatch.' }
    return $Record
}
function Get-BackupHistoricalCompletion {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    $Outcome=Get-BackupHistoricalOutcome $Root $RunsRoot $RunId
    $P=Get-BackupHistoricalProvenance $Root $RunsRoot $RunId
    $Record=Read-BackupLifecycleJson $Root ('Transactions/'+$RunId+'.import.complete.json')
    Assert-BackupFields $Record @('SchemaVersion','StoreId','RunId','SnapshotId','CompletedUtc','ImportIntentSha256','ProvenanceSha256','OutcomeSha256')
    Assert-BackupLifecycleIdentity $Record $RunId
    if ($Record.StoreId -isnot [string] -or $Record.StoreId -cne $P.StoreId -or $Record.SnapshotId -cne $P.SnapshotId) { throw 'Historical completion identity mismatch.' }
    if ((Get-BackupHistoricalUtc $Record.CompletedUtc) -lt (Get-BackupHistoricalUtc $P.ImportedUtc)) { throw 'Historical completion chronology mismatch.' }
    $Expected=[ordered]@{SchemaVersion=1;StoreId=$P.StoreId;RunId=$RunId;SnapshotId=$P.SnapshotId;CompletedUtc=$Record.CompletedUtc;ImportIntentSha256=(Get-BackupHistoricalRecordDigest $Root ('Transactions/'+$RunId+'.import.json'));ProvenanceSha256=(Get-BackupHistoricalRecordDigest $Root ('References/'+$RunId+'.historical.json'));OutcomeSha256=(Get-BackupHistoricalRecordDigest $Root ('References/'+$RunId+'.outcome.json'))}
    if ((Get-BackupCanonicalJson $Record) -cne (Get-BackupCanonicalJson $Expected)) { throw 'Historical completion digest mismatch.' }
    $State=Get-BackupTransactionState $Root $RunId
    $State.RunOutcome=$Outcome.RunOutcome
    $State | Add-Member -NotePropertyName ForcedShutdown -NotePropertyValue $Outcome.ForcedShutdown
    $State | Add-Member -NotePropertyName Origin -NotePropertyValue 'HistoricalFullBackup'
    return $State
}
