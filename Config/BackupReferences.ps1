# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
# Load BackupStore, BackupObjects, BackupSnapshots
# and BackupRecovery before this component.
# Production callers must hold the shared operation lock.

function Assert-BackupRunId {
    param([string]$RunId)

    if ($RunId -cnotmatch '\A[0-9a-f]{32}\z') {
        throw 'Invalid backup run identifier.'
    }
}

function Assert-BackupMetadataUtc {
    param($Value)

    if ($Value -isnot [string] -or
        $Value -cnotmatch '\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}Z\z') {
        throw 'Invalid backup metadata UTC timestamp.'
    }

    $Parsed = [DateTime]::MinValue

    if (-not [DateTime]::TryParseExact(
        $Value,
        'o',
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind,
        [ref]$Parsed
    )) {
        throw 'Invalid backup metadata UTC timestamp.'
    }

    if ($Parsed.Kind -ne [DateTimeKind]::Utc) {
        throw 'Backup metadata timestamp is not UTC.'
    }
}

function Read-BackupLifecycleJson {
    param(
        [string]$Root,
        [string]$RelativePath
    )

    $Path = Resolve-BackupStorePath $Root $RelativePath

    $Stream = [IO.File]::Open(
        $Path,
        [IO.FileMode]::Open,
        [IO.FileAccess]::Read,
        [IO.FileShare]::Read
    )

    try {
        if ($Stream.Length -gt 67108864) {
            throw 'Backup lifecycle metadata too large.'
        }

        $Encoding = New-Object Text.UTF8Encoding($false,$true)
        $Reader = New-Object IO.StreamReader(
            $Stream,$Encoding,$false
        )

        try {
            $Text = $Reader.ReadToEnd()
        }
        finally {
            $Reader.Dispose()
        }
    }
    finally {
        $Stream.Dispose()
    }

    $Value = ConvertFrom-Json `
        -InputObject $Text `
        -ErrorAction Stop

    if ($Value -isnot [PSCustomObject]) {
        throw 'Invalid lifecycle metadata object.'
    }

    if ((Get-BackupCanonicalJson $Value) -cne $Text) {
        throw 'Noncanonical lifecycle metadata.'
    }

    return $Value
}

function Assert-BackupLifecycleIdentity {
    param(
        $Value,
        [string]$RunId
    )

    if ($Value.SchemaVersion -isnot [int] -or
        $Value.SchemaVersion -ne 1) {
        throw 'Unsupported lifecycle metadata schema.'
    }

    if ($Value.RunId -isnot [string] -or
        $Value.RunId -cne $RunId) {
        throw 'Lifecycle run identity mismatch.'
    }

    if ($Value.SnapshotId -isnot [string]) {
        throw 'Invalid lifecycle snapshot identity.'
    }

    Assert-BackupObjectHash $Value.SnapshotId
}

function Get-BackupTransactionState {
    param(
        [string]$Root,
        [string]$RunId
    )

    Assert-BackupRunId $RunId

    $Root = Assert-BackupPathSafe $Root
    $Store = Read-BackupStore $Root

    $T = 'Transactions/'+$RunId+'.json'
    $R = 'References/'+$RunId+'.json'
    $C = 'Transactions/'+$RunId+'.complete.json'

    $HasTransaction = Test-Path `
        -LiteralPath (Resolve-BackupStorePath $Root $T)

    $HasReference = Test-Path `
        -LiteralPath (Resolve-BackupStorePath $Root $R)

    $HasCompletion = Test-Path `
        -LiteralPath (Resolve-BackupStorePath $Root $C)

    if (-not $HasTransaction) {
        if ($HasReference -or $HasCompletion) {
            throw 'Lifecycle records exist without transaction.'
        }

        throw 'Backup transaction missing.'
    }

    if ($HasCompletion -and -not $HasReference) {
        throw 'Completion exists without backup reference.'
    }

    $Transaction = Read-BackupLifecycleJson $Root $T

    Assert-BackupFields $Transaction @(
        'SchemaVersion','StoreId','RunId',
        'SnapshotId','CreatedUtc','Snapshot'
    )

    Assert-BackupLifecycleIdentity $Transaction $RunId

    if ($Transaction.StoreId -isnot [string] -or
        $Transaction.StoreId -cne $Store.StoreId) {
        throw 'Transaction store identity mismatch.'
    }

    Assert-BackupMetadataUtc $Transaction.CreatedUtc

    $SnapshotText = Get-BackupCanonicalJson `
        $Transaction.Snapshot

    if ((Get-BackupTextDigest $SnapshotText) -cne
        $Transaction.SnapshotId) {
        throw 'Transaction snapshot digest mismatch.'
    }

    $State = 'Incomplete'
    $Pinned = $false

    if ($HasReference) {
        $Reference = Read-BackupLifecycleJson $Root $R

        Assert-BackupFields $Reference @(
            'SchemaVersion','StoreId','RunId',
            'SnapshotId','CreatedUtc','RunOutcome','Pinned'
        )

        Assert-BackupLifecycleIdentity $Reference $RunId
        Assert-BackupMetadataUtc $Reference.CreatedUtc

        if ($Reference.StoreId -isnot [string] -or
            $Reference.StoreId -cne $Store.StoreId -or
            $Reference.SnapshotId -cne $Transaction.SnapshotId) {
            throw 'Reference identity mismatch.'
        }

        if ($Reference.RunOutcome -isnot [string] -or
            $Reference.RunOutcome -cne 'Pending' -or
            $Reference.Pinned -isnot [bool]) {
            throw 'Invalid original backup reference state.'
        }

        $Pinned = $Reference.Pinned

        $Snapshot = Read-BackupSnapshot `
            $Root $Reference.SnapshotId

        if ((Get-BackupCanonicalJson $Snapshot) -cne
            $SnapshotText) {
            throw 'Published snapshot differs from transaction.'
        }

        Assert-BackupSnapshot $Root $Reference.SnapshotId
    }

    if ($HasCompletion) {
        $Completion = Read-BackupLifecycleJson $Root $C

        Assert-BackupFields $Completion @(
            'SchemaVersion','RunId',
            'SnapshotId','CompletedUtc'
        )

        Assert-BackupLifecycleIdentity $Completion $RunId
        Assert-BackupMetadataUtc $Completion.CompletedUtc

        if ($Completion.SnapshotId -cne
            $Transaction.SnapshotId) {
            throw 'Completion snapshot identity mismatch.'
        }

        $State = 'Complete'
    }

    return [PSCustomObject][ordered]@{
        RunId = $RunId
        SnapshotId = $Transaction.SnapshotId
        TransactionState = $State
        HasReference = [bool]$HasReference
        HasCompletion = [bool]$HasCompletion
        RunOutcome = 'Pending'
        Pinned = $Pinned
        CleanupEligible = $false
    }
}
