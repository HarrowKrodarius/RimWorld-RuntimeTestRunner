# RimWorld RuntimeTestRunner
# Load BackupReferences and its dependencies first.
# Production callers must hold the shared operation lock.
# Historical mode parses only the three known schemas; it never publishes an outcome.
function Read-BackupAcceptanceReport {
    param([string]$RunsRoot,[string]$RunId,[switch]$Historical)
    Assert-BackupRunId $RunId
    $Path = Resolve-BackupStorePath $RunsRoot ($RunId+'/acceptance.json')
    $Stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        if ($Stream.Length -gt 67108864) { throw 'Acceptance report too large.' }
        $Hash = Get-BackupStreamHash $Stream
        $Stream.Position = 0
        $Reader = New-Object IO.StreamReader($Stream,(New-Object Text.UTF8Encoding($false,$true)),$false)
        try { $Text = $Reader.ReadToEnd() } finally { $Reader.Dispose() }
    } finally { $Stream.Dispose() }
    $Value = ConvertFrom-Json -InputObject $Text -ErrorAction Stop
    if ($Value -isnot [PSCustomObject]) { throw 'Invalid acceptance report object.' }
    $Base = @('RunId','Profile','Check','CompletedUtc','Passed','GameStarted','GameExited','ForcedShutdown','Results')
    $Diagnostics = @('DetectedLogErrorCount','UnexpectedLogErrorCount','KnownLogErrors')
    $Protection = @('ProtectedDirectories','ExpectedModuleLocations')
    $Fields = @($Value.PSObject.Properties.Name)
    $Schema = 'Current'
    $Required = $Base + $Diagnostics + $Protection
    if ($Historical -and $Fields.Count -eq 12) { $Schema = 'LegacyDiagnostics'; $Required = $Base + $Diagnostics }
    elseif ($Historical -and $Fields.Count -eq 9) { $Schema = 'EarlyLegacy'; $Required = $Base }
    Assert-BackupFields $Value $Required
    # Match the runner's Windows PowerShell pretty JSON serialization.
    if ((ConvertTo-Json -InputObject $Value -Depth 40) -cne $Text) { throw 'Noncanonical acceptance report.' }
    if ($Value.RunId -isnot [string] -or $Value.RunId -cne $RunId) { throw 'Acceptance run identity mismatch.' }
    Assert-BackupMetadataUtc $Value.CompletedUtc
    foreach ($Field in @('Passed','GameStarted','GameExited','ForcedShutdown')) {
        if ($Value.$Field -isnot [bool]) { throw 'Invalid acceptance boolean.' }
    }
    foreach ($Field in @('Profile','Check')) {
        if ($Value.$Field -isnot [string] -or [string]::IsNullOrWhiteSpace($Value.$Field)) { throw 'Invalid acceptance profile or check.' }
    }
    foreach ($Field in @('DetectedLogErrorCount','UnexpectedLogErrorCount') | Where-Object { $_ -cin $Required }) {
        if (($Value.$Field -isnot [int] -and $Value.$Field -isnot [long]) -or $Value.$Field -lt 0) { throw 'Invalid acceptance error count.' }
    }
    foreach ($Field in @('KnownLogErrors','ProtectedDirectories','ExpectedModuleLocations','Results') | Where-Object { $_ -cin $Required }) {
        if ($Value.$Field -isnot [array]) { throw 'Invalid acceptance collection.' }
    }
    $Failed = 0
    foreach ($Result in $Value.Results) {
        if ($Result -isnot [PSCustomObject] -or $Result.Passed -isnot [bool]) { throw 'Invalid acceptance result.' }
        if (-not $Result.Passed) { $Failed++ }
    }
    if ($Value.Passed -and (-not $Value.GameStarted -or -not $Value.GameExited -or $Failed -gt 0 -or $Value.Results.Count -eq 0)) { throw 'Contradictory successful acceptance.' }
    return [PSCustomObject]@{ Report=$Value; AcceptanceSha256=$Hash; Schema=$Schema }
}
# Historical records are never native outcome evidence.
function Test-BackupHistoricalState {
    param([string]$Root,[string]$RunId)
    Assert-BackupRunId $RunId
    foreach ($Rel in @(('Transactions/'+$RunId+'.import.json'),('References/'+$RunId+'.historical.json'),('Transactions/'+$RunId+'.import.complete.json'))) {
        if (Test-Path -LiteralPath (Resolve-BackupStorePath $Root $Rel) -ErrorAction Stop) { return $true }
    }
    return $false
}
function Get-BackupAcceptanceOutcome {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    if (Test-BackupHistoricalState $Root $RunId) { throw 'Historical recovery state cannot use native outcome publication.' }
    $State = Get-BackupTransactionState $Root $RunId
    if ($State.TransactionState -cne 'Complete') { throw 'Incomplete backup transaction.' }
    $Store = Read-BackupStore $Root
    $Parsed = Read-BackupAcceptanceReport $RunsRoot $RunId
    $Value = $Parsed.Report
    $Hash = $Parsed.AcceptanceSha256
    $Reference = Read-BackupLifecycleJson $Root ('References/'+$RunId+'.json')
    $ReferenceTime = [DateTime]::ParseExact($Reference.CreatedUtc,'o',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
    $AcceptanceTime = [DateTime]::ParseExact($Value.CompletedUtc,'o',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
    if ($AcceptanceTime -lt $ReferenceTime) { throw 'Acceptance predates reference.' }
    $Outcome = if ($Value.Passed) { 'Passed' } else { 'Failed' }
    return [ordered]@{SchemaVersion=1;StoreId=$Store.StoreId;RunId=$RunId;SnapshotId=$State.SnapshotId;AcceptanceSha256=$Hash;CompletedUtc=$Value.CompletedUtc;RunOutcome=$Outcome;ForcedShutdown=$Value.ForcedShutdown}
}
function Complete-BackupRunReference {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    $Expected = Get-BackupAcceptanceOutcome $Root $RunsRoot $RunId
    $Text = Get-BackupCanonicalJson $Expected
    $Relative = 'References/'+$RunId+'.outcome.json'
    $Path = Resolve-BackupStorePath $Root $Relative
    if (Test-Path -LiteralPath $Path) {
        $Existing = Read-BackupLifecycleJson $Root $Relative
        if ((Get-BackupCanonicalJson $Existing) -cne $Text) { throw 'Conflicting backup outcome evidence.' }
    } else { Write-BackupImmutableText $Root $Relative $Text }
    return [PSCustomObject]$Expected
}
function Get-BackupEffectiveReference {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    if (Test-BackupHistoricalState $Root $RunId) {
        return (Get-BackupHistoricalCompletion $Root $RunsRoot $RunId)
    }
    $State = Get-BackupTransactionState $Root $RunId
    $Relative = 'References/'+$RunId+'.outcome.json'
    if (Test-Path -LiteralPath (Resolve-BackupStorePath $Root $Relative)) {
        $Expected = Get-BackupAcceptanceOutcome $Root $RunsRoot $RunId
        $Existing = Read-BackupLifecycleJson $Root $Relative
        if ((Get-BackupCanonicalJson $Existing) -cne (Get-BackupCanonicalJson $Expected)) { throw 'Conflicting backup outcome evidence.' }
        $State.RunOutcome = $Expected.RunOutcome
        $State | Add-Member -NotePropertyName ForcedShutdown -NotePropertyValue $Expected.ForcedShutdown
    }
    # Retention is deliberately not evaluated here.
    return $State
}
