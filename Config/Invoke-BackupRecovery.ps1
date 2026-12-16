# Fixed entry point. All recovery actions use the same operation lock.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupHistorical','BackupHistoricalProvenance','BackupHistoricalCompletion','BackupHistoricalImport','BackupOperationLock','BackupStartup','BackupReconciliation','DiagnosticBuildGuard')) {
    . (Join-Path $PSScriptRoot ($Name+'.ps1'))
}
$RunnerRoot=Assert-BackupPathSafe (Split-Path -Parent $PSScriptRoot)
$Root=Assert-BackupPathSafe (Join-Path $RunnerRoot 'Backups')
$Runs=Assert-BackupPathSafe (Join-Path $RunnerRoot 'Runs')
$Action=$env:GW_RT_RECOVERY_ACTION
$Id=$env:GW_RT_RECOVERY_ID
$Reason=$env:GW_RT_RECOVERY_REASON
$Code=1
$Lock=Enter-BackupOperationLock
try {
    if ($Action -ceq 'status') {
        $Blocked=$false
        try { Assert-DiagnosticBuildIdle $RunnerRoot; Write-Host '[PASS] Diagnostic build idle.' }
        catch { $Blocked=$true; Write-Host ('[BLOCKED] '+$_.Exception.Message) }
        try {
            Assert-BackupStartupReady $Root $Runs
            if (Test-Path -LiteralPath $Root) { Write-Host '[PASS] Recovery startup guard ready.' }
            else { Write-Host '[PASS] Recovery store not initialized.' }
        } catch { $Blocked=$true; Write-Host ('[BLOCKED] '+$_.Exception.Message) }
        if (-not $Blocked) { $Code=0 }
    } else {
        Assert-DiagnosticBuildIdle $RunnerRoot
        if (@(Get-Process -Name RimWorld -ErrorAction SilentlyContinue).Count -gt 0) { throw 'RimWorld must be closed.' }
        $null=Read-BackupStore $Root
        switch -CaseSensitive ($Action) {
            'finalize' {
                Assert-BackupRunId $Id
                $Record=Complete-BackupInterruptedOutcome $Root $Runs $Id
                Write-Host ('Recovery outcome: '+$Record.RunOutcome)
            }
            'acknowledge' {
                Assert-BackupRunId $Id
                $Record=Confirm-BackupInterruptedRun $Root $Runs $Id $Reason
                Write-Host ('Recovery disposition: '+$Record.Disposition)
            }
            'import-historical' {
                Assert-BackupRunId $Id
                if ($env:GW_RT_RECOVERY_CONFIRM_IMPORT -cne 'yes') { throw 'Explicit historical import confirmation required.' }
                if (@(Get-Process -Name RimWorld,RimWorldWin64,RimWorldWin32 -ErrorAction SilentlyContinue).Count -gt 0) { throw 'RimWorld must be closed.' }
                Assert-BackupStartupReady $Root $Runs
                $Record=Import-BackupHistoricalRun $Root $Runs $Id
                Assert-BackupStartupReady $Root $Runs
                Write-Host ('Historical import: '+$Record.RunId)
                Write-Host ('Historical outcome: '+$Record.RunOutcome)
                Write-Host ('Recovery snapshot: '+$Record.SnapshotId)
            }
            'restore' {
                Assert-BackupObjectHash $Id
                $Destination=Restore-BackupSnapshotIsolated $Root $Id ([Guid]::NewGuid().ToString('N'))
                Write-Host ('Isolated recovery: '+$Destination)
            }
            default { throw 'Invalid recovery action.' }
        }
        $Code=0
    }
} finally { Exit-BackupOperationLock $Lock }
exit $Code
