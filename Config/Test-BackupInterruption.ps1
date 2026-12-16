Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupStartup')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Root=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $Root -Force | Out-Null
$Runs=Join-Path $Root 'Runs'; $Config=Join-Path $Root 'Config'; $Saves=Join-Path $Root 'Saves'
New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
$script:Passed=0
function Check($Name,[bool]$Condition) { if (-not $Condition) { throw "Failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Fixture {
    $Id=[Guid]::NewGuid().ToString('N'); $Store=Join-Path $Root $Id; $null=Initialize-BackupStore $Store
    $Ref=New-BackupSnapshot $Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
    $Dir=Join-Path $Runs $Id; New-Item -ItemType Directory -Path $Dir | Out-Null
    [IO.File]::Copy((Join-Path $Store ('References/'+$Id+'.json')),(Join-Path $Dir 'backup-reference.json'))
    return [PSCustomObject]@{Id=$Id;Store=$Store;Dir=$Dir;Ref=$Ref}
}
function Reject($Name,[scriptblock]$Action,[string]$Pattern) {
    $Message=''; try { & $Action | Out-Null } catch { $Message=$_.Exception.Message }
    Check $Name ($Message -like $Pattern)
}
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $F=Fixture
    $P=Join-Path $F.Store ('References/'+$F.Id+'.json'); $Hash=(Get-FileHash -LiteralPath $P).Hash
    Reject 'Pending run blocked before review' { Assert-BackupStartupReady $F.Store $Runs } '*Pending runtime outcome*'
    Reject 'Empty review reason rejected' { Confirm-BackupInterruptedRun $F.Store $Runs $F.Id ' ' } '*review reason*'
    $R=Confirm-BackupInterruptedRun $F.Store $Runs $F.Id 'Reviewed synthetic interruption'
    Check 'Acknowledgment remains protected' ($R.Disposition -ceq 'Interrupted' -and -not $R.CleanupEligible)
    Assert-BackupStartupReady $F.Store $Runs; Check 'Reviewed complete interruption allows startup' $true
    $Again=Confirm-BackupInterruptedRun $F.Store $Runs $F.Id 'Reviewed synthetic interruption'
    Check 'Repeated review idempotent' ($Again.ReviewedUtc -ceq $R.ReviewedUtc)
    Check 'Original reference unchanged' ((Get-FileHash -LiteralPath $P).Hash -ceq $Hash)
    Check 'No successful outcome fabricated' ((Get-BackupEffectiveReference $F.Store $Runs $F.Id).RunOutcome -ceq 'Pending' -and -not (Test-Path (Join-Path $F.Store ('References/'+$F.Id+'.outcome.json'))))
    Reject 'Conflicting reason rejected' { Confirm-BackupInterruptedRun $F.Store $Runs $F.Id 'Different reason' } '*Conflicting interruption review reason*'
    [IO.File]::WriteAllText((Join-Path $F.Dir 'acceptance.json'),'{}')
    Reject 'Later acceptance blocks startup' { Assert-BackupStartupReady $F.Store $Runs } '*Acceptance or outcome exists*'
    $F=Fixture; [IO.File]::AppendAllText((Join-Path $F.Dir 'backup-reference.json'),' ')
    Reject 'Changed reference rejected' { Confirm-BackupInterruptedRun $F.Store $Runs $F.Id 'Reviewed' } '*Reference evidence mismatch*'
    $F=Fixture; $P=Join-Path $F.Store ('Transactions/'+$F.Id+'.complete.json'); [IO.File]::Move($P,(Join-Path $Root ($F.Id+'.preserved')))
    Reject 'Incomplete transaction still blocked' { Confirm-BackupInterruptedRun $F.Store $Runs $F.Id 'Reviewed' } '*Incomplete backup transaction*'
}
Write-Host "Interruption tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 11) { throw 'Unexpected test count.' }
