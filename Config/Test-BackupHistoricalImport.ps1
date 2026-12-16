Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupHistorical','BackupHistoricalProvenance','BackupHistoricalCompletion','BackupHistoricalImport')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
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
    Check 'Historical failed import completed' ($State.RunOutcome -ceq 'Failed' -and $State.Origin -ceq 'HistoricalFullBackup' -and -not $State.CleanupEligible)
    Check 'Original acceptance unchanged' ((Get-FileHash -LiteralPath (Join-Path $Dir 'acceptance.json')).Hash -ceq $Before)
    Assert-BackupSourceManifest $Config $CM; Assert-BackupSourceManifest $Saves $SM
    Check 'Original full copies retained' $true
    $Paths=@(Get-ChildItem -LiteralPath $Store -File -Recurse | Sort-Object FullName)
    $Hashes=@($Paths | ForEach-Object { $_.FullName+' '+(Get-FileHash -LiteralPath $_.FullName).Hash })
    $Again=Import-BackupHistoricalRun $Store $Runs $Id
    $After=@(Get-ChildItem -LiteralPath $Store -File -Recurse | Sort-Object FullName | ForEach-Object { $_.FullName+' '+(Get-FileHash -LiteralPath $_.FullName).Hash })
    Check 'Completed import idempotent' ($Again.SnapshotId -ceq $State.SnapshotId -and ($Hashes -join "`n") -ceq ($After -join "`n"))
    $Report.Profile='Changed'; [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    Reject 'Conflicting repeated import rejected' { Import-BackupHistoricalRun $Store $Runs $Id } '*evidence mismatch*'
    $Report.Profile='Synthetic'; [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    $CP=Join-Path $Store ('Transactions/'+$Id+'.import.complete.json')
    [IO.File]::Move($CP,(Join-Path $Root 'completion.preserved.json'))
    Reject 'Incomplete repeated import rejected' { Import-BackupHistoricalRun $Store $Runs $Id } '*incomplete recovery state*'
    [IO.File]::Move((Join-Path $Root 'completion.preserved.json'),$CP)
    $Recovery=Restore-BackupSnapshotIsolated $Store $State.SnapshotId ([Guid]::NewGuid().ToString('N'))
    Assert-BackupSourceManifest (Join-Path $Recovery 'original-config') $CM
    Assert-BackupSourceManifest (Join-Path $Recovery 'original-saves') $SM
    Check 'Imported snapshot independently reconstructed' $true
    Check 'Restored completion validates' ((Get-BackupHistoricalCompletion $Store $Runs $Id).SnapshotId -ceq $State.SnapshotId)
}
Write-Host "Historical import tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 8) { throw 'Unexpected historical import test count.' }
