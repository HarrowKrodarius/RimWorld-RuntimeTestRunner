Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Parent = Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot = Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Store=Join-Path $TestRoot 'Store'; $Runs=Join-Path $TestRoot 'Runs'; $Config=Join-Path $TestRoot 'Config'; $Saves=Join-Path $TestRoot 'Saves'
$null=Initialize-BackupStore $Store
New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
$CM=@(Get-BackupSourceTree $Config); $SM=@(Get-BackupSourceTree $Saves)
$script:Passed=0
function Check([string]$Label,[bool]$Condition) { if (-not $Condition) { throw "Test failed: $Label" }; $script:Passed++; Write-Host "[PASS] $Label" }
function Reject([string]$Label,[scriptblock]$Operation,[string]$Reason) { $Message=''; try { $null=& $Operation } catch { $Message=$_.Exception.Message }; Check $Label ($Message -like $Reason) }
function New-TestRun {
    $Id=[Guid]::NewGuid().ToString('N')
    $null=New-BackupSnapshot $Store $Id $Config $CM $Saves $SM
    New-Item -ItemType Directory -Path (Join-Path $Runs $Id) | Out-Null
    return $Id
}
function New-Report([string]$Id,[bool]$Pass,[bool]$Forced) {
    return [ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.ToString('O');Passed=$Pass;GameStarted=$true;GameExited=$true;ForcedShutdown=$Forced;DetectedLogErrorCount=0;UnexpectedLogErrorCount=0;KnownLogErrors=@();ProtectedDirectories=@();ExpectedModuleLocations=@();Results=@([ordered]@{Name='Synthetic';Passed=$Pass;Details='Synthetic'})}
}
function Save-Report([string]$Id,$Report) { [IO.File]::WriteAllText((Join-Path $Runs ($Id+'/acceptance.json')),(ConvertTo-Json -InputObject $Report -Depth 40),(New-Object Text.UTF8Encoding($false))) }
$Id=New-TestRun
$Original=Join-Path $Store ('References/'+$Id+'.json')
$OriginalHash=(Get-FileHash -LiteralPath $Original).Hash
Check 'Initial effective outcome pending' ((Get-BackupEffectiveReference $Store $Runs $Id).RunOutcome -ceq 'Pending')
Reject 'Missing acceptance rejected' { Complete-BackupRunReference $Store $Runs $Id } '*acceptance.json*'
$Report=New-Report $Id $true $false
Save-Report $Id $Report
$Outcome=Complete-BackupRunReference $Store $Runs $Id
Check 'Passed outcome published' ($Outcome.RunOutcome -ceq 'Passed')
Check 'Acceptance digest matches' ($Outcome.AcceptanceSha256 -ceq (Get-FileHash -LiteralPath (Join-Path $Runs ($Id+'/acceptance.json'))).Hash.ToLowerInvariant())
Check 'Original reference unchanged' ((Get-FileHash -LiteralPath $Original).Hash -ceq $OriginalHash)
$Side=Join-Path $Store ('References/'+$Id+'.outcome.json'); $SideHash=(Get-FileHash -LiteralPath $Side).Hash
$null=Complete-BackupRunReference $Store $Runs $Id
Check 'Identical finalization idempotent' ((Get-FileHash -LiteralPath $Side).Hash -ceq $SideHash)
$Effective=Get-BackupEffectiveReference $Store $Runs $Id
Check 'Effective passed but no deletion authorization' ($Effective.RunOutcome -ceq 'Passed' -and -not $Effective.CleanupEligible)
$Report.Profile='Changed'; Save-Report $Id $Report
Reject 'Changed acceptance rejected' { Complete-BackupRunReference $Store $Runs $Id } '*Conflicting backup outcome*'
Reject 'Changed evidence detected on read' { Get-BackupEffectiveReference $Store $Runs $Id } '*Conflicting backup outcome*'
Check 'Original outcome preserved' ((Get-FileHash -LiteralPath $Side).Hash -ceq $SideHash)
$Id=New-TestRun; Save-Report $Id (New-Report $Id $false $true)
$Outcome=Complete-BackupRunReference $Store $Runs $Id
Check 'Failed forced shutdown protected' ($Outcome.RunOutcome -ceq 'Failed' -and $Outcome.ForcedShutdown -and -not (Get-BackupEffectiveReference $Store $Runs $Id).CleanupEligible)
$Id=New-TestRun; Save-Report $Id (New-Report $Id $true $true)
Check 'Passed forced shutdown still protected' ((Complete-BackupRunReference $Store $Runs $Id).ForcedShutdown -and -not (Get-BackupEffectiveReference $Store $Runs $Id).CleanupEligible)
$Id=New-TestRun; $Report=New-Report $Id $true $false; $Report.RunId=[Guid]::NewGuid().ToString('N'); Save-Report $Id $Report
Reject 'Wrong run identity rejected' { Complete-BackupRunReference $Store $Runs $Id } '*run identity mismatch*'
$Report.RunId=$Id; $Report.Passed='true'; Save-Report $Id $Report
Reject 'String boolean rejected' { Complete-BackupRunReference $Store $Runs $Id } '*Invalid acceptance boolean*'
$Report.Passed=$true; $Report.GameExited=$false; Save-Report $Id $Report
Reject 'Contradictory acceptance rejected' { Complete-BackupRunReference $Store $Runs $Id } '*Contradictory successful acceptance*'
Check 'Rejected acceptance published nothing' (-not [IO.File]::Exists((Join-Path $Store ('References/'+$Id+'.outcome.json'))))
$Completion=Join-Path $Store ('Transactions/'+$Id+'.complete.json')
[IO.File]::Move($Completion,($Completion+'.preserved'))
Reject 'Incomplete transaction rejected' { Complete-BackupRunReference $Store $Runs $Id } '*Incomplete backup transaction*'
Write-Host "Outcome tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 17) { throw 'Unexpected outcome test count.' }
