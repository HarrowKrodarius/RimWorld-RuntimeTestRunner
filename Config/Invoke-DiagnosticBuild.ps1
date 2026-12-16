# RimWorld RuntimeTestRunner - diagnostic build supervisor.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'BackupOperationLock.ps1')
. (Join-Path $PSScriptRoot 'BackupStore.ps1')
. (Join-Path $PSScriptRoot 'DiagnosticBuildGuard.ps1')
if ([string]::IsNullOrWhiteSpace($env:GW_RT_BUILD_BASH) -or
    [string]::IsNullOrWhiteSpace($env:GW_RT_BUILD_BOOTSTRAP)) { throw 'Build launcher environment missing.' }
$Lock = Enter-BackupOperationLock
$Code = 1
try {
    $RunnerRoot=Split-Path -Parent $PSScriptRoot
    $Record=Start-DiagnosticBuildRecord $RunnerRoot
    # Use a fixed script file, avoiding native command-line quote reconstruction.
    & $env:GW_RT_BUILD_BASH $env:GW_RT_BUILD_BOOTSTRAP
    $Code = $LASTEXITCODE
    Complete-DiagnosticBuildRecord $RunnerRoot $Record $Code
} finally {
    Exit-BackupOperationLock $Lock
}
exit $Code
