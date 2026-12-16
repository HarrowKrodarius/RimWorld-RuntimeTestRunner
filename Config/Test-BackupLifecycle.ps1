Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Parent=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot=Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Store=Join-Path $TestRoot 'Store'; $Runs=Join-Path $TestRoot 'Runs'; $Config=Join-Path $TestRoot 'Config'; $Saves=Join-Path $TestRoot 'Saves'
$LockName='GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')
$script:Passed=0
function Check([string]$Label,[bool]$Condition) { if (-not $Condition) { throw "Test failed: $Label" }; $script:Passed++; Write-Host "[PASS] $Label" }
function Reject([string]$Label,[scriptblock]$Operation,[string]$Reason) { $Message=''; try { $null=& $Operation } catch { $Message=$_.Exception.Message }; if ($Message -cne $Reason) { throw "Unexpected rejection for ${Label}: $Message" }; Check $Label $true }
function New-Id { [Guid]::NewGuid().ToString('N') }
function Count-Files([string]$Relative) { return @(Get-ChildItem -LiteralPath (Join-Path $Store $Relative) -File -Recurse -Force).Count }
function New-TestRun([string]$Id,[bool]$Pass) {
    $Ref=New-BackupSnapshot $Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
    $Dir=Join-Path $Runs $Id
    New-Item -ItemType Directory -Path $Dir | Out-Null
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.ToString('O');Passed=$Pass;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;DetectedLogErrorCount=0;UnexpectedLogErrorCount=0;KnownLogErrors=@();ProtectedDirectories=@();ExpectedModuleLocations=@();Results=@([ordered]@{Name='Synthetic';Passed=$Pass;Details='Synthetic'})}
    [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),(New-Object Text.UTF8Encoding($false)))
    $null=Complete-BackupRunReference $Store $Runs $Id
    return $Ref
}
Invoke-BackupOperationLocked -LockName $LockName -Operation {
    $null=Initialize-BackupStore $Store
    New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $Config 'Empty') | Out-Null
    [IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
    [IO.File]::WriteAllText((Join-Path $Saves 'b.txt'),'shared')
    $OldCM=@(Get-BackupSourceTree $Config); $OldSM=@(Get-BackupSourceTree $Saves)
    $Refs=@(for ($i=0;$i -lt 20;$i++) { New-TestRun (New-Id) ($i -ne 19) })
    $OldId=$Refs[0].SnapshotId
    Check 'Twenty runs share one snapshot ID' ($Refs.Count -eq 20 -and @($Refs.SnapshotId | Select-Object -Unique).Count -eq 1)
    Check 'Exactly one physical snapshot' ((Count-Files 'Snapshots') -eq 1)
    Check 'Exactly one unique physical object' ((Count-Files 'Objects') -eq 1)
    Check 'Twenty distinct run references' (@($Refs.RunId | Select-Object -Unique).Count -eq 20 -and (Count-Files 'References') -eq 40)
    $States=@(foreach ($Ref in $Refs) { Get-BackupEffectiveReference $Store $Runs $Ref.RunId })
    Check 'Independent outcomes verified' (@($States | Where-Object RunOutcome -eq 'Passed').Count -eq 19 -and @($States | Where-Object RunOutcome -eq 'Failed').Count -eq 1)
    Check 'All transactions complete and protected' (@($States | Where-Object { $_.TransactionState -ne 'Complete' -or $_.CleanupEligible }).Count -eq 0)
    Assert-BackupSourceManifest $Config $OldCM; Assert-BackupSourceManifest $Saves $OldSM
    Check 'Twenty runs leave original sources unchanged' $true
    [IO.File]::WriteAllText((Join-Path $Saves 'b.txt'),'changed')
    $NewSM=@(Get-BackupSourceTree $Saves)
    $NewRef=New-TestRun (New-Id) $true
    Check 'Changed source produces second snapshot' ($NewRef.SnapshotId -cne $OldId -and (Count-Files 'Snapshots') -eq 2)
    Check 'Only one additional unique object' ((Count-Files 'Objects') -eq 2)
    $OldRecovery=Restore-BackupSnapshotIsolated $Store $OldId (New-Id)
    Assert-BackupSourceManifest (Join-Path $OldRecovery 'original-config') $OldCM; Assert-BackupSourceManifest (Join-Path $OldRecovery 'original-saves') $OldSM
    Check 'Original snapshot reconstructed exactly' $true
    $NewRecovery=Restore-BackupSnapshotIsolated $Store $NewRef.SnapshotId (New-Id)
    Assert-BackupSourceManifest (Join-Path $NewRecovery 'original-config') $OldCM; Assert-BackupSourceManifest (Join-Path $NewRecovery 'original-saves') $NewSM
    Check 'Changed snapshot reconstructed exactly' $true
    # Capture immutable objects and snapshots before injecting faults.
    $Before=@(foreach ($Category in @('Objects','Snapshots')) { Get-ChildItem -LiteralPath (Join-Path $Store $Category) -File -Recurse | ForEach-Object { $_.FullName+'|'+(Get-FileHash -LiteralPath $_.FullName).Hash } })
    $FaultId=New-Id
    # Scoped test-only interception: fail just before the transaction completion marker.
    & {
        $OriginalWriter=${function:Write-BackupImmutableText}
        function Write-BackupImmutableText { param([string]$Root,[string]$RelativePath,[string]$Text)
            if ($RelativePath -ceq ('Transactions/'+$FaultId+'.complete.json')) { throw 'Injected transaction publication failure.' }
            & $OriginalWriter $Root $RelativePath $Text
        }
        Reject 'Transaction publication fault propagated' { New-BackupSnapshot $Store $FaultId $Config $OldCM $Saves $NewSM } 'Injected transaction publication failure.'
    }
    $FaultState=Get-BackupTransactionState $Store $FaultId
    Check 'Reference without completion remains incomplete' ($FaultState.TransactionState -ceq 'Incomplete' -and $FaultState.HasReference -and -not $FaultState.HasCompletion -and -not $FaultState.CleanupEligible)
    Reject 'Incomplete transaction cannot finalize' { Complete-BackupRunReference $Store $Runs $FaultId } 'Incomplete backup transaction.'
    $RecoveryId=New-Id
    $Partial=Join-Path $Store ('Recovery/'+$RecoveryId)
    # Fail after the first reconstructed tree has been verified, before the second begins.
    & {
        $OriginalVerifier=${function:Assert-BackupSourceManifest}
        function Assert-BackupSourceManifest { param([string]$Source,[AllowEmptyCollection()][string[]]$Manifest)
            & $OriginalVerifier $Source $Manifest
            if ($Source -ceq (Join-Path $Partial 'original-config')) { throw 'Injected mid-recovery failure.' }
        }
        Reject 'Mid-recovery fault propagated' { Restore-BackupSnapshotIsolated $Store $OldId $RecoveryId } 'Injected mid-recovery failure.'
    }
    Check 'Partial recovery retained without completion' ([IO.File]::Exists((Join-Path $Partial 'request.json')) -and [IO.File]::Exists((Join-Path $Partial 'original-config/a.txt')) -and -not [IO.Directory]::Exists((Join-Path $Partial 'original-saves')) -and -not [IO.File]::Exists((Join-Path $Partial 'complete.json')))
    Reject 'Partial recovery destination cannot be overwritten' { Restore-BackupSnapshotIsolated $Store $OldId $RecoveryId } 'Recovery destination already exists.'
    $After=@(foreach ($Category in @('Objects','Snapshots')) { Get-ChildItem -LiteralPath (Join-Path $Store $Category) -File -Recurse | ForEach-Object { $_.FullName+'|'+(Get-FileHash -LiteralPath $_.FullName).Hash } })
    Check 'Faults leave existing objects and snapshots unchanged' (@(Compare-Object $Before $After -CaseSensitive).Count -eq 0)
    Assert-BackupSnapshot $Store $OldId; Assert-BackupSnapshot $Store $NewRef.SnapshotId
    Check 'Both snapshots remain verifiable after failures' $true
    Assert-BackupSourceManifest $Config $OldCM; Assert-BackupSourceManifest $Saves $NewSM
    Check 'Source trees preserved after failures' $true
}
Write-Host "Lifecycle tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 20) { throw 'Unexpected lifecycle test count.' }
