Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Runner=Split-Path -Parent $PSScriptRoot
$Root=Assert-BackupPathSafe (Join-Path $Runner ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $Root -Force | Out-Null
$Runs=Join-Path $Root 'Runs'; $Store=Join-Path $Root 'Store'; $Config=Join-Path $Root 'Config'; $Saves=Join-Path $Root 'Saves'
New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'synthetic')
$script:Passed=0
function Check($Name,[bool]$Condition) { if (-not $Condition) { throw "Failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Reject($Name,[scriptblock]$Action,[string]$Pattern) { $Message=''; try { $null=& $Action } catch { $Message=$_.Exception.Message }; if ($Message -notlike $Pattern) { throw "Unexpected rejection for ${Name}: $Message" }; Check $Name $true }
function Save-Report($Report) { [IO.File]::WriteAllText($Path,(ConvertTo-Json -InputObject $Report -Depth 40),(New-Object Text.UTF8Encoding($false))) }
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $null=Initialize-BackupStore $Store
    $Id=[Guid]::NewGuid().ToString('N')
    $null=New-BackupSnapshot $Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
    $Dir=Join-Path $Runs $Id; New-Item -ItemType Directory -Path $Dir | Out-Null
    $Path=Join-Path $Dir 'acceptance.json'
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.AddDays(-1).ToString('o');Passed=$true;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;DetectedLogErrorCount=0;UnexpectedLogErrorCount=0;KnownLogErrors=@();ProtectedDirectories=@();ExpectedModuleLocations=@();Results=@([ordered]@{Name='Synthetic';Passed=$true;Details='Synthetic'})}
    Save-Report $Report
    Check 'Current parser classification' ((Read-BackupAcceptanceReport $Runs $Id).Schema -ceq 'Current')
    Check 'Historical current schema classification' ((Read-BackupAcceptanceReport $Runs $Id -Historical).Schema -ceq 'Current')
    Reject 'Native timestamp protection retained' { Complete-BackupRunReference $Store $Runs $Id } '*Acceptance predates reference*'
    $Report.Remove('ProtectedDirectories'); $Report.Remove('ExpectedModuleLocations'); Save-Report $Report
    $Parsed=Read-BackupAcceptanceReport $Runs $Id -Historical
    Check 'Legacy diagnostics classification' ($Parsed.Schema -ceq 'LegacyDiagnostics')
    Check 'Legacy protection metadata not fabricated' ('ProtectedDirectories' -cnotin $Parsed.Report.PSObject.Properties.Name)
    Reject 'Native rejects legacy diagnostics' { Read-BackupAcceptanceReport $Runs $Id } '*Unexpected snapshot fields*'
    $Report.Remove('DetectedLogErrorCount'); $Report.Remove('UnexpectedLogErrorCount'); $Report.Remove('KnownLogErrors'); Save-Report $Report
    $Parsed=Read-BackupAcceptanceReport $Runs $Id -Historical
    Check 'Early legacy classification' ($Parsed.Schema -ceq 'EarlyLegacy')
    Check 'Missing error counts not fabricated' ('UnexpectedLogErrorCount' -cnotin $Parsed.Report.PSObject.Properties.Name)
    Reject 'Native rejects early legacy' { Complete-BackupRunReference $Store $Runs $Id } '*Unexpected snapshot fields*'
    $Report['UnknownField']='unexpected'; Save-Report $Report
    Reject 'Unknown historical schema rejected' { Read-BackupAcceptanceReport $Runs $Id -Historical } '*Unexpected snapshot fields*'
    $Report.Remove('UnknownField'); $Report['Passed']='true'; Save-Report $Report
    Reject 'Historical string boolean rejected' { Read-BackupAcceptanceReport $Runs $Id -Historical } '*Invalid acceptance boolean*'
    Check 'Parser never publishes an outcome' (-not [IO.File]::Exists((Join-Path $Store ('References/'+$Id+'.outcome.json'))))
}
Write-Host "Acceptance parser tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 12) { throw 'Unexpected parser test count.' }
