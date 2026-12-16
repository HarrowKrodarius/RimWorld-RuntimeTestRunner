param([string]$Mode='Test',[string]$Name,[string]$Ready,[string]$Release)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'BackupOperationLock.ps1')
. (Join-Path $PSScriptRoot 'BackupStore.ps1')
if ($Mode -ne 'Test') {
    if ($Name -cnotmatch '\AGrimWorldRuntimeTestRunner-Test-[0-9a-f]{32}\z') { throw 'Invalid test lock.' }
    if ($Mode -eq 'Probe') {
        try { Invoke-BackupOperationLocked -LockName $Name -Operation {}; exit 0 }
        catch { if ($_.Exception.Message -like '*operation lock busy*') { exit 23 }; throw }
    }
    if ($Mode -notin @('Global','Local','Abandon')) { throw 'Invalid child mode.' }
    $Scope = if ($Mode -eq 'Local') { 'Local' } else { 'Global' }
    $M = New-Object System.Threading.Mutex($false, ($Scope+'\'+$Name))
    if (-not $M.WaitOne(0)) { throw 'Child lock unavailable.' }
    [IO.File]::WriteAllText($Ready,'ready')
    $Deadline=[DateTime]::UtcNow.AddSeconds(30)
    while (-not [IO.File]::Exists($Release)) {
        if ([DateTime]::UtcNow -gt $Deadline) { throw 'Child wait timed out.' }
        Start-Sleep -Milliseconds 50
    }
    if ($Mode -eq 'Abandon') { [Environment]::Exit(0) }
    $M.ReleaseMutex(); $M.Dispose(); exit 0
}
$Parent = Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$TestRoot = Assert-BackupPathSafe (Join-Path $Parent ([Guid]::NewGuid().ToString('N')))
New-Item -ItemType Directory -Path $TestRoot -Force | Out-Null
$Name='GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')
$script:Passed=0
function Check([string]$Label,[bool]$Condition) {
    if (-not $Condition) { throw "Test failed: $Label" }
    $script:Passed++; Write-Host "[PASS] $Label"
}
function Start-Child([string]$ChildMode,[string]$R,[string]$S) {
    $Args = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Mode '+$ChildMode+' -Name '+$Name+' -Ready "'+$R+'" -Release "'+$S+'"'
    $Child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $Args -PassThru -RedirectStandardOutput ($R+'.stdout') -RedirectStandardError ($R+'.stderr')
    try {
        $null = $Child.Handle
    }
    catch {
        if (-not $Child.HasExited) {
            $Child.Kill()
            $null = $Child.WaitForExit(5000)
        }
        $Child.Dispose()
        throw
    }
    Write-Host "[INFO] Started child PID=$($Child.Id), mode=$ChildMode"
    return $Child
}
function Wait-Ready($P,[string]$R) {
    $Deadline=[DateTime]::UtcNow.AddSeconds(15)
    while (-not [IO.File]::Exists($R)) {
        if ($P.HasExited -or [DateTime]::UtcNow -gt $Deadline) { throw 'Child did not become ready.' }
        Start-Sleep -Milliseconds 50
    }
}
function Wait-Child($P) {
    if (-not $P.WaitForExit(15000)) {
        throw 'Child did not exit.'
    }
    $P.WaitForExit()

    $Code = $P.ExitCode

    if ($null -eq $Code) {
        throw "Child PID=$($P.Id) returned no exit code."
    }

    Write-Host "[INFO] Child PID=$($P.Id), exit code=$Code"
    return [int]$Code
}
function Stop-Child($P) { if ($null -ne $P) { try { if (-not $P.HasExited) { $P.Kill(); $null=$P.WaitForExit(5000) } } finally { $P.Dispose() } } }
Check 'Callback return preserved' ((Invoke-BackupOperationLocked -LockName $Name -Operation { 'ok' }) -ceq 'ok')
$Message=''; try { Invoke-BackupOperationLocked -LockName $Name -Operation { throw 'Synthetic callback failure.' } } catch { $Message=$_.Exception.Message }
Check 'Callback failure propagated' ($Message -ceq 'Synthetic callback failure.')
foreach ($Scope in @('Global','Local')) {
    $R=Join-Path $TestRoot ($Scope+'.ready'); $S=Join-Path $TestRoot ($Scope+'.release'); $P=$null
    try {
        $P=Start-Child $Scope $R $S; Wait-Ready $P $R
        $Message=''; try { Invoke-BackupOperationLocked -LockName $Name -Operation { throw 'Unexpected callback.' } } catch { $Message=$_.Exception.Message }
        Check ($Scope+' contention rejected') ($Message -ceq ($Scope+' operation lock busy.'))
        [IO.File]::WriteAllText($S,'release'); Check ($Scope+' holder exited') ((Wait-Child $P) -eq 0)
        Check ($Scope+' lock available after release') ((Invoke-BackupOperationLocked -LockName $Name -Operation { 'ok' }) -ceq 'ok')
    } finally { Stop-Child $P }
}
Invoke-BackupOperationLocked -LockName $Name -Operation {
    $P=$null
    try {
        $P=Start-Child 'Probe' (Join-Path $TestRoot 'probe') (Join-Path $TestRoot 'unused')
        Check 'Other process excluded during callback' ((Wait-Child $P) -eq 23)
    } finally { Stop-Child $P }
}
$P=$null
try {
    $P=Start-Child 'Probe' (Join-Path $TestRoot 'after') (Join-Path $TestRoot 'unused2')
    Check 'Other process admitted after callback' ((Wait-Child $P) -eq 0)
} finally { Stop-Child $P }
$Observer=New-Object System.Threading.Mutex($false, ('Global\'+$Name)); $P=$null
try {
    $R=Join-Path $TestRoot 'abandon.ready'; $S=Join-Path $TestRoot 'abandon.release'
    $P=Start-Child 'Abandon' $R $S; Wait-Ready $P $R
    [IO.File]::WriteAllText($S,'release'); Check 'Abandoning child exited' ((Wait-Child $P) -eq 0)
    $Message=''; try { Invoke-BackupOperationLocked -LockName $Name -Operation { throw 'Unexpected callback.' } } catch { $Message=$_.Exception.Message }
    Check 'Abandoned lock fails closed for current invocation' ($Message -ceq 'Abandoned global operation lock; recovery review required.')
} finally { Stop-Child $P; $Observer.Dispose() }
Write-Host "Lock tests passed: $script:Passed"
Write-Host "Synthetic evidence: $TestRoot"
if ($script:Passed -ne 12) { throw 'Unexpected lock test count.' }
