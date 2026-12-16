Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupHistorical')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Root=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N')))
$Runs=Join-Path $Root 'Runs'; $Id=[Guid]::NewGuid().ToString('N'); $Dir=Join-Path $Runs $Id
$Old=Join-Path $Dir 'OriginalBackup'
New-Item -ItemType Directory -Path $Old -Force | Out-Null
$Utf8=New-Object Text.UTF8Encoding($false)
$script:Passed=0
function Check($Name,[bool]$Condition) { if (-not $Condition) { throw "Failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Reject($Name,[scriptblock]$Action,[string]$Pattern) { $Message=''; try { $null=& $Action } catch { $Message=$_.Exception.Message }; if ($Message -notlike $Pattern) { throw "Unexpected rejection for ${Name}: $Message" }; Check $Name $true }
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $Hash=Get-BackupTextDigest 'test'
    $Snapshot=[ordered]@{SchemaVersion=1;HashAlgorithm='SHA256';Roots=@([ordered]@{Id='original-config';Directories=@('empty');Files=@([ordered]@{RelativePath='a.txt';Sha256=$Hash;Length=4})},[ordered]@{Id='original-saves';Directories=@();Files=@()})}
    $Names=@('Original configuration and saves backed up and verified','Original configuration unchanged','Original saves unchanged')
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.AddDays(-1).ToString('o');Passed=$true;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;Results=@(foreach ($Name in $Names) { [ordered]@{Name=$Name;Passed=$true;Details='Synthetic'} })}
    $Acceptance=Join-Path $Dir 'acceptance.json'
    [IO.File]::WriteAllText($Acceptance,(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    foreach ($Stage in @('before','after')) {
        [IO.File]::WriteAllLines((Join-Path $Dir ('original-config-'+$Stage+'.txt')),[string[]]@("DIR`tempty","FILE`t$Hash`ta.txt"),$Utf8)
        [IO.File]::WriteAllText((Join-Path $Dir ('original-saves-'+$Stage+'.txt')),'',$Utf8)
    }
    $Log=Join-Path $Old 'Player-before.log'; [IO.File]::WriteAllText($Log,'original log',$Utf8)
    $E=Get-BackupHistoricalEvidence $Runs $Id $Snapshot
    Check 'Historical success and schema preserved' ($E.OriginalOutcome -ceq 'Passed' -and $E.Schema -ceq 'EarlyLegacy')
    Check 'Historical evidence contains six hashes' ($E.Evidence.Count -eq 6)
    Check 'Acceptance raw digest preserved' ($E.Evidence.AcceptanceSha256 -ceq (Get-FileHash -LiteralPath $Acceptance).Hash.ToLowerInvariant())
    Check 'No redundant full backup directories required' (-not (Test-Path (Join-Path $Old 'Config')) -and -not (Test-Path (Join-Path $Old 'Saves')))
    $Report.Passed=$false; [IO.File]::WriteAllText($Acceptance,(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    Check 'Historical failure preserved' ((Get-BackupHistoricalEvidence $Runs $Id $Snapshot).OriginalOutcome -ceq 'Failed')
    $Report.Results[0].Passed=$false; [IO.File]::WriteAllText($Acceptance,(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    Reject 'Failed integrity assertion rejected' { Get-BackupHistoricalEvidence $Runs $Id $Snapshot } '*Required historical integrity assertion*'
    $Report.Results[0].Passed=$true; [IO.File]::WriteAllText($Acceptance,(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
    $Manifest=Join-Path $Dir 'original-config-after.txt'; $Original=[IO.File]::ReadAllBytes($Manifest)
    [IO.File]::WriteAllText($Manifest,'changed',$Utf8)
    Reject 'Changed manifest rejected' { Get-BackupHistoricalEvidence $Runs $Id $Snapshot } '*Historical manifest differs*'
    [IO.File]::WriteAllBytes($Manifest,$Original)
    [IO.File]::Move($Log,($Log+'.preserved'))
    Reject 'Missing log rejected' { Get-BackupHistoricalEvidence $Runs $Id $Snapshot } '*Player-before.log*'
    [IO.File]::Move(($Log+'.preserved'),$Log)
    $E=Get-BackupHistoricalEvidence $Runs $Id $Snapshot
    Check 'Log digest preserved' ($E.Evidence.PlayerBeforeLogSha256 -ceq (Get-FileHash -LiteralPath $Log).Hash.ToLowerInvariant())
}
Write-Host "Historical evidence tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 9) { throw 'Unexpected historical evidence test count.' }
