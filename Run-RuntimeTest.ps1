# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
#
# Automated RimWorld runtime testing.
# Compatible with Windows PowerShell 5.1.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$GameDirectory,

    [Parameter(Mandatory = $true)]
    [string]$OriginalDataDirectory,

    [string]$Profile = "generic-startup",

    [string]$Check = "startup-only",

    [ValidateRange(30, 3600)]
    [int]$TimeoutSeconds = 600
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

#region Configuration

$RunnerDirectory = $PSScriptRoot

. (Join-Path $RunnerDirectory "Config/LogErrorClassification.ps1")
. (Join-Path $RunnerDirectory "Config/ProtectionSettings.ps1")
. (Join-Path $RunnerDirectory "Config/BackupOperationLock.ps1")
. (Join-Path $RunnerDirectory "Config/BackupStore.ps1")
. (Join-Path $RunnerDirectory "Config/BackupObjects.ps1")
. (Join-Path $RunnerDirectory "Config/BackupSnapshots.ps1")
. (Join-Path $RunnerDirectory "Config/BackupRecovery.ps1")
. (Join-Path $RunnerDirectory "Config/BackupReferences.ps1")
. (Join-Path $RunnerDirectory "Config/BackupOutcomes.ps1")
. (Join-Path $RunnerDirectory "Config/BackupHistorical.ps1")
. (Join-Path $RunnerDirectory "Config/BackupHistoricalProvenance.ps1")
. (Join-Path $RunnerDirectory "Config/BackupHistoricalCompletion.ps1")
. (Join-Path $RunnerDirectory "Config/BackupStartup.ps1")
. (Join-Path $RunnerDirectory "Config/DiagnosticBuildGuard.ps1")
. (Join-Path $RunnerDirectory "Config/DiagnosticDistribution.ps1")

$DiagnosticPackageId =
    "harrowkrodarius.grimworld.runtimediagnostics"

$DiagnosticFolderName =
    "GW-RuntimeDiagnostics-DevelopmentOnly"

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$GameDirectory =
    [System.IO.Path]::GetFullPath($GameDirectory)

$OriginalDataDirectory =
    [System.IO.Path]::GetFullPath($OriginalDataDirectory)

$GameExecutable =
    Join-Path $GameDirectory "RimWorld.exe"

$ModsDirectory =
    Join-Path $GameDirectory "Mods"

$DiagnosticSource =
    Join-Path $RunnerDirectory "DiagnosticMod"

$DiagnosticDestination =
    Join-Path $ModsDirectory $DiagnosticFolderName

$RunId =
    [Guid]::NewGuid().ToString("N")

$RunDirectory =
    Join-Path (Join-Path $RunnerDirectory "Runs") $RunId

$OriginalConfig =
    Join-Path $OriginalDataDirectory "Config"

$OriginalSaves =
    Join-Path $OriginalDataDirectory "Saves"

$Protection = [PSCustomObject]@{
    ProtectedDirectories = @()
    ExpectedModuleLocations = @()
}

$ProtectedBefore = @{}
$DiagnosticBefore = @()
$DiagnosticInstallationReady = $false

$GameProcess = $null
$OperationLock = $null
$BackupStoreRoot = Join-Path $RunnerDirectory "Backups"
$BackupReference = $null
$BackupReferenceDigest = $null
$RecoveryVerifiedAfter = $false
$ExitCode = 1

$GameStarted = $false
$GameExited = $false
$ForcedShutdown = $false
$IntegrityReady = $false
$ReportAccepted = $false

$OriginalLogBefore = $null

$KnownLogErrors = @()
$DetectedLogErrorCount = 0
$UnexpectedLogErrorCount = 0

$Results = New-Object System.Collections.Generic.List[object]

#endregion

#region Utility Functions

function Write-Section {
    param([string]$Title)

    Write-Host ""
    Write-Host "=================================================="
    Write-Host " $Title"
    Write-Host "=================================================="
}

function Add-Result {
    param(
        [string]$Name,
        [bool]$Passed,
        [string]$Details = ""
    )

    $Results.Add(
        [PSCustomObject]@{
            Name = $Name
            Passed = $Passed
            Details = $Details
        }
    )

    if ($Passed) {
        Write-Host "[PASS] $Name"
    }
    else {
        Write-Host "[FAIL] $Name"
    }

    if ($Details) {
        Write-Host $Details
    }
}

