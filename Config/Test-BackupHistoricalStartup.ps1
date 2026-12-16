Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupHistorical','BackupHistoricalProvenance','BackupHistoricalCompletion','BackupHistoricalImport','BackupStartup','BackupReconciliation')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Root=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N')))
$Store=Join-Path $Root 'Store'; $Runs=Join-Path $Root 'Runs'; $Id=[Guid]::NewGuid().ToString('N'); $Dir=Join-Path $Runs $Id; $Old=Join-Path $Dir 'OriginalBackup'; $Config=Join-Path $Old 'Config'; $Saves=Join-Path $Old 'Saves'
New-Item -ItemType Directory -Path $Config,$Saves -Force | Out-Null
$Utf8=New-Object Text.UTF8Encoding($false)
$script:Passed=0
function Check($Name,[bool]$Condition) { if (-not $Condition) { throw "Failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Reject($Name,[scriptblock]$Action,[string]$Pattern) { $Message=''; try { $null=& $Action } catch { $Message=$_.Exception.Message }; if ($Message -notlike $Pattern) { throw "Unexpected rejection for ${Name}: $Message" }; Check $Name $true }
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $null=Initialize-BackupStore $Store
    [IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'test',$Utf8)
    [IO.File]::WriteAllText((Join-Path $Old 'Player-before.log'),'log',$Utf8)
    $CM=@(Get-BackupSourceTree $Config); $SM=@(Get-BackupSourceTree $Saves)
    foreach ($Stage in @('before','after')) {
        [IO.File]::WriteAllLines((Join-Path $Dir ('original-config-'+$Stage+'.txt')),[string[]]$CM,$Utf8)
        [IO.File]::WriteAllLines((Join-Path $Dir ('original-saves-'+$Stage+'.txt')),[string[]]$SM,$Utf8)
    }
    $Names=@('Original configuration and saves backed up and verified','Original configuration unchanged','Original saves unchanged')
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.AddDays(-1).ToString('o');Passed=$false;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;Results=@(foreach ($Name in $Names) { [ordered]@{Name=$Name;Passed=$true;Details='Synthetic'} })}
    [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    $Before=(Get-FileHash -LiteralPath (Join-Path $Dir 'acceptance.json')).Hash
    $State=Import-BackupHistoricalRun $Store $Runs $Id
    Assert-BackupStartupReady $Store $Runs
    Check 'Completed historical import permits startup' $true
    $Effective=Get-BackupEffectiveReference $Store $Runs $Id
    Check 'Effective historical outcome preserved' ($Effective.RunOutcome -ceq 'Failed' -and $Effective.Origin -ceq 'HistoricalFullBackup' -and -not $Effective.CleanupEligible)
    Reject 'Native outcome publisher rejects historical run' { Complete-BackupRunReference $Store $Runs $Id } '*Historical recovery state*'
    Reject 'Native reconciliation rejects historical run' { Complete-BackupInterruptedOutcome $Store $Runs $Id } '*Historical recovery state*'
    Reject 'Native acknowledgment rejects historical run' { Confirm-BackupInterruptedRun $Store $Runs $Id 'Synthetic review' } '*Historical recovery state*'
    foreach ($Rel in @(('Transactions/'+$Id+'.import.complete.json'),('References/'+$Id+'.historical.json'),('Transactions/'+$Id+'.import.json'))) {
        $Path=Resolve-BackupStorePath $Store $Rel
        $Saved=Join-Path $Root 'record.preserved.json'
        [IO.File]::Move($Path,$Saved)
        try { Reject "Missing historical record blocks startup: $Rel" { Assert-BackupStartupReady $Store $Runs } '*json*' }
        finally { [IO.File]::Move($Saved,$Path) }
    }
    $Log=Join-Path $Old 'Player-before.log'
    [IO.File]::WriteAllText($Log,'altered',$Utf8)
    Reject 'Changed historical evidence blocks startup' { Assert-BackupStartupReady $Store $Runs } '*evidence mismatch*'
    [IO.File]::WriteAllText($Log,'log',$Utf8)
    $Recovery=Restore-BackupSnapshotIsolated $Store $State.SnapshotId ([Guid]::NewGuid().ToString('N'))
    Assert-BackupStartupReady $Store $Runs
    Check 'Historical reconstruction recognized by startup' $true
    $Other=[Guid]::NewGuid().ToString('N')
    Write-BackupImmutableText $Store ('Transactions/'+$Other+'.import.json') '{}'
    Reject 'Orphan import intent blocks startup' { Assert-BackupStartupReady $Store $Runs } '?*'
}
Write-Host "Historical startup tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 11) { throw 'Unexpected historical startup test count.' }
