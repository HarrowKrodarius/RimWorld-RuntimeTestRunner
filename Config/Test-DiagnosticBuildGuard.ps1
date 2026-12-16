Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupOperationLock','DiagnosticBuildGuard')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Root=Join-Path (Split-Path -Parent $PSScriptRoot) ('Local/BackupStoreTests/'+[Guid]::NewGuid().ToString('N'))
$script:Count=0
function Check([string]$Name,[bool]$Passed) { if (-not $Passed) { throw "Failed: $Name" }; $script:Count++; Write-Host "[PASS] $Name" }
function Reject([scriptblock]$Action,[string]$Pattern) { $Message=''; try { & $Action | Out-Null } catch { $Message=$_.Exception.Message }; if ($Message -notlike $Pattern) { throw "Unexpected rejection: $Message" } }
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    Assert-DiagnosticBuildIdle $Root
    Check 'Absent marker allows operation' (-not (Test-Path -LiteralPath $Root))
    $Record=Start-DiagnosticBuildRecord $Root
    Check 'Persistent marker created' ([IO.File]::ReadAllText($Record.Path) -ceq $Record.Text)
    Reject { Assert-DiagnosticBuildIdle $Root } '*Unresolved diagnostic build*'
    Check 'Unresolved marker blocks runtime' $true
    Reject { Start-DiagnosticBuildRecord $Root } '*Unresolved diagnostic build*'
    Check 'Second build blocked' $true
    Complete-DiagnosticBuildRecord $Root $Record 0
    Assert-DiagnosticBuildIdle $Root
    Check 'Normal completion archived' (Test-Path -LiteralPath (Join-Path $Root ('Local/DiagnosticBuild.'+$Record.Id+'.exit-0.json')) -PathType Leaf)
    $Failed=Start-DiagnosticBuildRecord $Root
    Complete-DiagnosticBuildRecord $Root $Failed 7
    Check 'Normal failure exit retained' (Test-Path -LiteralPath (Join-Path $Root ('Local/DiagnosticBuild.'+$Failed.Id+'.exit-7.json')) -PathType Leaf)
    $Interrupted=Start-DiagnosticBuildRecord $Root
    [IO.File]::AppendAllText($Interrupted.Path,' ')
    Reject { Complete-DiagnosticBuildRecord $Root $Interrupted 0 } '*marker changed*'
    Check 'Changed marker cannot be retired' (Test-Path -LiteralPath $Interrupted.Path)
}
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    Reject { Assert-DiagnosticBuildIdle $Root } '*Unresolved diagnostic build*'
    Check 'Persistent marker blocks after lock release' $true
}
if ($script:Count -ne 8) { throw 'Unexpected test count.' }
Write-Host "Build guard tests passed: $script:Count"
Write-Host "Synthetic evidence: $Root"
