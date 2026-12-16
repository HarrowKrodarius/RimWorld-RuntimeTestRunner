# Read-only historical evidence validation. Caller holds the operation lock.
# Load BackupOutcomes and its dependencies first.
function Get-BackupHistoricalEvidence {
    param([string]$RunsRoot,[string]$RunId,$Snapshot)
    Assert-BackupRunId $RunId
    $Parsed=Read-BackupAcceptanceReport $RunsRoot $RunId -Historical
    $Report=$Parsed.Report
    foreach ($Name in @('Original configuration and saves backed up and verified','Original configuration unchanged','Original saves unchanged')) {
        $Checks=@($Report.Results | Where-Object { $_.Name -ceq $Name })
        if ($Checks.Count -ne 1 -or -not $Checks[0].Passed) { throw 'Required historical integrity assertion absent or failed.' }
    }
    $Evidence=[ordered]@{AcceptanceSha256=$Parsed.AcceptanceSha256}
    foreach ($Pair in @(@{Id='original-config';Label='Config'},@{Id='original-saves';Label='Saves'})) {
        $Trees=@($Snapshot.Roots | Where-Object { $_.Id -ceq $Pair.Id })
        if ($Trees.Count -ne 1) { throw 'Historical snapshot root mismatch.' }
        $Tree=$Trees[0]
        [string[]]$Rows=@(foreach ($Dir in $Tree.Directories) { "DIR`t$Dir" }; foreach ($File in $Tree.Files) { "FILE`t$($File.Sha256)`t$($File.RelativePath)" })
        [Array]::Sort($Rows,[StringComparer]::Ordinal)
        foreach ($Stage in @('before','after')) {
            $Path=Resolve-BackupStorePath $RunsRoot ($RunId+'/'+$Pair.Id+'-'+$Stage+'.txt')
            $Stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            try {
                if ($Stream.Length -gt 67108864) { throw 'Historical manifest too large.' }
                $Hash=Get-BackupStreamHash $Stream
                $Stream.Position=0
                $Reader=New-Object IO.StreamReader($Stream,(New-Object Text.UTF8Encoding($false,$true)),$false)
                try { $Lines=New-Object 'System.Collections.Generic.List[string]'; while ($null -ne ($Line=$Reader.ReadLine())) { $Lines.Add($Line) } } finally { $Reader.Dispose() }
            } finally { $Stream.Dispose() }
            [string[]]$Actual=$Lines.ToArray()
            [Array]::Sort($Actual,[StringComparer]::Ordinal)
            if ($Actual.Count -ne $Rows.Count -or ($Actual -join "`n") -cne ($Rows -join "`n")) { throw 'Historical manifest differs from snapshot.' }
            $Key=$Pair.Label+$(if ($Stage -ceq 'before') {'Before'} else {'After'})+'Sha256'
            $Evidence[$Key]=$Hash
        }
    }
    $Log=Resolve-BackupStorePath $RunsRoot ($RunId+'/OriginalBackup/Player-before.log')
    $Stream=[IO.File]::Open($Log,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try { $Evidence['PlayerBeforeLogSha256']=Get-BackupStreamHash $Stream } finally { $Stream.Dispose() }
    $Outcome=if ($Report.Passed) {'Passed'} else {'Failed'}
    return [PSCustomObject]@{OriginalCompletedUtc=$Report.CompletedUtc;OriginalOutcome=$Outcome;ForcedShutdown=$Report.ForcedShutdown;Schema=$Parsed.Schema;Evidence=$Evidence}
}
