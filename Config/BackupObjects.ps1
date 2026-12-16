# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
# Load BackupStore.ps1 before this file. Callers must hold the operation lock
# when integrated with the runtime runner; standalone use is synthetic only.

function Assert-BackupObjectHash {
    param([string]$Sha256)
    if ($Sha256 -cnotmatch '\A[0-9a-f]{64}\z') {
        throw 'Invalid backup object SHA256.'
    }
}

function Get-BackupStreamHash {
    param([System.IO.Stream]$Stream)
    $Hasher = [System.Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($Hasher.ComputeHash($Stream)).Replace('-', '').ToLowerInvariant()
    }
    finally { $Hasher.Dispose() }
}

function Get-BackupObjectPath {
    param([string]$Root, [string]$Sha256)
    Assert-BackupObjectHash $Sha256
    return Resolve-BackupStorePath $Root ('Objects/sha256/' + $Sha256.Substring(0, 2) + '/' + $Sha256)
}

function Assert-BackupObject {
    param([string]$Root, [string]$Sha256, [long]$Length)
    if ($Length -lt 0) { throw 'Invalid backup object length.' }
    $Path = Get-BackupObjectPath $Root $Sha256
    if (-not [IO.File]::Exists($Path)) { throw 'Backup object missing or not a file.' }
    $Stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        if ($Stream.Length -ne $Length) { throw 'Backup object length mismatch.' }
        if ((Get-BackupStreamHash $Stream) -cne $Sha256) { throw 'Backup object digest mismatch.' }
    }
    finally { $Stream.Dispose() }
}

function Add-BackupObject {
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [Parameter(Mandatory=$true)][string]$Source,
        [Parameter(Mandatory=$true)][string]$Sha256,
        [Parameter(Mandatory=$true)][long]$Length
    )
    Assert-BackupObjectHash $Sha256
    if ($Length -lt 0) { throw 'Invalid backup object length.' }
    $Root = Assert-BackupPathSafe $Root
    $null = Read-BackupStore $Root
    $Source = Assert-BackupPathSafe $Source
    if ($Source.StartsWith($Root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) -or $Source -eq $Root) {
        throw 'Backup object source must be outside the store.'
    }
    $Destination = Get-BackupObjectPath $Root $Sha256
    $InputStream = [IO.File]::Open($Source, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        if ($InputStream.Length -ne $Length) { throw 'Backup source length mismatch.' }
        if ((Get-BackupStreamHash $InputStream) -cne $Sha256) { throw 'Backup source digest mismatch.' }
        if (Test-Path -LiteralPath $Destination) {
            Assert-BackupObject $Root $Sha256 $Length
            return [PSCustomObject]@{ Sha256=$Sha256; Length=$Length; Created=$false }
        }
        $Shard = Resolve-BackupStorePath $Root ('Objects/sha256/' + $Sha256.Substring(0, 2))
        if (-not (Test-Path -LiteralPath $Shard -PathType Container)) {
            New-Item -ItemType Directory -Path $Shard -ErrorAction Stop | Out-Null
        }
        $Destination = Get-BackupObjectPath $Root $Sha256
        $Temporary = Resolve-BackupStorePath $Root ('Transactions/Object.' + [Guid]::NewGuid().ToString('N') + '.tmp')
        $InputStream.Position = 0
        $Output = [IO.File]::Open($Temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $InputStream.CopyTo($Output)
            $Output.Flush($true)
        }
        finally { $Output.Dispose() }
        $Temporary = Assert-BackupPathSafe $Temporary
        $Check = [IO.File]::Open($Temporary, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try {
            if ($Check.Length -ne $Length -or (Get-BackupStreamHash $Check) -cne $Sha256) {
                throw 'Staged backup object verification failed.'
            }
        }
        finally { $Check.Dispose() }
        # Same-store move, no replacement. Failed staging files are retained.
        $Destination = Get-BackupObjectPath $Root $Sha256
        [IO.File]::Move($Temporary, $Destination)
        Assert-BackupObject $Root $Sha256 $Length
        return [PSCustomObject]@{ Sha256=$Sha256; Length=$Length; Created=$true }
    }
    finally { $InputStream.Dispose() }
}