function Assert-Condition {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Write-Utf8File {
    param(
        [string]$Path,
        [string]$Content
    )

    [System.IO.File]::WriteAllText(
        $Path,
        $Content,
        $Utf8NoBom
    )
}

function Write-JsonFile {
    param(
        [string]$Path,
        $Value
    )

    $Json = ConvertTo-Json `
        -InputObject $Value `
        -Depth 40

    Write-Utf8File $Path $Json
}

function Get-FileDigest {
    param([string]$Path)

    return (
        Get-FileHash `
            -LiteralPath $Path `
            -Algorithm SHA256
    ).Hash.ToLowerInvariant()
}

function Test-GameClosed {
    return @(
        Get-Process `
            -Name "RimWorld" `
            -ErrorAction SilentlyContinue
    ).Count -eq 0
}

function Test-SamePath {
    param(
        [string]$First,
        [string]$Second
    )

    $A = [System.IO.Path]::GetFullPath(
        $First
    ).TrimEnd('\', '/')

    $B = [System.IO.Path]::GetFullPath(
        $Second
    ).TrimEnd('\', '/')

    return [string]::Equals(
        $A,
        $B,
        [StringComparison]::OrdinalIgnoreCase
    )
}

#endregion

#region Integrity Verification

function Get-TreeManifest {
    param([string]$Root)

    $null = Assert-BackupPathSafe $Root
    Assert-Condition `
        (Test-Path -LiteralPath $Root -PathType Container) `
        "Required directory missing: $Root"

    $Root = [System.IO.Path]::GetFullPath(
        $Root
    ).TrimEnd('\', '/')

    $Root = Assert-BackupPathSafe $Root
    $Entries = New-Object 'System.Collections.Generic.List[object]'
    $Pending = New-Object 'System.Collections.Generic.Stack[string]'
    $Pending.Push($Root)
    while ($Pending.Count -gt 0) {
        $Directory = Assert-BackupPathSafe ($Pending.Pop())
        foreach ($Entry in Get-ChildItem -LiteralPath $Directory -Force -ErrorAction Stop) {
            $SafePath = Assert-BackupPathSafe $Entry.FullName
            $Entries.Add($Entry)
            if ($Entry.PSIsContainer) { $Pending.Push($SafePath) }
        }
    }

    $Manifest = @(
        foreach ($Entry in ($Entries | Sort-Object FullName)) {
            $Relative = $Entry.FullName.Substring(
                $Root.Length + 1
            ).Replace('\', '/')

            $null = Assert-BackupPathSafe $Entry.FullName
            if ($Entry.PSIsContainer) {
                "DIR`t$Relative"
            }
            else {
                $Hash = Get-FileDigest $Entry.FullName

                "FILE`t$Hash`t$Relative"
            }
        }
    )

    return $Manifest
}

function Test-ManifestEqual {
    param(
        [string[]]$Expected,
        [string[]]$Actual
    )

    return [string]::Equals(
        ($Expected -join "`n"),
        ($Actual -join "`n"),
        [StringComparison]::Ordinal
    )
}

function Save-TreeManifest {
    param(
        [string]$Root,
        [string]$Destination
    )

    $Manifest = @(Get-TreeManifest $Root)

    Write-Utf8File `
        $Destination `
        ($Manifest -join "`n")

    return $Manifest
}

function Backup-ProtectedDirectory {
    param(
        [string]$Source,
        [string]$Destination,
        [string[]]$ExpectedManifest
    )

    Assert-Condition `
        (-not (Test-Path -LiteralPath $Destination)) `
        "Backup destination already exists: $Destination"

    Copy-Item `
        -LiteralPath $Source `
        -Destination $Destination `
        -Recurse `
        -Force

    $BackupManifest = @(
        Get-TreeManifest $Destination
    )

    Assert-Condition `
        (Test-ManifestEqual `
            $ExpectedManifest `
            $BackupManifest) `
        "Backup integrity verification failed: $Source"
}

#endregion

#region Diagnostic Installation

function Install-DiagnosticMod {

    $ExpectedManifest = @(
        Get-TreeManifest $DiagnosticSource
    )

    $ExpectedFiles = @(
        Get-ChildItem `
            -LiteralPath $DiagnosticSource `
            -Recurse `
            -File `
            -Force
    )

    Assert-Condition `
        ($ExpectedFiles.Count -eq 5) `
        "Expected exactly five diagnostic mod files."

    if (Test-Path -LiteralPath $DiagnosticDestination) {

        $ExistingManifest = @(
            Get-TreeManifest $DiagnosticDestination
        )

        Assert-Condition `
            (Test-ManifestEqual `
                $ExpectedManifest `
                $ExistingManifest) `
            "Installed diagnostic mod differs from external source."

        Add-Result `
            "Existing diagnostic installation verified" `
            $true

        return
    }

    Copy-Item `
        -LiteralPath $DiagnosticSource `
        -Destination $DiagnosticDestination `
        -Recurse

    $InstalledManifest = @(
        Get-TreeManifest $DiagnosticDestination
    )

    Assert-Condition `
        (Test-ManifestEqual `
            $ExpectedManifest `
            $InstalledManifest) `
        "Diagnostic installation integrity check failed."

    Add-Result `
        "Development-only diagnostic mod installed" `
        $true
}

#endregion

#region Profile and Request Generation

function Get-TestModList {

    param([xml]$OriginalModsXml)

    if ($Profile -eq "normal-modlist") {

        $ModuleIds = @(
            $OriginalModsXml.SelectNodes(
                "/ModsConfigData/activeMods/li"
            ) |
            ForEach-Object {
                $_.InnerText.Trim()
            }
        )
    }
    else {

        Assert-Condition `
            ($Profile -match '^[a-zA-Z0-9_-]+$') `
            "Invalid profile name."

        $ProfilePath = Join-Path `
            (Join-Path $RunnerDirectory "Profiles") `
            "$Profile.txt"

        Assert-Condition `
            (Test-Path -LiteralPath $ProfilePath -PathType Leaf) `
            "Profile not found: $ProfilePath"

        $ModuleIds = @(
            Get-Content -LiteralPath $ProfilePath |
            ForEach-Object { $_.Trim() } |
            Where-Object {
                $_ -and -not $_.StartsWith("#")
            }
        )
    }

    Assert-Condition `
        ($ModuleIds.Count -gt 0) `
        "The selected mod profile is empty."

    $Normalized = @(
        $ModuleIds |
        ForEach-Object {
            $_.ToLowerInvariant()
        }
    )

    Assert-Condition `
        (@($Normalized | Select-Object -Unique).Count `
            -eq $Normalized.Count) `
        "The selected mod profile contains duplicate package IDs."

    Assert-Condition `
        ($Normalized -notcontains $DiagnosticPackageId) `
        "Diagnostic mod must not already be active in the profile."

    Assert-Condition `
        ($Normalized -contains "brrainz.harmony") `
        "Harmony is required by the diagnostic mod."

    Assert-Condition `
        ($Normalized -contains "ludeon.rimworld") `
        "The vanilla RimWorld Core module is required."

    return @($ModuleIds + $DiagnosticPackageId)
}

function New-IsolatedConfiguration {

    param(
        [xml]$ModsXml,
        [string[]]$ModuleIds
    )

    $ConfigDirectory =
        Join-Path $RunDirectory "Config"

    $SaveDirectory =
        Join-Path $RunDirectory "Saves"

    New-Item `
        -ItemType Directory `
        -Path $ConfigDirectory, $SaveDirectory |
        Out-Null

    $ActiveModsNode = $ModsXml.SelectSingleNode(
        "/ModsConfigData/activeMods"
    )

    Assert-Condition `
        ($null -ne $ActiveModsNode) `
        "Original ModsConfig.xml has an unexpected structure."

    $ActiveModsNode.RemoveAll()

    foreach ($ModuleId in $ModuleIds) {
        $Node = $ModsXml.CreateElement("li")
        $Node.InnerText = $ModuleId

        [void]$ActiveModsNode.AppendChild($Node)
    }

    $Destination = Join-Path `
        $ConfigDirectory `
        "ModsConfig.xml"

    $Settings = New-Object System.Xml.XmlWriterSettings
    $Settings.Encoding = $Utf8NoBom
    $Settings.Indent = $true

    $Writer = [System.Xml.XmlWriter]::Create(
        $Destination,
        $Settings
    )

    try {
        $ModsXml.Save($Writer)
    }
    finally {
        $Writer.Dispose()
    }

    # No original preferences, mod settings or saves are loaded.
    # All other game configuration is generated inside this run.

    [xml]$Verification = Get-Content `
        -LiteralPath $Destination `
        -Raw

    $ActualModules = @(
        $Verification.SelectNodes(
            "/ModsConfigData/activeMods/li"
        ) |
        ForEach-Object { $_.InnerText }
    )

    Assert-Condition `
        (Test-ManifestEqual $ModuleIds $ActualModules) `
        "Generated isolated mod profile failed verification."

    Add-Result `
        "Isolated configuration generated" `
        $true `
        "Active module count: $($ModuleIds.Count)"
}

function New-DiagnosticRequest {

    param([string[]]$ModuleIds)

    Assert-Condition `
        ($Check -match '^[a-zA-Z0-9_-]+$') `
        "Invalid diagnostic check name."

    if ($Check -eq "startup-only") {

        $Specification = [PSCustomObject]@{
            Assemblies = @()
            Definitions = @()
            Patches = @()
        }
    }
    else {

        $CheckPath = Join-Path `
            (Join-Path $RunnerDirectory "Checks") `
            "$Check.json"

        Assert-Condition `
            (Test-Path -LiteralPath $CheckPath -PathType Leaf) `
            "Diagnostic specification not found: $CheckPath"

        $Specification = Get-Content `
            -LiteralPath $CheckPath `
            -Raw |
            ConvertFrom-Json
    }

    $Request = [ordered]@{
        SchemaVersion = 1
        RunId = $RunId
        ExpectedDataDirectory = $RunDirectory
        ShutdownAfterTest = $true

        ExpectedMods = @($ModuleIds)

        Assemblies = @($Specification.Assemblies)
        Definitions = @($Specification.Definitions)
        Patches = @($Specification.Patches)
    }

    Write-JsonFile `
        (Join-Path $RunDirectory "gw-runtime-request.json") `
        $Request

    return (
        2 +
        $Request.Assemblies.Count +
        $Request.Definitions.Count +
        $Request.Patches.Count
    )
}

#endregion

#region Process Management

function Stop-OwnedGameProcess {

    if ($null -eq $GameProcess) {
        return
    }

    $GameProcess.Refresh()

    if ($GameProcess.HasExited) {
        return
    }

    Write-Host "Requesting graceful game shutdown."

    if ($GameProcess.CloseMainWindow()) {

        if ($GameProcess.WaitForExit(30000)) {
            return
        }
    }

    Write-Host "Graceful shutdown did not complete."
    Write-Host "Terminating only the process started by this runner."

    $script:ForcedShutdown = $true

    $GameProcess.Kill()

    if (-not $GameProcess.WaitForExit(30000)) {
        throw "The owned RimWorld process did not exit."
    }
}

function Start-IsolatedGame {

    Assert-Condition `
        (Test-GameClosed) `
        "RimWorld is already running."

    $Arguments = @(
        "-savedatafolder=`"$RunDirectory`""
        "-gw-runtime-run=$RunId"
    )

    $script:GameProcess = Start-Process `
        -FilePath $GameExecutable `
        -WorkingDirectory $GameDirectory `
        -ArgumentList $Arguments `
        -RedirectStandardOutput (
            Join-Path $RunDirectory "process-stdout.log"
        ) `
        -RedirectStandardError (
            Join-Path $RunDirectory "process-stderr.log"
        ) `
        -PassThru

    $script:GameStarted = $true

    # Retain the native process handle so Windows PowerShell
    # can retrieve the exit code after redirected execution.
    $null = $GameProcess.Handle

    Write-Utf8File `
        (Join-Path $RunDirectory "game-process-id.txt") `
        $GameProcess.Id.ToString()

    Write-Host "RimWorld process ID: $($GameProcess.Id)"
    Write-Host "Isolated data directory: $RunDirectory"

    $Deadline = [DateTime]::UtcNow.AddSeconds(
        $TimeoutSeconds
    )

    $ReportPath = Join-Path `
        $RunDirectory `
        "gw-runtime-report.json"

    $ReportDeadline = $null
    $NextProgress = [DateTime]::UtcNow

    while (-not $GameProcess.HasExited) {

        if ([DateTime]::UtcNow -ge $Deadline) {
            throw "RimWorld exceeded the startup/test timeout."
        }

        if (Test-Path -LiteralPath $ReportPath -PathType Leaf) {

            if ($null -eq $ReportDeadline) {

                Write-Host "Diagnostic report received."
                Write-Host "Waiting for native game shutdown."

                $ReportDeadline =
                    [DateTime]::UtcNow.AddSeconds(60)
            }
        }

        if (
            $null -ne $ReportDeadline -and
            [DateTime]::UtcNow -ge $ReportDeadline
        ) {
            throw "Native shutdown exceeded its timeout."
        }

        if ([DateTime]::UtcNow -ge $NextProgress) {

            Write-Host (
                "Monitoring RimWorld process " +
                $GameProcess.Id
            )

            $NextProgress =
                [DateTime]::UtcNow.AddSeconds(15)
        }

        Start-Sleep -Seconds 1

        $GameProcess.Refresh()
    }

    $GameProcess.WaitForExit()

    $script:GameExited = $true

    Add-Result `
        "RimWorld process exited" `
        ($GameProcess.ExitCode -eq 0) `
        "Process exit code: $($GameProcess.ExitCode)"

    Assert-Condition `
        (Test-GameClosed) `
        "Another RimWorld process is still running."

    Assert-Condition `
        (Test-Path -LiteralPath $ReportPath -PathType Leaf) `
        "RimWorld exited without producing a diagnostic report."
}

#endregion

#region Diagnostic Report Verification

function Read-DiagnosticReport {

    param([int]$ExpectedCheckCount)

    $ReportPath = Join-Path `
        $RunDirectory `
        "gw-runtime-report.json"

    $Report = Get-Content `
        -LiteralPath $ReportPath `
        -Raw |
        ConvertFrom-Json

    Assert-Condition `
        ($Report.SchemaVersion -eq 1) `
        "Unexpected diagnostic report schema."

    Assert-Condition `
        ($Report.RunId -ceq $RunId) `
        "Diagnostic report run identifier mismatch."

    Assert-Condition `
        (Test-SamePath `
            $Report.DataDirectory `
            $RunDirectory) `
        "Diagnostic report data directory mismatch."

    Add-Result `
        "Actual isolated save-data directory verified" `
        $true `
        $Report.DataDirectory

    Add-Result `
        "Expected diagnostic assertion count" `
        (@($Report.Checks).Count -eq $ExpectedCheckCount) `
        "Expected: $ExpectedCheckCount; actual: $(@($Report.Checks).Count)"

    foreach ($Result in $Report.Checks) {

        Add-Result `
            $Result.Name `
            ([bool]$Result.Passed) `
            $Result.Details
    }

    foreach ($Entry in $Protection.ExpectedModuleLocations) {

        if ($ModuleIds -notcontains $Entry.PackageId) {
            continue
        }

        $MatchingModules = @(
            $Report.LoadedMods |
            Where-Object {
                $_.PackageId -eq $Entry.PackageId
            }
        )

        $LocationPassed = $false

        $LocationDetails =
            "Matching loaded modules: $($MatchingModules.Count)"

        if ($MatchingModules.Count -eq 1) {

            $ActualPath = $MatchingModules[0].RootDirectory

            $LocationPassed = Test-ExpectedModuleLocation `
                -ExpectedPath $Entry.FullPath `
                -ActualPath $ActualPath

            $LocationDetails = $ActualPath
        }

        Add-Result `
            "Expected module location: $($Entry.PackageId)" `
            $LocationPassed `
            $LocationDetails
    }

    $DiagnosticModules = @(
        $Report.LoadedMods |
        Where-Object {
            $_.PackageId -eq $DiagnosticPackageId
        }
    )

    $DiagnosticLocationPassed = $false

    $DiagnosticLocationDetails =
        "Matching diagnostic modules: $($DiagnosticModules.Count)"

    if ($DiagnosticModules.Count -eq 1) {

        $DiagnosticLocationDetails =
            $DiagnosticModules[0].RootDirectory

        $DiagnosticLocationPassed = Test-SamePath `
            $DiagnosticModules[0].RootDirectory `
            $DiagnosticDestination
    }

    Add-Result `
        "Diagnostic mod loaded from verified installation" `
        $DiagnosticLocationPassed `
        $DiagnosticLocationDetails

    Add-Result `
        "In-game diagnostic acceptance" `
        (
            $Report.Passed -eq $true -and
            @($Report.Checks).Count -eq $ExpectedCheckCount -and
            @(
                $Report.Checks |
                Where-Object { $_.Passed -ne $true }
            ).Count -eq 0
        )

    $script:ReportAccepted = $true
}

#endregion

#region Log Collection

function Collect-GameLogs {

    $CollectedDirectory = Join-Path `
        $RunDirectory `
        "CollectedLogs"

    New-Item `
        -ItemType Directory `
        -Path $CollectedDirectory `
        -Force |
        Out-Null

    $Candidates = @(
        @{
            Path = Join-Path $RunDirectory "Logs/Player.log"
            Name = "isolated-Player.log"
            Original = $false
        },
        @{
            Path = Join-Path $RunDirectory "Player.log"
            Name = "isolated-root-Player.log"
            Original = $false
        },
        @{
            Path = Join-Path `
                $OriginalDataDirectory `
                "Logs/Player.log"

            Name = "engine-default-Player.log"
            Original = $true
        },
        @{
            Path = Join-Path `
                $RunDirectory `
                "process-stdout.log"

            Name = "process-stdout.log"
            Original = $false
        },
        @{
            Path = Join-Path `
                $RunDirectory `
                "process-stderr.log"

            Name = "process-stderr.log"
            Original = $false
        }
    )

    $FreshPlayerLogs = @()
    $FreshLogs = @()

    foreach ($Candidate in $Candidates) {

        if (-not (
            Test-Path `
                -LiteralPath $Candidate.Path `
                -PathType Leaf
        )) {
            continue
        }

        if ($Candidate.Original) {

            $CurrentDigest =
                Get-FileDigest $Candidate.Path

            if (
                $null -ne $OriginalLogBefore -and
                $CurrentDigest -eq $OriginalLogBefore
            ) {
                Write-Host "Original Player.log is unchanged."
                continue
            }
        }

        $Destination = Join-Path `
            $CollectedDirectory `
            $Candidate.Name

        Copy-Item `
            -LiteralPath $Candidate.Path `
            -Destination $Destination

        if ((Get-Item -LiteralPath $Destination).Length -gt 0) {

            $FreshLogs += $Destination

            if ($Candidate.Name -like "*Player.log") {
                $FreshPlayerLogs += $Destination
            }
        }

        Write-Host "Collected: $Destination"
    }

    Add-Result `
        "Fresh game log collected" `
        ($FreshPlayerLogs.Count -gt 0)

    $Allowlist = Read-KnownLogErrorAllowlist (
        Join-Path $RunnerDirectory "Config/known-log-errors.json"
    )

    $Request = Get-Content `
        -LiteralPath (Join-Path $RunDirectory "gw-runtime-request.json") `
        -Raw |
        ConvertFrom-Json

    $ErrorEntries = @(
        foreach ($Log in $FreshLogs) {

            Select-String `
                -LiteralPath $Log `
                -Pattern '\s(ERROR|FATAL|ERR)\s+\[',
                         'Error in static constructor',
                         'Exception from (long|asynchronous) event',
                         'Critical error in root',
                         'Root level exception',
                         'Diagnostic initialization failed',
                         'Failed to initialize shield apparel'
        }
    )

    $AllErrorLines = @()
    $KnownErrorLines = @()
    $UnexpectedErrorLines = @()

    foreach ($Entry in $ErrorEntries) {

        $FormattedLine =
            "$($Entry.Filename):$($Entry.LineNumber): $($Entry.Line)"

        $AllErrorLines += $FormattedLine

        $Classification = Get-KnownLogError `
            -Line $Entry.Line `
            -ProfileName $Profile `
            -ActivePackages @($Request.ExpectedMods) `
            -Allowlist $Allowlist

        if ($null -ne $Classification) {

            $KnownErrorLines += (
                "[$($Classification.Id)] $FormattedLine"
            )

            $script:KnownLogErrors += [PSCustomObject]@{
                Id = $Classification.Id
                Reason = $Classification.Reason
                Message = $FormattedLine
                Evidence = $Classification.Evidence
            }
        }
        else {

            $UnexpectedErrorLines += $FormattedLine
        }
    }

    $script:DetectedLogErrorCount =
        $AllErrorLines.Count

    $script:UnexpectedLogErrorCount =
        $UnexpectedErrorLines.Count

    Write-Utf8File `
        (Join-Path $RunDirectory "detected-log-errors.txt") `
        ($AllErrorLines -join "`n")

    Write-Utf8File `
        (Join-Path $RunDirectory "known-log-errors.txt") `
        ($KnownErrorLines -join "`n")

    Write-Utf8File `
        (Join-Path $RunDirectory "unexpected-log-errors.txt") `
        ($UnexpectedErrorLines -join "`n")

    Write-Host "Total detected error markers: $($AllErrorLines.Count)"
    Write-Host "Known environment errors: $($KnownErrorLines.Count)"
    Write-Host "Unexpected error markers: $($UnexpectedErrorLines.Count)"

    foreach ($KnownError in $KnownErrorLines) {
        Write-Host "[KNOWN] $KnownError"
    }

    Add-Result `
        "No unexpected startup/runtime error markers" `
        ($UnexpectedErrorLines.Count -eq 0) `
        "Unexpected error markers: $($UnexpectedErrorLines.Count)"

    if ($UnexpectedErrorLines.Count -gt 0) {

        $UnexpectedErrorLines |
            Select-Object -First 30 |
            ForEach-Object {
                Write-Host "[UNEXPECTED] $_"
            }
    }

    Write-Host "Complete error reports retained in the run directory."
}

#endregion

#region Main Execution

# Acquire outside the runtime try/finally: contention must not enter cleanup.
$OperationLock = Enter-BackupOperationLock
try {
    # Reject overlapping recovery and live data roots before initialization.
    $BackupStoreRoot = Assert-BackupPathSafe $BackupStoreRoot
    $OriginalDataSafe = Assert-BackupPathSafe ($OriginalDataDirectory.TrimEnd('\','/'))
    $GameDirectorySafe = Assert-BackupPathSafe ($GameDirectory.TrimEnd('\','/'))
    foreach ($ProtectedRoot in @($OriginalDataSafe,$GameDirectorySafe)) {
        if ((Test-SamePath $BackupStoreRoot $ProtectedRoot) -or
            $BackupStoreRoot.StartsWith($ProtectedRoot+'\',[StringComparison]::OrdinalIgnoreCase) -or
            $ProtectedRoot.StartsWith($BackupStoreRoot+'\',[StringComparison]::OrdinalIgnoreCase)) {
            throw 'Backup store overlaps original data or game installation.'
        }
    }
    $null = Assert-BackupPathSafe $RunDirectory
    $null = Assert-BackupPathSafe $OriginalConfig
    $null = Assert-BackupPathSafe $OriginalSaves

    $RunsRoot = Assert-BackupPathSafe (Join-Path $RunnerDirectory 'Runs')
    foreach ($ProtectedRoot in @($OriginalDataSafe,$GameDirectorySafe,$BackupStoreRoot)) {
        if ((Test-SamePath $RunsRoot $ProtectedRoot) -or
            $RunsRoot.StartsWith($ProtectedRoot+'\',[StringComparison]::OrdinalIgnoreCase) -or
            $ProtectedRoot.StartsWith($RunsRoot+'\',[StringComparison]::OrdinalIgnoreCase)) {
            throw 'Run directory overlaps protected data or recovery store.'
        }
    }
    Assert-DiagnosticBuildIdle $RunnerDirectory
    Assert-DiagnosticDistribution $RunnerDirectory
    Assert-BackupStartupReady $BackupStoreRoot $RunsRoot
try {

    Write-Section "RUNTIME TEST RUNNER PREFLIGHT"

    Assert-Condition `
        (Test-Path -LiteralPath $GameExecutable -PathType Leaf) `
        "RimWorld executable not found."

    Assert-Condition `
        (Test-Path -LiteralPath $OriginalConfig -PathType Container) `
        "Original configuration directory not found."

    Assert-Condition `
        (Test-Path -LiteralPath $OriginalSaves -PathType Container) `
        "Original save directory not found."

    Assert-Condition `
        (Test-Path -LiteralPath $DiagnosticSource -PathType Container) `
        "External diagnostic mod not found."

    $OriginalModsConfig =
        Join-Path $OriginalConfig "ModsConfig.xml"

    Assert-Condition `
        (Test-Path -LiteralPath $OriginalModsConfig -PathType Leaf) `
        "Original ModsConfig.xml not found."

    $OriginalRoot =
        $OriginalDataDirectory.TrimEnd('\', '/')

    Assert-Condition `
        (-not $RunDirectory.StartsWith(
            $OriginalRoot + "\",
            [StringComparison]::OrdinalIgnoreCase
        )) `
        "Test directory must not be inside original game data."

    Assert-Condition `
        (-not (Test-SamePath `
            $RunDirectory `
            $OriginalDataDirectory)) `
        "Test directory must not equal original game data."

    Assert-Condition `
        (Test-GameClosed) `
        "RimWorld must be closed before running automated tests."

    [IO.Directory]::CreateDirectory($RunsRoot) | Out-Null
    New-Item `
        -ItemType Directory `
        -Path $RunDirectory |
        Out-Null

    Write-Utf8File `
        (Join-Path $RunnerDirectory "latest-run.txt") `
        $RunDirectory

    Write-Host "Run ID: $RunId"
    Write-Host "Profile: $Profile"
    Write-Host "Check specification: $Check"
    Write-Host "Timeout: $TimeoutSeconds seconds"

    [xml]$OriginalModsXml = Get-Content `
        -LiteralPath $OriginalModsConfig `
        -Raw

    $OriginalModuleIds = @(
        $OriginalModsXml.SelectNodes(
            "/ModsConfigData/activeMods/li"
        ) |
        ForEach-Object {
            $_.InnerText.ToLowerInvariant()
        }
    )

    Assert-Condition `
        ($OriginalModuleIds -notcontains $DiagnosticPackageId) `
        "Diagnostic mod is active in the original mod list."

    $ModuleIds = @(
        Get-TestModList $OriginalModsXml
    )

    Write-Section "VALIDATE PROTECTION CONFIGURATION"

    $Protection = Read-ProtectionSettings `
        -Path (Join-Path `
            $RunnerDirectory `
            "Config/local-settings.json") `
        -GameDirectory $GameDirectory

    Write-Host (
        "Protected directories: " +
        @($Protection.ProtectedDirectories).Count
    )

    Write-Host (
        "Expected module locations: " +
        @($Protection.ExpectedModuleLocations).Count
    )

    Write-Section "PRESERVE ORIGINAL ENVIRONMENT"

    $RecoveryDirectory =
        Join-Path $RunDirectory "OriginalBackup"

    New-Item `
        -ItemType Directory `
        -Path $RecoveryDirectory |
        Out-Null

    $ConfigBefore = @(
        Save-TreeManifest `
            $OriginalConfig `
            (Join-Path $RunDirectory "original-config-before.txt")
    )

    $SavesBefore = @(
        Save-TreeManifest `
            $OriginalSaves `
            (Join-Path $RunDirectory "original-saves-before.txt")
    )

    $null = Initialize-BackupStore $BackupStoreRoot

    $BackupReference = New-BackupSnapshot `
        -Root $BackupStoreRoot `
        -RunId $RunId `
        -ConfigSource $OriginalConfig `
        -ConfigManifest $ConfigBefore `
        -SavesSource $OriginalSaves `
        -SavesManifest $SavesBefore

    $BackupState = Get-BackupTransactionState $BackupStoreRoot $RunId
    Assert-Condition `
        ($BackupState.TransactionState -ceq 'Complete' -and
         $BackupState.SnapshotId -ceq $BackupReference.SnapshotId) `
        'Incremental recovery transaction verification failed.'

    # Secondary evidence copy; the store reference remains authoritative.
    $ReferenceSource = Resolve-BackupStorePath $BackupStoreRoot ('References/'+$RunId+'.json')
    $ReferenceDestination = Resolve-BackupStorePath $RunDirectory 'backup-reference.json'
    [IO.File]::Copy($ReferenceSource,$ReferenceDestination,$false)
    Assert-Condition `
        ((Get-FileDigest $ReferenceSource) -ceq (Get-FileDigest $ReferenceDestination)) `
        'Run backup reference verification failed.'
    $BackupReferenceDigest = Get-FileDigest $ReferenceSource
    Write-Host "Recovery snapshot: $($BackupReference.SnapshotId)"

    Add-Result `
        "Original configuration and saves backed up and verified" `
        $true

    foreach ($Entry in $Protection.ProtectedDirectories) {

        $ResolvedPath = Resolve-ProtectionDirectory `
            -GameDirectory $GameDirectory `
            -RelativePath $Entry.RelativePath

        $ProtectedBefore[$Entry.Id] = @(
            Save-TreeManifest `
                $ResolvedPath `
                (Join-Path `
                    $RunDirectory `
                    ($Entry.Id + "-before.txt"))
        )

        Write-Host "[INFO] Protected directory: $($Entry.Label)"
    }

    Assert-ProtectionDirectory $DiagnosticSource

    $DiagnosticBefore = @(
        Save-TreeManifest `
            $DiagnosticSource `
            (Join-Path `
                $RunDirectory `
                "diagnostic-source-before.txt")
    )

    $OriginalPlayerLog = Join-Path `
        $OriginalDataDirectory `
        "Logs/Player.log"

    if (Test-Path -LiteralPath $OriginalPlayerLog -PathType Leaf) {

        $OriginalLogBefore =
            Get-FileDigest $OriginalPlayerLog

        Copy-Item `
            -LiteralPath $OriginalPlayerLog `
            -Destination (
                Join-Path $RecoveryDirectory "Player-before.log"
            )
    }

    $IntegrityReady = $true

    Write-Section "PREPARE DIAGNOSTIC MOD"

    Install-DiagnosticMod

    $DiagnosticInstallationReady = $true

    Write-Section "GENERATE ISOLATED TEST PROFILE"

    New-IsolatedConfiguration `
        $OriginalModsXml `
        $ModuleIds

    $ExpectedCheckCount = New-DiagnosticRequest `
        $ModuleIds

    Write-Host "Expected in-game assertions: $ExpectedCheckCount"

    Write-Section "LAUNCH AND MONITOR RIMWORLD"

    Start-IsolatedGame

    Write-Section "VERIFY IN-GAME DIAGNOSTIC REPORT"

    Read-DiagnosticReport $ExpectedCheckCount
}
catch {

    Add-Result `
        "Runner execution" `
        $false `
        $_.Exception.ToString()
}
finally {

    Write-Section "PROCESS CLEANUP"

    try {

        Stop-OwnedGameProcess

        $GameExited = Test-GameClosed

        Add-Result `
            "RimWorld closed after testing" `
            $GameExited

        if ($GameStarted) {

            Add-Result `
                "No forced process termination required" `
                (-not $ForcedShutdown)
        }
    }
    catch {

        Add-Result `
            "Process cleanup" `
            $false `
            $_.Exception.ToString()
    }

    if ($GameStarted -and $GameExited) {

        Write-Section "COLLECT RUNTIME LOGS"

        try {
            Collect-GameLogs
        }
        catch {

            Add-Result `
                "Log collection" `
                $false `
                $_.Exception.ToString()
        }
    }

    if ($IntegrityReady -and $GameExited) {

        Write-Section "VERIFY ORIGINAL ENVIRONMENT"

        try {

            $ConfigAfter = @(
                Save-TreeManifest `
                    $OriginalConfig `
                    (Join-Path `
                        $RunDirectory `
                        "original-config-after.txt")
            )

            $SavesAfter = @(
                Save-TreeManifest `
                    $OriginalSaves `
                    (Join-Path `
                        $RunDirectory `
                        "original-saves-after.txt")
            )



            Add-Result `
                "Original configuration unchanged" `
                (Test-ManifestEqual `
                    $ConfigBefore `
                    $ConfigAfter)

            Add-Result `
                "Original saves unchanged" `
                (Test-ManifestEqual `
                    $SavesBefore `
                    $SavesAfter)

            foreach ($Entry in $Protection.ProtectedDirectories) {

                try {

                    $ResolvedPath = Resolve-ProtectionDirectory `
                        -GameDirectory $GameDirectory `
                        -RelativePath $Entry.RelativePath

                    $After = @(
                        Save-TreeManifest `
                            $ResolvedPath `
                            (Join-Path `
                                $RunDirectory `
                                ($Entry.Id + "-after.txt"))
                    )

                    Add-Result `
                        ($Entry.Label + " unchanged") `
                        (Test-ManifestEqual `
                            $ProtectedBefore[$Entry.Id] `
                            $After)
                }
                catch {

                    Add-Result `
                        ($Entry.Label + " unchanged") `
                        $false `
                        $_.Exception.ToString()
                }
            }

            $DiagnosticIntegrityPassed = $false
            $DiagnosticIntegrityDetails = ""

            try {

                Assert-ProtectionDirectory $DiagnosticSource
                Assert-ProtectionDirectory $DiagnosticDestination

                $DiagnosticSourceAfter = @(
                    Save-TreeManifest `
                        $DiagnosticSource `
                        (Join-Path `
                            $RunDirectory `
                            "diagnostic-source-after.txt")
                )

                $DiagnosticInstalledAfter = @(
                    Save-TreeManifest `
                        $DiagnosticDestination `
                        (Join-Path `
                            $RunDirectory `
                            "diagnostic-installation-after.txt")
                )

                $DiagnosticIntegrityPassed = (
                    $DiagnosticInstallationReady -and
                    (Test-ManifestEqual `
                        $DiagnosticBefore `
                        $DiagnosticSourceAfter) -and
                    (Test-ManifestEqual `
                        $DiagnosticBefore `
                        $DiagnosticInstalledAfter)
                )

                if (-not $DiagnosticIntegrityPassed) {
                    $DiagnosticIntegrityDetails =
                        "Diagnostic distribution or installation changed."
                }
            }
            catch {

                $DiagnosticIntegrityDetails =
                    $_.Exception.ToString()
            }

            Add-Result `
                "Diagnostic installation unchanged" `
                $DiagnosticIntegrityPassed `
                $DiagnosticIntegrityDetails
        }
        catch {

            Add-Result `
                "Final integrity verification" `
                $false `
                $_.Exception.ToString()
        }
    }
    else {

        Add-Result `
            "Final integrity verification completed" `
            $false `
            "Protected environment could not be fully verified."
    }

    # Independently revalidate recovery metadata and objects before acceptance.
    if ($null -ne $BackupReferenceDigest) {
        try {
            $StateAfter = Get-BackupTransactionState $BackupStoreRoot $RunId
            Assert-Condition `
                ($StateAfter.TransactionState -ceq 'Complete' -and
                 $StateAfter.SnapshotId -ceq $BackupReference.SnapshotId) `
                'Recovery transaction changed during runtime.'
            $ReferenceSource = Resolve-BackupStorePath $BackupStoreRoot ('References/'+$RunId+'.json')
            $ReferenceDestination = Resolve-BackupStorePath $RunDirectory 'backup-reference.json'
            Assert-Condition `
                ((Get-FileDigest $ReferenceSource) -ceq $BackupReferenceDigest -and
                 (Get-FileDigest $ReferenceDestination) -ceq $BackupReferenceDigest) `
                'Recovery reference changed during runtime.'
            $RecoveryVerifiedAfter = $true
            Add-Result 'Recovery snapshot and reference unchanged and verified' $true
        }
        catch {
            Add-Result 'Recovery snapshot and reference unchanged and verified' $false $_.Exception.ToString()
        }
    }
    else {
        Add-Result 'Recovery snapshot and reference unchanged and verified' $false 'No verified recovery reference was established.'
    }

    $FailedResults = @(
        $Results |
        Where-Object { -not $_.Passed }
    )

    $Passed = (
        $GameStarted -and
        $GameExited -and
        $ReportAccepted -and
        $IntegrityReady -and
        $FailedResults.Count -eq 0
    )

    if ($Passed) {
        $ExitCode = 0
    }

    Write-Section "RUNTIME TEST ACCEPTANCE"

    Write-Host "Profile: $Profile"
    Write-Host "Check: $Check"
    Write-Host "Passed checks: $(@($Results | Where-Object Passed).Count)"
    Write-Host "Failed checks: $($FailedResults.Count)"

    if ($Passed) {

        Write-Host "[PASS] AUTOMATED RUNTIME ACCEPTANCE"
    }
    else {

        Write-Host "[FAIL] AUTOMATED RUNTIME ACCEPTANCE"

        foreach ($Failure in $FailedResults) {
            Write-Host " - $($Failure.Name)"
        }
    }

    try {

        if (Test-Path -LiteralPath $RunDirectory) {

            $Summary = [ordered]@{
                RunId = $RunId
                Profile = $Profile
                Check = $Check
                CompletedUtc = [DateTime]::UtcNow.ToString("O")
                Passed = $Passed
                GameStarted = $GameStarted
                GameExited = $GameExited
                ForcedShutdown = $ForcedShutdown
                DetectedLogErrorCount = $DetectedLogErrorCount
                UnexpectedLogErrorCount = $UnexpectedLogErrorCount
                KnownLogErrors = @($KnownLogErrors)
                ProtectedDirectories = @($Protection.ProtectedDirectories)
                ExpectedModuleLocations = @($Protection.ExpectedModuleLocations)
                Results = @($Results.ToArray())
            }

            Write-JsonFile `
                (Join-Path $RunDirectory "acceptance.json") `
                $Summary

            $Status = if ($Passed) {
                "PASS"
            }
            else {
                "FAIL"
            }

            Write-Utf8File `
                (Join-Path $RunDirectory "acceptance-status.txt") `
                $Status

            Write-Host ""
            Write-Host "Run directory: $RunDirectory"
            Write-Host "Recovery metadata and run-specific evidence retained."

            if ($RecoveryVerifiedAfter) {
                try {
                    $Outcome = Complete-BackupRunReference $BackupStoreRoot (Join-Path $RunnerDirectory 'Runs') $RunId
                    Write-Host "Recovery reference outcome: $($Outcome.RunOutcome)"
                }
                catch {
                    $ExitCode = 1
                    Write-Host "[FAIL] Recovery outcome publication failed; preserve recovery evidence."
                    Write-Host $_.Exception.ToString()
                }
            }
            else {
                Write-Host "[INFO] Recovery outcome not finalized because recovery integrity was not established."
            }
        }
    }
    catch {

        $ExitCode = 1

        Write-Host "[FAIL] Unable to write acceptance report."
        Write-Host $_.Exception.ToString()
    }
    finally {

        if ($null -ne $GameProcess) {
            $GameProcess.Dispose()
        }
    }
}

} finally {
    Exit-BackupOperationLock $OperationLock
}

#endregion

exit $ExitCode
