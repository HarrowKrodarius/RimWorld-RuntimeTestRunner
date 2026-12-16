# Caller holds the shared operation lock.
function Assert-DiagnosticDistribution {
    param([string]$RunnerRoot)
    $Root=Assert-BackupPathSafe (Join-Path $RunnerRoot 'DiagnosticMod')
    $Manifest=Assert-BackupPathSafe (Join-Path $RunnerRoot 'diagnostic-mod.sha256')
    $Expected=@('1.7/Assemblies/GrimWorld.RuntimeDiagnostics.deps.json','1.7/Assemblies/GrimWorld.RuntimeDiagnostics.dll','1.7/Assemblies/GrimWorld.RuntimeDiagnostics.xml','About/About.xml','LoadFolders.xml')
    $Info=Get-Item -LiteralPath $Manifest -ErrorAction Stop
    if ($Info.PSIsContainer -or $Info.Length -gt 16384) { throw 'Invalid diagnostic manifest file.' }
    $Lines=[IO.File]::ReadAllLines($Manifest,(New-Object Text.UTF8Encoding($false,$true)))
    if ($Lines.Count -ne $Expected.Count) { throw 'Invalid diagnostic manifest count.' }
    $Hashes=New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
    foreach ($Line in $Lines) {
        if ($Line -cnotmatch '\A([0-9a-f]{64}) [ *]\./(.+)\z') { throw 'Malformed diagnostic manifest.' }
        $Hash=$Matches[1]; $Relative=$Matches[2]
        if ($Relative -cnotin $Expected -or $Hashes.ContainsKey($Relative)) { throw 'Unexpected or duplicate diagnostic manifest path.' }
        $Hashes.Add($Relative,$Hash)
    }
    $Seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($Row in @(Get-BackupSourceTree $Root)) {
        $Parts=$Row.Split("`t")
        if ($Parts[0] -ceq 'DIR') { continue }
        if ($Parts.Count -ne 3 -or $Parts[0] -cne 'FILE' -or -not $Hashes.ContainsKey($Parts[2])) { throw 'Unexpected diagnostic distribution file.' }
        if (-not $Seen.Add($Parts[2]) -or $Hashes[$Parts[2]] -cne $Parts[1]) { throw 'Diagnostic distribution digest mismatch.' }
    }
    if ($Seen.Count -ne $Expected.Count) { throw 'Missing diagnostic distribution file.' }
}
