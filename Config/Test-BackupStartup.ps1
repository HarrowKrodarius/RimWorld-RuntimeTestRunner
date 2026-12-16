Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupStartup')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Parent=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot=Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Runs=Join-Path $TestRoot 'Runs'; $Config=Join-Path $TestRoot 'Config'; $Saves=Join-Path $TestRoot 'Saves'
New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
$script:Passed=0
function Check([string]$Name,[bool]$Condition) { if (-not $Condition) { throw "Test failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function New-Id { [Guid]::NewGuid().ToString('N') }
function New-Store { $P=Join-Path $TestRoot (New-Id); $null=Initialize-BackupStore $P; return $P }
function New-Run([string]$Store,[bool]$Finalize,[bool]$Passed) {
    $Id=New-Id
    $Ref=New-BackupSnapshot $Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
    if ($Finalize) {
        $Dir=Join-Path $Runs $Id
        New-Item -ItemType Directory -Path $Dir | Out-Null
        $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.ToString('O');Passed=$Passed;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;DetectedLogErrorCount=0;UnexpectedLogErrorCount=0;KnownLogErrors=@();ProtectedDirectories=@();ExpectedModuleLocations=@();Results=@([ordered]@{Name='Synthetic';Passed=$Passed;Details='Synthetic'})}
        [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),(New-Object Text.UTF8Encoding($false)))
        $null=Complete-BackupRunReference $Store $Runs $Id
    }
    return $Ref
}
function Allow([string]$Name,[string]$Store) { Assert-BackupStartupReady $Store $Runs; Check $Name $true }
function Reject([string]$Name,[string]$Store,[string]$Pattern) {
    $Message=''; try { Assert-BackupStartupReady $Store $Runs } catch { $Message=$_.Exception.Message }
    if ($Message -notlike $Pattern) { throw "Unexpected rejection for ${Name}: $Message" }
    Check $Name $true
}
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+(New-Id)) -Operation {
    $Absent=Join-Path $TestRoot 'Absent'; Allow 'Absent store allowed' $Absent
    Check 'Absent store not initialized' (-not (Test-Path -LiteralPath $Absent))
    $Empty=New-Store; Allow 'Initialized empty store allowed' $Empty
    $Good=New-Store; $A=New-Run $Good $true $true; Allow 'Finalized successful run allowed' $Good
    $null=New-Run $Good $true $false; Allow 'Finalized failed run allowed' $Good
    $null=Restore-BackupSnapshotIsolated $Good $A.SnapshotId (New-Id); Allow 'Completed recovery allowed' $Good
    $Pending=New-Store; $null=New-Run $Pending $false $false; Reject 'Pending outcome blocked' $Pending '*Pending runtime outcome*'
    $Incomplete=New-Store; $R=New-Run $Incomplete $false $false
    $Marker=Join-Path $Incomplete ('Transactions/'+$R.RunId+'.complete.json')
    [IO.File]::Move($Marker,(Join-Path $TestRoot ((New-Id)+'.json')))
    Reject 'Incomplete transaction blocked' $Incomplete '*Incomplete backup transaction*'
    $Unknown=New-Store; $Temp=Join-Path $Unknown 'Transactions/unknown.tmp'; [IO.File]::WriteAllText($Temp,'preserve')
    Reject 'Unknown transaction artifact blocked' $Unknown '*Unknown lifecycle artifact*'
    Check 'Unknown artifact preserved' ([IO.File]::ReadAllText($Temp) -ceq 'preserve')
    $Orphan=New-Store; $R=New-Run $Orphan $true $true
    $P=Join-Path $Orphan ('Transactions/'+$R.RunId+'.json'); [IO.File]::Move($P,(Join-Path $TestRoot ((New-Id)+'.json')))
    Reject 'Orphan reference blocked' $Orphan '*without transaction*'
    $Partial=New-Store; $R=New-Run $Partial $true $true
    New-Item -ItemType Directory -Path (Join-Path $Partial ('Recovery/'+(New-Id))) | Out-Null
    Reject 'Partial recovery blocked' $Partial '*Incomplete isolated recovery*'
    $Changed=New-Store; $R=New-Run $Changed $true $true
    $P=Join-Path $Runs ($R.RunId+'/acceptance.json'); [IO.File]::AppendAllText($P,' ')
    Reject 'Changed acceptance blocked' $Changed '*Noncanonical acceptance report*'
}
Write-Host "Startup tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 13) { throw 'Unexpected startup test count.' }
