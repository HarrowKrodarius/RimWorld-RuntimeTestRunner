# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
# All cooperating entry points acquire Global then Local on the same thread.
function Exit-BackupOperationLock {
    param([Parameter(Mandatory=$true)]$Lock)
    try {
        if ($Lock.LocalHeld) { $Lock.LocalMutex.ReleaseMutex(); $Lock.LocalHeld=$false }
    } finally {
        try {
            if ($null -ne $Lock.LocalMutex) { $Lock.LocalMutex.Dispose(); $Lock.LocalMutex=$null }
        } finally {
            try {
                if ($Lock.GlobalHeld) { $Lock.GlobalMutex.ReleaseMutex(); $Lock.GlobalHeld=$false }
            } finally {
                if ($null -ne $Lock.GlobalMutex) { $Lock.GlobalMutex.Dispose(); $Lock.GlobalMutex=$null }
            }
        }
    }
}
function Enter-BackupOperationLock {
    param(
        [ValidatePattern('\A(?:GrimWorldRuntimeTestRunner|GrimWorldRuntimeTestRunner-Test-[0-9a-f]{32})\z')]
        [string]$LockName='GrimWorldRuntimeTestRunner'
    )
    $Lock=[PSCustomObject]@{GlobalMutex=$null;LocalMutex=$null;GlobalHeld=$false;LocalHeld=$false}
    try {
        $Lock.GlobalMutex=New-Object System.Threading.Mutex($false, ('Global\'+$LockName))
        try { $Lock.GlobalHeld=$Lock.GlobalMutex.WaitOne(0) }
        catch [System.Threading.AbandonedMutexException] {
            $Lock.GlobalHeld=$true
            throw 'Abandoned global operation lock; recovery review required.'
        }
        if (-not $Lock.GlobalHeld) { throw 'Global operation lock busy.' }
        $Lock.LocalMutex=New-Object System.Threading.Mutex($false, ('Local\'+$LockName))
        try { $Lock.LocalHeld=$Lock.LocalMutex.WaitOne(0) }
        catch [System.Threading.AbandonedMutexException] {
            $Lock.LocalHeld=$true
            throw 'Abandoned local operation lock; recovery review required.'
        }
        if (-not $Lock.LocalHeld) { throw 'Local operation lock busy.' }
        return $Lock
    } catch {
        Exit-BackupOperationLock $Lock
        throw
    }
}
function Invoke-BackupOperationLocked {
    param(
        [Parameter(Mandatory=$true)][scriptblock]$Operation,
        [ValidatePattern('\A(?:GrimWorldRuntimeTestRunner|GrimWorldRuntimeTestRunner-Test-[0-9a-f]{32})\z')]
        [string]$LockName='GrimWorldRuntimeTestRunner'
    )
    $Lock=Enter-BackupOperationLock -LockName $LockName
    try { & $Operation } finally { Exit-BackupOperationLock $Lock }
}
