Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupStartup','BackupHistorical','BackupHistoricalProvenance','BackupHistoricalCompletion','BackupHistoricalImport')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Root=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N')))
$Store=Join-Path $Root 'Store'; $Runs=Join-Path $Root 'Runs'; $Config=Join-Path $Root 'Config'; $Saves=Join-Path $Root 'Saves'
New-Item -ItemType Directory -Path $Runs,$Config,$Saves -Force | Out-Null
$Utf8=New-Object Text.UTF8Encoding($false)
$script:Passed=0
function Check($Name,[bool]$Condition) { if (-not $Condition) { throw "Failed: $Name" }; $script:Passed++; Write-Host "[PASS] $Name" }
function Count-Files($Relative) { return @(Get-ChildItem -LiteralPath (Join-Path $Store $Relative) -File -Recurse -Force).Count }
function Inventory($Path) { return @(Get-ChildItem -LiteralPath $Path -File -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName+' '+(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }) }
function Save-Report($Id,[bool]$Pass,[int]$Schema,[bool]$Historical) {
    $Time=[DateTime]::UtcNow
    if ($Historical) { $Time=$Time.AddDays(-1) }
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Combined';CompletedUtc=$Time.ToString('o');Passed=$Pass;GameStarted=$true;GameExited=$true;ForcedShutdown=$false}
    if ($Schema -ge 12) { $Report['DetectedLogErrorCount']=0; $Report['UnexpectedLogErrorCount']=0; $Report['KnownLogErrors']=@() }
    if ($Schema -eq 14) { $Report['ProtectedDirectories']=@(); $Report['ExpectedModuleLocations']=@() }
    $Report['Results']=@(foreach ($Name in @('Original configuration and saves backed up and verified','Original configuration unchanged','Original saves unchanged')) { [ordered]@{Name=$Name;Passed=$true;Details='Synthetic'} })
    if (-not $Pass) { $Report['Results']+=@([ordered]@{Name='Synthetic gameplay failure';Passed=$false;Details='Synthetic'}) }
    [IO.File]::WriteAllText((Join-Path $Runs ($Id+'/acceptance.json')),(ConvertTo-Json -InputObject $Report -Depth 40),$Utf8)
}
Invoke-BackupOperationLocked -Operation {
    $null=Initialize-BackupStore $Store
    [IO.File]::WriteAllText((Join-Path $Config 'config.xml'),'shared configuration',$Utf8)
    [IO.File]::WriteAllText((Join-Path $Saves 'save.rws'),'shared save',$Utf8)
    $Native=@(foreach ($i in 1..2) {
        $Id=[Guid]::NewGuid().ToString('N'); New-Item -ItemType Directory -Path (Join-Path $Runs $Id) | Out-Null
        $Ref=New-BackupSnapshot $Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
        Save-Report $Id $true 14 $false
        $null=Complete-BackupRunReference $Store $Runs $Id
        $Ref
    })
    $Sid=$Native[0].SnapshotId
    Assert-BackupStartupReady $Store $Runs
    Check 'Two native runs share one snapshot and two objects' ($Native[1].SnapshotId -ceq $Sid -and (Count-Files 'Snapshots') -eq 1 -and (Count-Files 'Objects') -eq 2)
    $NativeBefore=Inventory $Store
    $Historical=@(foreach ($i in 1..11) {
        $Id=[Guid]::NewGuid().ToString('N'); $Dir=Join-Path $Runs $Id; $Old=Join-Path $Dir 'OriginalBackup'; $C=Join-Path $Old 'Config'; $S=Join-Path $Old 'Saves'
        New-Item -ItemType Directory -Path $C,$S -Force | Out-Null
        $Content=if ($i -eq 11) {'distinct configuration'} else {'shared configuration'}
        [IO.File]::WriteAllText((Join-Path $C 'config.xml'),$Content,$Utf8)
        [IO.File]::WriteAllText((Join-Path $S 'save.rws'),'shared save',$Utf8)
        [IO.File]::WriteAllText((Join-Path $Old 'Player-before.log'),('historical log '+$i),$Utf8)
        $CM=@(Get-BackupSourceTree $C); $SM=@(Get-BackupSourceTree $S)
        foreach ($Stage in @('before','after')) {
            [IO.File]::WriteAllLines((Join-Path $Dir ('original-config-'+$Stage+'.txt')),[string[]]$CM,$Utf8)
            [IO.File]::WriteAllLines((Join-Path $Dir ('original-saves-'+$Stage+'.txt')),[string[]]$SM,$Utf8)
        }
        $Schema=if ($i -eq 11) {9} elseif ($i -eq 5) {12} else {14}
        $Pass=$i -le 8
        Save-Report $Id $Pass $Schema $true
        [PSCustomObject]@{Id=$Id;Pass=$Pass;Schema=$Schema;CM=$CM;SM=$SM}
    })
    $Original=Inventory $Runs
    $States=@(foreach ($H in $Historical) { $State=Import-BackupHistoricalRun $Store $Runs $H.Id; Assert-BackupStartupReady $Store $Runs; $State })
    Check 'Eleven historical references imported' ($States.Count -eq 11 -and (Count-Files 'References') -eq 37 -and (Count-Files 'Transactions') -eq 48)
    Check 'Ten historical references reuse native snapshot' (@($States | Where-Object {$_.SnapshotId -ceq $Sid}).Count -eq 10)
    Check 'One distinct snapshot and one object added' ((Count-Files 'Snapshots') -eq 2 -and (Count-Files 'Objects') -eq 3 -and $States[10].SnapshotId -cne $Sid)
    Check 'Eight historical successes and three failures preserved' (@($States | Where-Object {$_.RunOutcome -ceq 'Passed'}).Count -eq 8 -and @($States | Where-Object {$_.RunOutcome -ceq 'Failed'}).Count -eq 3)
    $All=@(foreach ($Ref in $Native) { Get-BackupEffectiveReference $Store $Runs $Ref.RunId }; foreach ($H in $Historical) { Get-BackupEffectiveReference $Store $Runs $H.Id })
    Check 'Thirteen effective references remain protected' ($All.Count -eq 13 -and @($All | Where-Object {$_.CleanupEligible}).Count -eq 0 -and @($All | Where-Object {$_.RunOutcome -ceq 'Passed'}).Count -eq 10)
    $Schemas=@(foreach ($H in $Historical) { (Read-BackupAcceptanceReport $Runs $H.Id -Historical).Schema })
    Check 'All three acceptance schemas preserved' (@($Schemas | Where-Object {$_ -ceq 'Current'}).Count -eq 9 -and @($Schemas | Where-Object {$_ -ceq 'LegacyDiagnostics'}).Count -eq 1 -and @($Schemas | Where-Object {$_ -ceq 'EarlyLegacy'}).Count -eq 1)
    $After=Inventory $Store
    Check 'All original native store files unchanged' (@($NativeBefore | Where-Object {$_ -cnotin $After}).Count -eq 0)
    Check 'All original runtime files unchanged' (($Original -join "`n") -ceq ((Inventory $Runs) -join "`n"))
    foreach ($H in $Historical) { $null=Import-BackupHistoricalRun $Store $Runs $H.Id }
    Check 'Repeated eleven imports write nothing' (($After -join "`n") -ceq ((Inventory $Store) -join "`n"))
    foreach ($H in $Historical) {
        $State=Get-BackupEffectiveReference $Store $Runs $H.Id
        $Recovered=Restore-BackupSnapshotIsolated $Store $State.SnapshotId ([Guid]::NewGuid().ToString('N'))
        Assert-BackupSourceManifest (Join-Path $Recovered 'original-config') $H.CM
        Assert-BackupSourceManifest (Join-Path $Recovered 'original-saves') $H.SM
        $Expected=if ($H.Pass) {'Passed'} else {'Failed'}
        Check ('Independent reconstruction and outcome '+$H.Id) ($State.RunOutcome -ceq $Expected)
    }
    Assert-BackupStartupReady $Store $Runs
    Check 'All eleven reconstructions recognized and source evidence unchanged' (@(Get-ChildItem -LiteralPath (Join-Path $Store 'Recovery') -Directory).Count -eq 11 -and ($Original -join "`n") -ceq ((Inventory $Runs) -join "`n"))
}
Write-Host "Historical combined tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Root"
if ($script:Passed -ne 22) { throw 'Unexpected combined test count.' }
