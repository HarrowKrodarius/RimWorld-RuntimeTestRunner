# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius

#region Backup store path protection

function Assert-BackupPathSegment {
    param([string]$Segment)

    if (
        [string]::IsNullOrWhiteSpace($Segment) -or
        $Segment -in @('.', '..') -or
        $Segment.EndsWith('.') -or
        $Segment.EndsWith(' ') -or
        $Segment -match '[:*?"<>|\x00-\x1F]' -or
        $Segment -match '^(CON|PRN|AUX|NUL|COM[1-9\u00B9\u00B2\u00B3]|LPT[1-9\u00B9\u00B2\u00B3]|CONIN\$|CONOUT\$)( *\.|$)'
    ) {
        throw 'Invalid backup path segment.'
    }
}

function Assert-BackupPathSafe {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    # Limit the initial store to ordinary absolute drive paths.
    $Path = $Path.Replace('/', '\')
    if ($Path -notmatch '^[A-Za-z]:\\') {
        throw 'Backup path must be an absolute drive path.'
    }
    $Drive = $Path.Substring(0, 3)
    $Tail = $Path.Substring(3)
    $Segments = @()
    if ($Tail.Length -gt 0) {
        $Segments = @($Tail.Split('\'))
    }
    foreach ($Segment in $Segments) {
        Assert-BackupPathSegment $Segment
    }

    $FullPath = [System.IO.Path]::GetFullPath($Path)
    $Current = $Drive
    $MissingAncestor = $false
    for ($Index = -1; $Index -lt $Segments.Count; $Index++) {
        if ($Index -ge 0) {
            $Current = Join-Path $Current $Segments[$Index]
        }
        if ($MissingAncestor) {
            continue
        }
        try {
            $Attributes = [System.IO.File]::GetAttributes($Current)
        }
        catch {
            $Cause = $_.Exception
            while ($null -ne $Cause.InnerException) {
                $Cause = $Cause.InnerException
            }
            if ($Index -ge 0 -and (
                $Cause -is [System.IO.FileNotFoundException] -or
                $Cause -is [System.IO.DirectoryNotFoundException]
            )) {
                $MissingAncestor = $true
                continue
            }
            throw
        }
        if (($Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Backup path contains a reparse point: $Current"
        }
        if ($Index -lt ($Segments.Count - 1) -and
            ($Attributes -band [System.IO.FileAttributes]::Directory) -eq 0) {
            throw 'Backup path ancestor is not a directory.'
        }
    }
    return $FullPath
}

function Resolve-BackupStorePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root,

        [Parameter(Mandatory = $true)]
        [string]$RelativePath
    )

    $Root = Assert-BackupPathSafe $Root
    $RelativePath = $RelativePath.Replace('\', '/')

    if (
        [System.IO.Path]::IsPathRooted($RelativePath) -or
        $RelativePath -match '[:*?"<>|\x00-\x1F]'
    ) {
        throw "Invalid backup relative path."
    }

    foreach ($Segment in $RelativePath.Split('/')) {
        Assert-BackupPathSegment $Segment
    }

    $Resolved = Assert-BackupPathSafe (
        Join-Path $Root $RelativePath
    )

    $Prefix = $Root.TrimEnd('\', '/') +
        [System.IO.Path]::DirectorySeparatorChar

    if (-not $Resolved.StartsWith(
            $Prefix,
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Backup path escapes store root."
    }

    return $Resolved
}

#endregion

#region Backup store initialization

function Get-BackupStoreDirectories {
    return @(
        "Objects"
        "Objects/sha256"
        "Snapshots"
        "References"
        "Transactions"
        "Recovery"
    )
}

function Read-BackupStore {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    $Root = Assert-BackupPathSafe $Root
    if ($Root -eq [System.IO.Path]::GetPathRoot($Root)) {
        throw 'A drive root cannot be a backup store.'
    }

    $MetadataPath = Resolve-BackupStorePath `
        $Root "Store.json"

    if (-not (
        Test-Path -LiteralPath $MetadataPath -PathType Leaf
    )) {
        throw "Backup store metadata missing."
    }

    $Metadata = Get-Content `
        -LiteralPath $MetadataPath `
        -Encoding UTF8 `
        -Raw |
        ConvertFrom-Json -ErrorAction Stop

    $Required = @('SchemaVersion', 'StoreId', 'HashAlgorithm', 'CreatedUtc')
    if ($Metadata -isnot [PSCustomObject]) {
        throw 'Invalid backup store metadata object.'
    }
    $Names = @($Metadata.PSObject.Properties.Name)
    if ($Names.Count -ne $Required.Count) {
        throw 'Invalid backup store metadata properties.'
    }
    foreach ($Name in $Required) {
        if ($Names -cnotcontains $Name) {
            throw 'Invalid backup store metadata properties.'
        }
    }
    if (
        ($Metadata.SchemaVersion -isnot [int] -and
            $Metadata.SchemaVersion -isnot [long]) -or
        $Metadata.SchemaVersion -ne 1 -or
        $Metadata.HashAlgorithm -isnot [string] -or
        $Metadata.HashAlgorithm -cne 'SHA256' -or
        $Metadata.StoreId -isnot [string] -or
        $Metadata.CreatedUtc -isnot [string]
    ) {
        throw 'Unsupported backup store schema or property type.'
    }
    $Created = [DateTime]::MinValue
    if ($Metadata.CreatedUtc -cnotmatch 'Z$' -or -not [DateTime]::TryParseExact(
        $Metadata.CreatedUtc, 'o',
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind,
        [ref]$Created
    ) -or $Created.Kind -ne [DateTimeKind]::Utc) {
        throw 'Invalid backup store creation timestamp.'
    }

    $StoreId = [Guid]::Empty

    if (-not [Guid]::TryParseExact(
            [string]$Metadata.StoreId,
            "N",
            [ref]$StoreId
        )) {
        throw "Invalid backup store identifier."
    }

    if ($StoreId -eq [Guid]::Empty) {
        throw "Empty backup store identifier."
    }

    foreach ($Relative in Get-BackupStoreDirectories) {
        $Directory = Resolve-BackupStorePath `
            $Root $Relative

        if (-not (
            Test-Path `
                -LiteralPath $Directory `
                -PathType Container
        )) {
            throw "Required backup directory missing: $Relative"
        }
    }

    return $Metadata
}

function Initialize-BackupStore {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    $Root = Assert-BackupPathSafe $Root
    if ($Root -eq [System.IO.Path]::GetPathRoot($Root)) {
        throw 'A drive root cannot be a backup store.'
    }

    if (Test-Path -LiteralPath $Root) {
        if (-not (
            Test-Path -LiteralPath $Root -PathType Container
        )) {
            throw "Backup store root is not a directory."
        }

        $MetadataPath = Resolve-BackupStorePath `
            $Root "Store.json"

        if (Test-Path -LiteralPath $MetadataPath) {
            return Read-BackupStore $Root
        }

        if (@(
            Get-ChildItem `
                -LiteralPath $Root `
                -Force
        ).Count -ne 0) {
            throw "Unrecognized nonempty backup store."
        }
    }
    else {
        New-Item `
            -ItemType Directory `
            -Path $Root `
            -ErrorAction Stop |
            Out-Null
    }

    foreach ($Relative in Get-BackupStoreDirectories) {
        $Directory = Resolve-BackupStorePath `
            $Root $Relative

        New-Item `
            -ItemType Directory `
            -Path $Directory `
            -ErrorAction Stop |
            Out-Null
    }

    $Metadata = [ordered]@{
        SchemaVersion = 1
        StoreId = [Guid]::NewGuid().ToString("N")
        HashAlgorithm = "SHA256"
        CreatedUtc = [DateTime]::UtcNow.ToString("o")
    }

    $MetadataPath = Resolve-BackupStorePath `
        $Root "Store.json"

    $TemporaryPath = Resolve-BackupStorePath `
        $Root ("Store." + [Guid]::NewGuid().ToString("N") + ".tmp")

    $Utf8 = New-Object System.Text.UTF8Encoding($false)

    [System.IO.File]::WriteAllText(
        $TemporaryPath,
        ($Metadata | ConvertTo-Json -Depth 4),
        $Utf8
    )

    [System.IO.File]::Move(
        $TemporaryPath,
        $MetadataPath
    )

    return Read-BackupStore $Root
}

#endregion
