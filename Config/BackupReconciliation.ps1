# Caller must hold the shared operation lock. Never modifies original evidence.
function Complete-BackupInterruptedOutcome {
    param([string]$Root,[string]$RunsRoot,[string]$RunId)
    if (@(Get-Process -Name RimWorld -ErrorAction SilentlyContinue).Count -gt 0) { throw 'RimWorld must be closed.' }
    $State = Get-BackupTransactionState $Root $RunId
    if ($State.TransactionState -cne 'Complete') { throw 'Incomplete backup transaction.' }
    $Expected = Get-BackupAcceptanceOutcome $Root $RunsRoot $RunId
    $A = Resolve-BackupStorePath $Root ('References/'+$RunId+'.json')
    $B = Resolve-BackupStorePath $RunsRoot ($RunId+'/backup-reference.json')
    if ((Get-FileHash -LiteralPath $A -Algorithm SHA256).Hash -cne (Get-FileHash -LiteralPath $B -Algorithm SHA256).Hash) { throw 'Reference evidence mismatch.' }
    $Snapshot = Read-BackupSnapshot $Root $State.SnapshotId
    foreach ($Tree in $Snapshot.Roots) {
        [string[]]$Rows = @(foreach ($Dir in $Tree.Directories) { "DIR`t$Dir" }; foreach ($File in $Tree.Files) { "FILE`t$($File.Sha256)`t$($File.RelativePath)" })
        [Array]::Sort($Rows,[StringComparer]::Ordinal)
        foreach ($Stage in @('before','after')) {
            $Path = Resolve-BackupStorePath $RunsRoot ($RunId+'/'+$Tree.Id+'-'+$Stage+'.txt')
            [string[]]$Actual = [IO.File]::ReadAllLines($Path,(New-Object Text.UTF8Encoding($false,$true)))
            [Array]::Sort($Actual,[StringComparer]::Ordinal)
            if (($Actual -join "`n") -cne ($Rows -join "`n") -or $Actual.Count -ne $Rows.Count) { throw 'Recorded manifest differs from snapshot.' }
        }
    }
    $ReportPath = Resolve-BackupStorePath $RunsRoot ($RunId+'/acceptance.json')
    $Report = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($ReportPath)) -ErrorAction Stop
    foreach ($Name in @('Original configuration unchanged','Original saves unchanged','Recovery snapshot and reference unchanged and verified')) {
        $Checks = @($Report.Results | Where-Object { $_.Name -ceq $Name })
        if ($Checks.Count -ne 1 -or $Checks[0].Passed -isnot [bool] -or -not $Checks[0].Passed) { throw 'Required integrity assertion absent or failed.' }
    }
    if ((Get-FileHash -LiteralPath $ReportPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne $Expected.AcceptanceSha256) { throw 'Acceptance evidence changed during review.' }
    return (Complete-BackupRunReference $Root $RunsRoot $RunId)
}
