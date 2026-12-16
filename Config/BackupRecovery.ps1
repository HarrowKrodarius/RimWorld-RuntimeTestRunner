# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
# Load BackupStore, BackupObjects and BackupSnapshots first.
# Caller must hold the shared operation lock before production use.

function Assert-BackupFields {
    param($Value,[string[]]$Names)
    if ($Value -isnot [PSCustomObject]) { throw 'Expected JSON object.' }
    $Actual = @($Value.PSObject.Properties.Name)
    if ($Actual.Count -ne $Names.Count) { throw 'Unexpected snapshot fields.' }
    foreach ($Name in $Names) {
        if ($Actual -cnotcontains $Name) { throw 'Unexpected snapshot fields.' }
    }
}

function Read-BackupSnapshot {
    param([string]$Root,[string]$SnapshotId)
    $null = Read-BackupStore $Root
    Assert-BackupObjectHash $SnapshotId
    $Path = Resolve-BackupStorePath $Root ('Snapshots/'+$SnapshotId+'.json')
    $Stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        if ($Stream.Length -gt 67108864) { throw 'Snapshot metadata too large.' }
        if ((Get-BackupStreamHash $Stream) -cne $SnapshotId) { throw 'Snapshot digest mismatch.' }
        $Stream.Position = 0
        $Reader = New-Object IO.StreamReader($Stream,(New-Object Text.UTF8Encoding($false,$true)),$false)
        try { $Text = $Reader.ReadToEnd() } finally { $Reader.Dispose() }
    } finally { $Stream.Dispose() }
    $Value = ConvertFrom-Json -InputObject $Text -ErrorAction Stop
    Assert-BackupFields $Value @('SchemaVersion','HashAlgorithm','Roots')
    if ($Value.SchemaVersion -isnot [int] -or $Value.SchemaVersion -ne 1 -or
        $Value.HashAlgorithm -isnot [string] -or $Value.HashAlgorithm -cne 'SHA256' -or
        $Value.Roots -isnot [array] -or $Value.Roots.Count -ne 2) { throw 'Invalid snapshot schema.' }
    $Trees = @()
    $Ids = @('original-config','original-saves')
    for ($i=0; $i -lt 2; $i++) {
        $Tree = $Value.Roots[$i]
        Assert-BackupFields $Tree @('Id','Directories','Files')
        if ($Tree.Id -isnot [string] -or $Tree.Id -cne $Ids[$i] -or
            $Tree.Directories -isnot [array] -or $Tree.Files -isnot [array]) { throw 'Invalid snapshot root.' }
        $Seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $Dirs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        $DirPaths = New-Object 'System.Collections.Generic.List[string]'
        $FilePaths = New-Object 'System.Collections.Generic.List[string]'
        $Files = @{}
        foreach ($Dir in $Tree.Directories) {
            if ($Dir -isnot [string] -or $Dir.Contains('\')) { throw 'Invalid snapshot path.' }
            foreach ($Segment in $Dir.Split('/')) { Assert-BackupPathSegment $Segment }
            if (-not $Seen.Add($Dir)) { throw 'Duplicate snapshot path.' }
            $null = $Dirs.Add($Dir)
            $DirPaths.Add($Dir)
        }
        foreach ($File in $Tree.Files) {
            Assert-BackupFields $File @('RelativePath','Sha256','Length')
            $Rel = $File.RelativePath
            if ($Rel -isnot [string] -or $Rel.Contains('\')) { throw 'Invalid snapshot path.' }
            foreach ($Segment in $Rel.Split('/')) { Assert-BackupPathSegment $Segment }
            if (-not $Seen.Add($Rel)) { throw 'Duplicate snapshot path.' }
            if ($File.Sha256 -isnot [string]) { throw 'Invalid snapshot hash.' }
            Assert-BackupObjectHash $File.Sha256
            if (($File.Length -isnot [int] -and $File.Length -isnot [long]) -or $File.Length -lt 0) { throw 'Invalid snapshot length.' }
            $FilePaths.Add($Rel)
            $Files[$Rel] = [ordered]@{RelativePath=$Rel;Sha256=$File.Sha256;Length=[long]$File.Length}
        }
        foreach ($Rel in @($DirPaths.ToArray())+@($FilePaths.ToArray())) {
            $Slash = $Rel.LastIndexOf('/')
            if ($Slash -ge 0 -and -not $Dirs.Contains($Rel.Substring(0,$Slash))) { throw 'Missing snapshot parent directory.' }
        }
        $D = $DirPaths.ToArray(); $F = $FilePaths.ToArray()
        [Array]::Sort($D,[StringComparer]::Ordinal)
        [Array]::Sort($F,[StringComparer]::Ordinal)
        $Trees += [ordered]@{Id=$Ids[$i];Directories=@($D);Files=@(foreach ($Rel in $F) { $Files[$Rel] })}
    }
    $Canonical = [ordered]@{SchemaVersion=1;HashAlgorithm='SHA256';Roots=$Trees}
    if ((Get-BackupCanonicalJson $Canonical) -cne $Text) { throw 'Noncanonical snapshot metadata.' }
    return $Canonical
}

function Assert-BackupSnapshot {
    param([string]$Root,[string]$SnapshotId)
    $Snapshot = Read-BackupSnapshot $Root $SnapshotId
    foreach ($Tree in $Snapshot.Roots) {
        foreach ($File in $Tree.Files) { Assert-BackupObject $Root $File.Sha256 $File.Length }
    }
}

function Restore-BackupSnapshotIsolated {
    param([string]$Root,[string]$SnapshotId,[string]$RecoveryId)
    if ($RecoveryId -cnotmatch '\A[0-9a-f]{32}\z') { throw 'Invalid recovery identifier.' }
    $Snapshot = Read-BackupSnapshot $Root $SnapshotId
    $Relative = 'Recovery/'+$RecoveryId
    $Destination = Resolve-BackupStorePath $Root $Relative
    if (Test-Path -LiteralPath $Destination) { throw 'Recovery destination already exists.' }
    Assert-BackupSnapshot $Root $SnapshotId
    New-Item -ItemType Directory -Path $Destination -ErrorAction Stop | Out-Null
    Write-BackupImmutableText $Root ($Relative+'/request.json') (Get-BackupCanonicalJson ([ordered]@{SchemaVersion=1;SnapshotId=$SnapshotId;RecoveryId=$RecoveryId}))
    foreach ($Tree in $Snapshot.Roots) {
        $TreePath = Resolve-BackupStorePath $Root ($Relative+'/'+$Tree.Id)
        New-Item -ItemType Directory -Path $TreePath -ErrorAction Stop | Out-Null
        $Manifest = New-Object 'System.Collections.Generic.List[string]'
        foreach ($Dir in $Tree.Directories) {
            $Target = Resolve-BackupStorePath $TreePath $Dir
            New-Item -ItemType Directory -Path $Target -ErrorAction Stop | Out-Null
            $Manifest.Add("DIR`t$Dir")
        }
        foreach ($File in $Tree.Files) {
            $Source = Get-BackupObjectPath $Root $File.Sha256
            $Target = Resolve-BackupStorePath $TreePath $File.RelativePath
            $InputStream = [IO.File]::Open($Source,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            try {
                if ($InputStream.Length -ne $File.Length -or (Get-BackupStreamHash $InputStream) -cne $File.Sha256) { throw 'Recovery object integrity mismatch.' }
                $InputStream.Position = 0
                $Output = [IO.File]::Open($Target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try { $InputStream.CopyTo($Output); $Output.Flush($true) } finally { $Output.Dispose() }
            } finally { $InputStream.Dispose() }
            $Manifest.Add("FILE`t$($File.Sha256)`t$($File.RelativePath)")
        }
        Assert-BackupSourceManifest $TreePath $Manifest.ToArray()
    }
    Write-BackupImmutableText $Root ($Relative+'/complete.json') (Get-BackupCanonicalJson ([ordered]@{SchemaVersion=1;SnapshotId=$SnapshotId;RecoveryId=$RecoveryId;CompletedUtc=[DateTime]::UtcNow.ToString('o')}))
    return $Destination
}
