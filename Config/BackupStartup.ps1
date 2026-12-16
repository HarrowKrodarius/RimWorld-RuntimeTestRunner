# Caller must hold the shared operation lock.
# This guard never deletes, repairs or finalizes evidence.
function Assert-BackupStartupReady {
    param([string]$Root,[string]$RunsRoot)
    $Root=Assert-BackupPathSafe $Root
    $RunsRoot=Assert-BackupPathSafe $RunsRoot
    if (-not (Test-Path -LiteralPath $Root -ErrorAction Stop)) { return }
    $null=Read-BackupStore $Root
    $Ids=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $Snapshots=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $Used=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($Entry in Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop) {
        $null=Assert-BackupPathSafe $Entry.FullName
        if ($Entry.Name -cnotin @('Store.json','Objects','Snapshots','References','Transactions','Recovery')) { throw 'Unknown backup store entry; review required.' }
    }
    foreach ($Category in @('Transactions','References','Snapshots')) {
        $Dir=Resolve-BackupStorePath $Root $Category
        foreach ($Entry in Get-ChildItem -LiteralPath $Dir -Force -ErrorAction Stop) {
            $null=Assert-BackupPathSafe $Entry.FullName
            if ($Entry.PSIsContainer) { throw 'Unexpected lifecycle directory; review required.' }
            if ($Category -ceq 'Snapshots') {
                if ($Entry.Name -cnotmatch '\A([0-9a-f]{64})\.json\z') { throw 'Unknown snapshot artifact; review required.' }
                $null=$Snapshots.Add($Matches[1])
            } else {
                $Pattern=if ($Category -ceq 'Transactions') { '\A([0-9a-f]{32})(?:\.complete|\.import|\.import\.complete)?\.json\z' } else { '\A([0-9a-f]{32})(?:\.outcome|\.interrupted|\.historical)?\.json\z' }
                if ($Entry.Name -cnotmatch $Pattern) { throw 'Unknown lifecycle artifact; review required.' }
                $null=$Ids.Add($Matches[1])
            }
        }
    }
    foreach ($Id in $Ids) {
        $State=Get-BackupEffectiveReference $Root $RunsRoot $Id
        if ($State.TransactionState -cne 'Complete') { throw "Incomplete backup transaction $Id; review required." }
        $Acknowledgment = Get-BackupInterruptionRecord $Root $RunsRoot $Id
        if ($State.RunOutcome -cnotin @('Passed','Failed') -and $null -eq $Acknowledgment) { throw "Pending runtime outcome $Id; review required." }
        $null=$Used.Add($State.SnapshotId)
    }
    foreach ($Id in $Snapshots) {
        if (-not $Used.Contains($Id)) { throw "Unassociated snapshot $Id; review required." }
    }
    $Dir=Resolve-BackupStorePath $Root 'Recovery'
    foreach ($Entry in Get-ChildItem -LiteralPath $Dir -Force -ErrorAction Stop) {
        $null=Assert-BackupPathSafe $Entry.FullName
        if (-not $Entry.PSIsContainer -or $Entry.Name -cnotmatch '\A[0-9a-f]{32}\z') { throw 'Unknown recovery artifact; review required.' }
        $Id=$Entry.Name
        $RequestPath='Recovery/'+$Id+'/request.json'
        $CompletePath='Recovery/'+$Id+'/complete.json'
        foreach ($Rel in @($RequestPath,$CompletePath)) {
            if (-not (Test-Path -LiteralPath (Resolve-BackupStorePath $Root $Rel) -PathType Leaf -ErrorAction Stop)) { throw "Incomplete isolated recovery $Id; review required." }
        }
        $Request=Read-BackupLifecycleJson $Root $RequestPath
        $Complete=Read-BackupLifecycleJson $Root $CompletePath
        Assert-BackupFields $Request @('SchemaVersion','SnapshotId','RecoveryId')
        Assert-BackupFields $Complete @('SchemaVersion','SnapshotId','RecoveryId','CompletedUtc')
        foreach ($Record in @($Request,$Complete)) {
            if ($Record.SchemaVersion -isnot [int] -or $Record.SchemaVersion -ne 1 -or $Record.RecoveryId -isnot [string] -or $Record.RecoveryId -cne $Id -or $Record.SnapshotId -isnot [string]) { throw 'Invalid recovery record identity.' }
            Assert-BackupObjectHash $Record.SnapshotId
        }
        Assert-BackupMetadataUtc $Complete.CompletedUtc
        if ($Request.SnapshotId -cne $Complete.SnapshotId -or -not $Used.Contains($Request.SnapshotId)) { throw 'Recovery snapshot identity mismatch.' }
    }
}

