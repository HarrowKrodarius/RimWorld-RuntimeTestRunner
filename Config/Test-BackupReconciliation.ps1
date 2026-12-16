Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupStartup','BackupReconciliation')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Root=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $Root | Out-Null
$Runs=Join-Path $Root 'Runs'; $Config=Join-Path $Root 'Config'; $Saves=Join-Path $Root 'Saves'
New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
$script:Passed=0
function Check($Name,[bool]$Condition) { if (-not $Condition) { throw "Failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Fixture {
    $Id=[Guid]::NewGuid().ToString('N'); $Store=Join-Path $Root $Id; $null=Initialize-BackupStore $Store
    $C=@(Get-BackupSourceTree $Config); $S=@(Get-BackupSourceTree $Saves)
    $Ref=New-BackupSnapshot $Store $Id $Config $C $Saves $S
    $Dir=Join-Path $Runs $Id; New-Item -ItemType Directory -Path $Dir | Out-Null
    [IO.File]::Copy((Join-Path $Store ('References/'+$Id+'.json')),(Join-Path $Dir 'backup-reference.json'))
    foreach ($Stage in @('before','after')) {
        [IO.File]::WriteAllText((Join-Path $Dir ('original-config-'+$Stage+'.txt')),($C -join "`n"))
        [IO.File]::WriteAllText((Join-Path $Dir ('original-saves-'+$Stage+'.txt')),($S -join "`n"))
    }
    $Results=@(foreach ($Name in @('Original configuration unchanged','Original saves unchanged','Recovery snapshot and reference unchanged and verified')) { [ordered]@{Name=$Name;Passed=$true;Details='Synthetic'} })
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.ToString('O');Passed=$true;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;DetectedLogErrorCount=0;UnexpectedLogErrorCount=0;KnownLogErrors=@();ProtectedDirectories=@();ExpectedModuleLocations=@();Results=$Results}
    [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),(New-Object Text.UTF8Encoding($false)))
    return [PSCustomObject]@{Id=$Id;Store=$Store;Dir=$Dir;Ref=$Ref;Report=$Report}
}
function Reject($Name,$F,$Pattern) {
    $Message=''; try { $null=Complete-BackupInterruptedOutcome $F.Store $Runs $F.Id } catch { $Message=$_.Exception.Message }
    if ($Message -notlike $Pattern) { throw "Unexpected rejection for ${Name}: $Message" }
    Check $Name (-not (Test-Path -LiteralPath (Join-Path $F.Store ('References/'+$F.Id+'.outcome.json'))))
}
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $F=Fixture; $P=Join-Path $F.Dir 'backup-reference.json'; $Hash=(Get-FileHash -LiteralPath $P).Hash
    $O=Complete-BackupInterruptedOutcome $F.Store $Runs $F.Id
    Check 'Verified pending outcome finalized' ($O.RunOutcome -ceq 'Passed')
    Assert-BackupStartupReady $F.Store $Runs; Check 'Startup allowed after reconciliation' $true
    $Again=Complete-BackupInterruptedOutcome $F.Store $Runs $F.Id
    Check 'Repeated reconciliation idempotent' ($Again.AcceptanceSha256 -ceq $O.AcceptanceSha256)
    Check 'Reference unchanged' ((Get-FileHash -LiteralPath $P).Hash -ceq $Hash)
    $F=Fixture; [IO.File]::Move((Join-Path $F.Dir 'acceptance.json'),(Join-Path $F.Dir 'acceptance.preserved')); Reject 'Missing acceptance rejected' $F '*acceptance.json*'
    $F=Fixture; [IO.File]::AppendAllText((Join-Path $F.Dir 'backup-reference.json'),' '); Reject 'Changed reference rejected' $F '*Reference evidence mismatch*'
    $F=Fixture; [IO.File]::AppendAllText((Join-Path $F.Dir 'original-config-before.txt'),'changed'); Reject 'Changed before manifest rejected' $F '*Recorded manifest differs*'
    $F=Fixture; [IO.File]::WriteAllText((Join-Path $F.Dir 'original-saves-after.txt'),'changed'); Reject 'Changed after manifest rejected' $F '*Recorded manifest differs*'
    $F=Fixture; $F.Report.Results=@($F.Report.Results | Select-Object -First 2); [IO.File]::WriteAllText((Join-Path $F.Dir 'acceptance.json'),(ConvertTo-Json -InputObject $F.Report -Depth 40),(New-Object Text.UTF8Encoding($false))); Reject 'Missing integrity assertion rejected' $F '*Required integrity assertion*'
    $F=Fixture; $P=Join-Path $F.Store ('Transactions/'+$F.Id+'.complete.json'); [IO.File]::Move($P,(Join-Path $Root ($F.Id+'.preserved'))); Reject 'Incomplete transaction rejected' $F '*Incomplete backup transaction*'
}
Write-Host "Reconciliation tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 10) { throw 'Unexpected test count.' }
