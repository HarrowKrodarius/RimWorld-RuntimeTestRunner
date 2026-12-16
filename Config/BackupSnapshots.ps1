# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
# Load BackupStore.ps1 and BackupObjects.ps1 first.
# Caller must hold the shared operation lock before production use.

function Get-BackupCanonicalJson {
    param($Value)
    return (ConvertTo-Json -InputObject $Value -Depth 20 -Compress)
}

function Get-BackupTextDigest {
    param([string]$Text)
    $Utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $Stream = New-Object System.IO.MemoryStream(,$Utf8.GetBytes($Text))
    try { return Get-BackupStreamHash $Stream }
    finally { $Stream.Dispose() }
}

function Write-BackupImmutableText {
    param([string]$Root,[string]$RelativePath,[string]$Text)
    $Destination = Resolve-BackupStorePath $Root $RelativePath
    $Temporary = Resolve-BackupStorePath $Root ('Transactions/Metadata.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    $Utf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $Bytes = $Utf8.GetBytes($Text)
    $Stream = [IO.File]::Open($Temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $Stream.Write($Bytes, 0, $Bytes.Length)
        $Stream.Flush($true)
    }
    finally { $Stream.Dispose() }
    $Destination = Resolve-BackupStorePath $Root $RelativePath
    [IO.File]::Move($Temporary, $Destination)
}

function Get-BackupSourceTree {
    param([string]$Source)
    $Source = Assert-BackupPathSafe $Source
    if (-not [IO.Directory]::Exists($Source)) { throw 'Backup source tree missing.' }
    $Entries = New-Object 'System.Collections.Generic.List[string]'
    $Stack = New-Object 'System.Collections.Generic.Stack[string]'
    $Stack.Push($Source)
    while ($Stack.Count -gt 0) {
        $Directory = Assert-BackupPathSafe ($Stack.Pop())
        foreach ($Entry in Get-ChildItem -LiteralPath $Directory -Force -ErrorAction Stop) {
            $Path = Assert-BackupPathSafe $Entry.FullName
            $Relative = $Path.Substring($Source.TrimEnd('\').Length + 1).Replace('\','/')
            if ($Entry.PSIsContainer) {
                $Entries.Add("DIR`t$Relative")
                $Stack.Push($Path)
            }
            else {
                $Stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
                try { $Hash = Get-BackupStreamHash $Stream }
                finally { $Stream.Dispose() }
                $Entries.Add("FILE`t$Hash`t$Relative")
            }
        }
    }
    return $Entries.ToArray()
}

function ConvertTo-BackupSnapshotRoot {
    param([string]$Id,[string]$Source,[AllowEmptyCollection()][string[]]$Manifest)
    $Source = Assert-BackupPathSafe $Source
    if (-not [IO.Directory]::Exists($Source)) { throw 'Backup source tree missing.' }
    $Directories = New-Object 'System.Collections.Generic.List[string]'
    $FilePaths = New-Object 'System.Collections.Generic.List[string]'
    $Files = @{}
    $Seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($Row in $Manifest) {
        $Parts = $Row.Split("`t")
        if ($Parts.Count -eq 2 -and $Parts[0] -ceq 'DIR') { $Relative = $Parts[1] }
        elseif ($Parts.Count -eq 3 -and $Parts[0] -ceq 'FILE') {
            $Relative = $Parts[2]
            Assert-BackupObjectHash $Parts[1]
        }
        else { throw 'Invalid integrity manifest row.' }
        if ($Relative.Contains('\')) { throw 'Noncanonical manifest path.' }
        $Path = Resolve-BackupStorePath $Source $Relative
        if (-not $Seen.Add($Relative)) { throw 'Duplicate manifest path.' }
        if ($Parts[0] -ceq 'DIR') {
            if (-not [IO.Directory]::Exists($Path)) { throw 'Manifest directory missing.' }
            $Directories.Add($Relative)
        }
        else {
            if (-not [IO.File]::Exists($Path)) { throw 'Manifest file missing.' }
            $FilePaths.Add($Relative)
            $Files[$Relative] = [ordered]@{
                RelativePath = $Relative
                Sha256 = $Parts[1]
                Length = [long](Get-Item -LiteralPath $Path -Force -ErrorAction Stop).Length
            }
        }
    }
    $Dirs = $Directories.ToArray()
    $Paths = $FilePaths.ToArray()
    [Array]::Sort($Dirs, [StringComparer]::Ordinal)
    [Array]::Sort($Paths, [StringComparer]::Ordinal)
    $OrderedFiles = @(foreach ($Path in $Paths) { $Files[$Path] })
    return [ordered]@{ Id=$Id; Directories=@($Dirs); Files=$OrderedFiles }
}

function Assert-BackupSourceManifest {
    param([string]$Source,[AllowEmptyCollection()][string[]]$Manifest)
    [string[]]$Expected = @($Manifest)
    [string[]]$Actual = @(Get-BackupSourceTree $Source)
    # Clone before sorting so callers' original evidence is not reordered.
    $Expected = [string[]]$Expected.Clone()
    [Array]::Sort($Expected, [StringComparer]::Ordinal)
    [Array]::Sort($Actual, [StringComparer]::Ordinal)
    if (($Expected -join "`n") -cne ($Actual -join "`n")) {
        throw 'Backup source manifest mismatch.'
    }
}

function New-BackupSnapshot {
    param(
        [string]$Root,[string]$RunId,
        [string]$ConfigSource,[AllowEmptyCollection()][string[]]$ConfigManifest,
        [string]$SavesSource,[AllowEmptyCollection()][string[]]$SavesManifest
    )
    if ($RunId -cnotmatch '\A[0-9a-f]{32}\z') { throw 'Invalid backup run identifier.' }
    $Root = Assert-BackupPathSafe $Root
    $Store = Read-BackupStore $Root
    $ConfigSource = Assert-BackupPathSafe $ConfigSource
    $SavesSource = Assert-BackupPathSafe $SavesSource
    $Locations = @($Root,$ConfigSource,$SavesSource)
    for ($i=0; $i -lt $Locations.Count; $i++) {
        for ($j=$i+1; $j -lt $Locations.Count; $j++) {
            $A = $Locations[$i].TrimEnd('\')
            $B = $Locations[$j].TrimEnd('\')
            if ($A -eq $B -or $A.StartsWith($B+'\',[StringComparison]::OrdinalIgnoreCase) -or
                $B.StartsWith($A+'\',[StringComparison]::OrdinalIgnoreCase)) {
                throw 'Backup source and store trees must not overlap.'
            }
        }
    }
    $ReferencePath = 'References/' + $RunId + '.json'
    $TransactionPath = 'Transactions/' + $RunId + '.json'
    $CompletionPath = 'Transactions/' + $RunId + '.complete.json'
    foreach ($Relative in @($ReferencePath,$TransactionPath,$CompletionPath)) {
        if (Test-Path -LiteralPath (Resolve-BackupStorePath $Root $Relative)) {
            throw 'Backup run identifier already has recovery state.'
        }
    }
    $Config = ConvertTo-BackupSnapshotRoot 'original-config' $ConfigSource $ConfigManifest
    $Saves = ConvertTo-BackupSnapshotRoot 'original-saves' $SavesSource $SavesManifest
    $Snapshot = [ordered]@{ SchemaVersion=1; HashAlgorithm='SHA256'; Roots=@($Config,$Saves) }
    $Text = Get-BackupCanonicalJson $Snapshot
    $SnapshotId = Get-BackupTextDigest $Text
    $SnapshotPath = 'Snapshots/' + $SnapshotId + '.json'
    $Transaction = [ordered]@{
        SchemaVersion=1; StoreId=$Store.StoreId; RunId=$RunId; SnapshotId=$SnapshotId
        CreatedUtc=[DateTime]::UtcNow.ToString('o'); Snapshot=$Snapshot
    }
    Write-BackupImmutableText $Root $TransactionPath (Get-BackupCanonicalJson $Transaction)
    foreach ($Pair in @(@{Source=$ConfigSource; Tree=$Config},@{Source=$SavesSource; Tree=$Saves})) {
        foreach ($File in $Pair.Tree.Files) {
            $SourcePath = Resolve-BackupStorePath $Pair.Source $File.RelativePath
            $null = Add-BackupObject $Root $SourcePath $File.Sha256 $File.Length
        }
    }
    Assert-BackupSourceManifest $ConfigSource $ConfigManifest
    Assert-BackupSourceManifest $SavesSource $SavesManifest
    foreach ($Tree in $Snapshot.Roots) {
        foreach ($File in $Tree.Files) { Assert-BackupObject $Root $File.Sha256 $File.Length }
    }
    $Existing = Resolve-BackupStorePath $Root $SnapshotPath
    if (Test-Path -LiteralPath $Existing) {
        if ([IO.File]::ReadAllText($Existing) -cne $Text -or
            (Get-FileHash -LiteralPath $Existing -Algorithm SHA256).Hash.ToLowerInvariant() -cne $SnapshotId) {
            throw 'Existing snapshot content mismatch.'
        }
    }
    else { Write-BackupImmutableText $Root $SnapshotPath $Text }
    $Reference = [ordered]@{
        SchemaVersion=1; StoreId=$Store.StoreId; RunId=$RunId; SnapshotId=$SnapshotId
        CreatedUtc=[DateTime]::UtcNow.ToString('o'); RunOutcome='Pending'; Pinned=$false
    }
    Write-BackupImmutableText $Root $ReferencePath (Get-BackupCanonicalJson $Reference)
    $Complete = [ordered]@{ SchemaVersion=1; RunId=$RunId; SnapshotId=$SnapshotId; CompletedUtc=[DateTime]::UtcNow.ToString('o') }
    Write-BackupImmutableText $Root $CompletionPath (Get-BackupCanonicalJson $Complete)
    return [PSCustomObject]$Reference
}
