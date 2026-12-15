# GrimWorld RuntimeTestRunner
# Author: Harrow Krodarius
#
# Configuration validation for protected directories
# and expected active module locations.

#region Configuration validation helpers

function Get-ProtectionString {

    param(
        [Parameter(Mandatory = $true)]
        $Entry,

        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $Property = $Entry.PSObject.Properties[$Name]

    if ($null -eq $Property) {
        throw "Missing protection property: $Name"
    }

    if ($Property.Value -isnot [string]) {
        throw "Protection property must be a string: $Name"
    }

    $Value = $Property.Value.Trim()

    if ([string]::IsNullOrWhiteSpace($Value)) {
        throw "Empty protection property: $Name"
    }

    if ($Value -match '[\x00-\x1F]') {
        throw "Invalid control character in property: $Name"
    }

    return $Value
}

function Assert-ProtectionDirectory {

    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        throw "Required protection directory missing: $Path"
    }

    $Directory = Get-Item `
        -LiteralPath $Path `
        -Force

    if (
        ($Directory.Attributes -band
            [System.IO.FileAttributes]::ReparsePoint) -ne 0
    ) {
        throw "Reparse point not permitted: $Path"
    }
}

function Resolve-ProtectionDirectory {

    param(
        [Parameter(Mandatory = $true)]
        [string]$GameDirectory,

        [Parameter(Mandatory = $true)]
        [string]$RelativePath
    )

    $RelativePath = $RelativePath.Replace('\', '/')

    if ([System.IO.Path]::IsPathRooted($RelativePath)) {
        throw "Protection path must be relative: $RelativePath"
    }

    if ($RelativePath -match '[:*?"<>|\x00-\x1F]') {
        throw "Invalid protection path: $RelativePath"
    }

    $Segments = @($RelativePath.Split('/'))

    foreach ($Segment in $Segments) {

        if (
            [string]::IsNullOrWhiteSpace($Segment) -or
            $Segment -eq "." -or
            $Segment -eq ".." -or
            $Segment.EndsWith(".") -or
            $Segment.EndsWith(" ")
        ) {
            throw "Invalid protection path segment: $RelativePath"
        }
    }

    $Root = [System.IO.Path]::GetFullPath(
        $GameDirectory
    ).TrimEnd('\', '/')

    Assert-ProtectionDirectory $Root

    $Current = $Root

    foreach ($Segment in $Segments) {

        $Current = Join-Path $Current $Segment

        Assert-ProtectionDirectory $Current
    }

    $Resolved = [System.IO.Path]::GetFullPath(
        $Current
    ).TrimEnd('\', '/')

    if (-not $Resolved.StartsWith(
            $Root + "\",
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw "Protection path escapes game directory."
    }

    return $Resolved
}

function Get-ProtectionArray {

    param(
        [Parameter(Mandatory = $true)]
        $Settings,

        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $Property = $Settings.PSObject.Properties[$Name]

    if ($null -eq $Property) {
        throw "Missing protection configuration array: $Name"
    }

    if ($Property.Value -isnot [System.Array]) {
        throw "Protection configuration must be an array: $Name"
    }

    foreach ($Entry in $Property.Value) {

        if ($null -eq $Entry) {
            throw "Null entry in protection configuration: $Name"
        }

        $Entry
    }
}

#endregion

#region Protection configuration loader

function Read-ProtectionSettings {

    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [string]$GameDirectory
    )

    if (-not (Test-Path -LiteralPath $Path)) {

        return [PSCustomObject]@{
            ProtectedDirectories = @()
            ExpectedModuleLocations = @()
        }
    }

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Invalid local protection configuration path."
    }

    $Settings = Get-Content `
        -LiteralPath $Path `
        -Raw `
        -Encoding UTF8 |
        ConvertFrom-Json

    if ($Settings.SchemaVersion -ne 1) {
        throw "Unsupported protection configuration schema."
    }

    $ProtectedEntries = @(
        Get-ProtectionArray `
            -Settings $Settings `
            -Name "ProtectedDirectories"
    )

    $LocationEntries = @(
        Get-ProtectionArray `
            -Settings $Settings `
            -Name "ExpectedModuleLocations"
    )

    $ProtectedDirectories = @()
    $ExpectedModuleLocations = @()

    $SeenIds = @{}
    $SeenPaths = @{}
    $SeenPackages = @{}

    $ReservedIds = @(
        "original-config",
        "original-saves",
        "diagnostic",
        "diagnostic-source",
        "diagnostic-installation"
    )

    foreach ($Entry in $ProtectedEntries) {

        $Id = (
            Get-ProtectionString $Entry "Id"
        ).ToLowerInvariant()

        $Label = Get-ProtectionString $Entry "Label"

        $RelativePath = Get-ProtectionString `
            $Entry `
            "RelativePath"

        if ($Id -notmatch '^[a-z0-9][a-z0-9_-]{0,63}$') {
            throw "Invalid protection identifier: $Id"
        }

        if ($ReservedIds -contains $Id) {
            throw "Reserved protection identifier: $Id"
        }

        if ($SeenIds.ContainsKey($Id)) {
            throw "Duplicate protection identifier: $Id"
        }

        $ResolvedPath = Resolve-ProtectionDirectory `
            -GameDirectory $GameDirectory `
            -RelativePath $RelativePath

        if ($SeenPaths.ContainsKey($ResolvedPath)) {
            throw "Duplicate protected directory: $ResolvedPath"
        }

        $SeenIds[$Id] = $true
        $SeenPaths[$ResolvedPath] = $true

        $ProtectedDirectories += [PSCustomObject]@{
            Id = $Id
            Label = $Label
            RelativePath = $RelativePath
            FullPath = $ResolvedPath
        }
    }

    foreach ($Entry in $LocationEntries) {

        $PackageId = (
            Get-ProtectionString $Entry "PackageId"
        ).ToLowerInvariant()

        $RelativePath = Get-ProtectionString `
            $Entry `
            "RelativePath"

        if ($PackageId -notmatch '^[a-z0-9][a-z0-9._-]{0,255}$') {
            throw "Invalid expected package identifier: $PackageId"
        }

        if ($SeenPackages.ContainsKey($PackageId)) {
            throw "Duplicate expected module location: $PackageId"
        }

        $ResolvedPath = Resolve-ProtectionDirectory `
            -GameDirectory $GameDirectory `
            -RelativePath $RelativePath

        $SeenPackages[$PackageId] = $true

        $ExpectedModuleLocations += [PSCustomObject]@{
            PackageId = $PackageId
            RelativePath = $RelativePath
            FullPath = $ResolvedPath
        }
    }

    return [PSCustomObject]@{
        ProtectedDirectories = @($ProtectedDirectories)
        ExpectedModuleLocations = @($ExpectedModuleLocations)
    }
}

#endregion

#region Expected module location verification

function Test-ExpectedModuleLocation {

    param(
        [Parameter(Mandatory = $true)]
        [string]$ExpectedPath,

        [Parameter(Mandatory = $true)]
        [string]$ActualPath
    )

    $Expected = [System.IO.Path]::GetFullPath(
        $ExpectedPath
    ).TrimEnd('\', '/')

    $Actual = [System.IO.Path]::GetFullPath(
        $ActualPath
    ).TrimEnd('\', '/')

    return [string]::Equals(
        $Expected,
        $Actual,
        [StringComparison]::OrdinalIgnoreCase
    )
}

#endregion
