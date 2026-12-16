# Read-only validation. Caller holds the operation lock.
# Load BackupHistorical and its dependencies first.
function Get-BackupHistoricalRecordDigest {
    param([string]$Root,[string]$Relative)
    $Path=Resolve-BackupStorePath $Root $Relative
    $Stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try { return (Get-BackupStreamHash $Stream) } finally { $Stream.Dispose() }
}
function Get-BackupHistoricalUtc {
    param($Value)
    Assert-BackupMetadataUtc $Value
    return [DateTime]::ParseExact($Value,'o',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
}
function Get-BackupHistoricalIntent {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    Assert-BackupRunId $RunId
    $Store=Read-BackupStore $Root
    $Intent=Read-BackupLifecycleJson $Root ('Transactions/'+$RunId+'.import.json')
    Assert-BackupFields $Intent @('SchemaVersion','StoreId','RunId','SnapshotId','Origin','StartedUtc','OriginalCompletedUtc','OriginalOutcome','Evidence')
    Assert-BackupLifecycleIdentity $Intent $RunId
    if ($Intent.StoreId -isnot [string] -or $Intent.StoreId -cne $Store.StoreId -or $Intent.Origin -isnot [string] -or $Intent.Origin -cne 'HistoricalFullBackup') { throw 'Historical intent identity mismatch.' }
    if ((Get-BackupHistoricalUtc $Intent.OriginalCompletedUtc) -ge (Get-BackupHistoricalUtc $Intent.StartedUtc)) { throw 'Historical completion must predate import.' }
    $State=Get-BackupTransactionState $Root $RunId
    if ($State.TransactionState -cne 'Complete' -or $State.SnapshotId -cne $Intent.SnapshotId) { throw 'Historical intent transaction mismatch.' }
    $Snapshot=Read-BackupSnapshot $Root $State.SnapshotId
    $Actual=Get-BackupHistoricalEvidence $RunsRoot $RunId $Snapshot
    Assert-BackupFields $Intent.Evidence @($Actual.Evidence.Keys)
    if ($Intent.OriginalCompletedUtc -cne $Actual.OriginalCompletedUtc -or $Intent.OriginalOutcome -cne $Actual.OriginalOutcome -or (Get-BackupCanonicalJson $Intent.Evidence) -cne (Get-BackupCanonicalJson $Actual.Evidence)) { throw 'Historical intent evidence mismatch.' }
    return $Intent
}
function Get-BackupHistoricalProvenance {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    $Intent=Get-BackupHistoricalIntent $Root $RunsRoot $RunId
    $Record=Read-BackupLifecycleJson $Root ('References/'+$RunId+'.historical.json')
    Assert-BackupFields $Record @('SchemaVersion','StoreId','RunId','SnapshotId','Origin','ImportedUtc','ImportIntentSha256','ReferenceSha256','OriginalCompletedUtc','OriginalOutcome')
    Assert-BackupLifecycleIdentity $Record $RunId
    foreach ($Field in @('StoreId','SnapshotId','Origin','OriginalCompletedUtc','OriginalOutcome')) {
        if ($Record.$Field -isnot [string] -or $Record.$Field -cne $Intent.$Field) { throw 'Historical provenance identity mismatch.' }
    }
    $Transaction=Read-BackupLifecycleJson $Root ('Transactions/'+$RunId+'.json')
    $Reference=Read-BackupLifecycleJson $Root ('References/'+$RunId+'.json')
    $Complete=Read-BackupLifecycleJson $Root ('Transactions/'+$RunId+'.complete.json')
    $Times=@(Get-BackupHistoricalUtc $Intent.StartedUtc; Get-BackupHistoricalUtc $Transaction.CreatedUtc; Get-BackupHistoricalUtc $Reference.CreatedUtc; Get-BackupHistoricalUtc $Complete.CompletedUtc; Get-BackupHistoricalUtc $Record.ImportedUtc)
    for ($i=1;$i -lt $Times.Count;$i++) { if ($Times[$i] -lt $Times[$i-1]) { throw 'Historical publication chronology mismatch.' } }
    if ($Record.ImportIntentSha256 -cne (Get-BackupHistoricalRecordDigest $Root ('Transactions/'+$RunId+'.import.json')) -or $Record.ReferenceSha256 -cne (Get-BackupHistoricalRecordDigest $Root ('References/'+$RunId+'.json'))) { throw 'Historical provenance digest mismatch.' }
    return $Record
}
