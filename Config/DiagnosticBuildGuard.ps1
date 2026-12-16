# Caller must own the shared operation lock. Never remove an unresolved marker.
function Assert-DiagnosticBuildIdle {
    param([string]$RunnerRoot)
    $Path=Assert-BackupPathSafe (Join-Path $RunnerRoot 'Local/DiagnosticBuild.active.json')
    if (Test-Path -LiteralPath $Path -ErrorAction Stop) {
        throw 'Unresolved diagnostic build operation; review required.'
    }
}
function Start-DiagnosticBuildRecord {
    param([string]$RunnerRoot)
    Assert-DiagnosticBuildIdle $RunnerRoot
    $Dir=Assert-BackupPathSafe (Join-Path $RunnerRoot 'Local')
    [IO.Directory]::CreateDirectory($Dir) | Out-Null
    $Path=Assert-BackupPathSafe (Join-Path $Dir 'DiagnosticBuild.active.json')
    $Id=[Guid]::NewGuid().ToString('N')
    $Text=ConvertTo-Json -Compress -InputObject ([ordered]@{SchemaVersion=1;OperationId=$Id;SupervisorPid=$PID;StartedUtc=[DateTime]::UtcNow.ToString('O')})
    $Bytes=[Text.Encoding]::UTF8.GetBytes($Text)
    $Stream=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $Stream.Write($Bytes,0,$Bytes.Length); $Stream.Flush($true) } finally { $Stream.Dispose() }
    return [PSCustomObject]@{Path=$Path;Id=$Id;Text=$Text}
}
function Complete-DiagnosticBuildRecord {
    param([string]$RunnerRoot,$Record,[int]$ExitCode)
    $Path=Assert-BackupPathSafe (Join-Path $RunnerRoot 'Local/DiagnosticBuild.active.json')
    if ($Record.Path -cne $Path -or $Record.Id -cnotmatch '\A[0-9a-f]{32}\z' -or [IO.File]::ReadAllText($Path) -cne $Record.Text) { throw 'Diagnostic build marker changed.' }
    # Normal child return is not proof of successful compilation. Retain the exit code.
    $Destination=Assert-BackupPathSafe (Join-Path $RunnerRoot ('Local/DiagnosticBuild.'+$Record.Id+'.exit-'+$ExitCode+'.json'))
    [IO.File]::Move($Path,$Destination)
}