# Complete transactions only. Caller must hold the shared operation lock.
# Acknowledgment records operator review, not runtime acceptance.
function Get-BackupInterruptionEvidence {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    if (Test-BackupHistoricalState $Root $RunId) { throw 'Historical recovery state cannot use native interruption review.' }
    $State=Get-BackupTransactionState $Root $RunId
    if ($State.TransactionState -cne 'Complete') { throw 'Incomplete backup transaction.' }
    $OutcomePath=Resolve-BackupStorePath $Root ('References/'+$RunId+'.outcome.json')
    $AcceptancePath=Resolve-BackupStorePath $RunsRoot ($RunId+'/acceptance.json')
    if ((Test-Path -LiteralPath $OutcomePath -ErrorAction Stop) -or (Test-Path -LiteralPath $AcceptancePath -ErrorAction Stop)) { throw 'Acceptance or outcome exists; interruption acknowledgment refused.' }
    $Reference=Resolve-BackupStorePath $Root ('References/'+$RunId+'.json')
    $Copy=Resolve-BackupStorePath $RunsRoot ($RunId+'/backup-reference.json')
    $Digest=(Get-FileHash -LiteralPath $Reference -Algorithm SHA256).Hash.ToLowerInvariant()
    if ((Get-FileHash -LiteralPath $Copy -Algorithm SHA256).Hash.ToLowerInvariant() -cne $Digest) { throw 'Reference evidence mismatch.' }
    $Store=Read-BackupStore $Root
    return [ordered]@{SchemaVersion=1;StoreId=$Store.StoreId;RunId=$RunId;SnapshotId=$State.SnapshotId;ReferenceSha256=$Digest;Disposition='Interrupted';CleanupEligible=$false}
}
function Get-BackupInterruptionRecord {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    Assert-BackupRunId $RunId
    $Rel='References/'+$RunId+'.interrupted.json'
    if (-not (Test-Path -LiteralPath (Resolve-BackupStorePath $Root $Rel) -ErrorAction Stop)) { return }
    $Record=Read-BackupLifecycleJson $Root $Rel
    $Expected=Get-BackupInterruptionEvidence $Root $RunsRoot $RunId
    Assert-BackupFields $Record (@($Expected.Keys)+@('ReviewedUtc','Reason'))
    Assert-BackupMetadataUtc $Record.ReviewedUtc
    if ($Record.Reason -isnot [string] -or [string]::IsNullOrWhiteSpace($Record.Reason) -or $Record.Reason.Length -gt 1024) { throw 'Invalid interruption review reason.' }
    $Expected['ReviewedUtc']=$Record.ReviewedUtc
    $Expected['Reason']=$Record.Reason
    if ((Get-BackupCanonicalJson $Expected) -cne (Get-BackupCanonicalJson $Record)) { throw 'Conflicting interruption evidence.' }
    return $Record
}
function Confirm-BackupInterruptedRun {
    param([string]$Root,[string]$RunsRoot,[string]$RunId,[string]$Reason)
    if (@(Get-Process -Name RimWorld -ErrorAction SilentlyContinue).Count -gt 0) { throw 'RimWorld must be closed.' }
    if ([string]::IsNullOrWhiteSpace($Reason) -or $Reason.Length -gt 1024) { throw 'Explicit review reason required.' }
    $Expected=Get-BackupInterruptionEvidence $Root $RunsRoot $RunId
    $Existing=Get-BackupInterruptionRecord $Root $RunsRoot $RunId
    if ($null -ne $Existing) {
        if ($Existing.Reason -cne $Reason) { throw 'Conflicting interruption review reason.' }
        return $Existing
    }
    $Expected['ReviewedUtc']=[DateTime]::UtcNow.ToString('O')
    $Expected['Reason']=$Reason
    Write-BackupImmutableText $Root ('References/'+$RunId+'.interrupted.json') (Get-BackupCanonicalJson $Expected)
    return (Get-BackupInterruptionRecord $Root $RunsRoot $RunId)
}
