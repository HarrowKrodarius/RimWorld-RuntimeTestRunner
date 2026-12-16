Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupOperationLock','DiagnosticDistribution')) { . (Join-Path $PSScriptRoot ($Name+'.ps1')) }
$Parent=Assert-BackupPathSafe (Join-Path (Split-Path -Parent $PSScriptRoot) 'Local/BackupStoreTests')
$Evidence=Join-Path $Parent ([Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($Evidence)
$Expected=@('1.7/Assemblies/GrimWorld.RuntimeDiagnostics.deps.json','1.7/Assemblies/GrimWorld.RuntimeDiagnostics.dll','1.7/Assemblies/GrimWorld.RuntimeDiagnostics.xml','About/About.xml','LoadFolders.xml')
$script:Passed=0
function Fixture {
    $P=Join-Path $Evidence ([Guid]::NewGuid().ToString('N'))
    $Rows=@(foreach ($Rel in $Expected) {
        $File=Join-Path $P ('DiagnosticMod/'+$Rel)
        $null=[IO.Directory]::CreateDirectory((Split-Path -Parent $File))
        [IO.File]::WriteAllText($File,$Rel)
        (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()+' *./'+$Rel
    })
    [IO.File]::WriteAllLines((Join-Path $P 'diagnostic-mod.sha256'),[string[]]$Rows,(New-Object Text.UTF8Encoding($false)))
    return $P
}
function Pass([string]$Name) { $script:Passed++; Write-Host "[PASS] $Name" }
function Reject([string]$Name,[string]$P,[string]$Pattern) {
    $Message=''; try { Assert-DiagnosticDistribution $P } catch { $Message=$_.Exception.Message }
    if ($Message -notlike $Pattern) { throw "Unexpected rejection for ${Name}: $Message" }
    Pass $Name
}
Invoke-BackupOperationLocked -LockName ('GrimWorldRuntimeTestRunner-Test-'+[Guid]::NewGuid().ToString('N')) -Operation {
    $P=Fixture; Assert-DiagnosticDistribution $P; Pass 'Valid distribution accepted'
    $P=Fixture; [IO.File]::Move((Join-Path $P 'diagnostic-mod.sha256'),(Join-Path $P 'manifest.saved')); Reject 'Missing manifest rejected' $P '*cannot find*'
    $P=Fixture; $M=Join-Path $P 'diagnostic-mod.sha256'; $Rows=[IO.File]::ReadAllLines($M); $Rows[0]='invalid'; [IO.File]::WriteAllLines($M,$Rows); Reject 'Malformed manifest rejected' $P '*Malformed*'
    $P=Fixture; $M=Join-Path $P 'diagnostic-mod.sha256'; $Rows=[IO.File]::ReadAllLines($M); $Rows[0]=$Rows[0].Substring(0,66)+'./../outside'; [IO.File]::WriteAllLines($M,$Rows); Reject 'Unexpected manifest path rejected' $P '*Unexpected or duplicate*'
    $P=Fixture; $M=Join-Path $P 'diagnostic-mod.sha256'; $Rows=[IO.File]::ReadAllLines($M); $Rows[0]=$Rows[1]; [IO.File]::WriteAllLines($M,$Rows); Reject 'Duplicate manifest path rejected' $P '*Unexpected or duplicate*'
    $P=Fixture; [IO.File]::Move((Join-Path $P 'DiagnosticMod/LoadFolders.xml'),(Join-Path $P 'saved.xml')); Reject 'Missing distribution file rejected' $P '*Missing diagnostic*'
    $P=Fixture; [IO.File]::WriteAllText((Join-Path $P 'DiagnosticMod/extra.txt'),'extra'); Reject 'Additional file rejected' $P '*Unexpected diagnostic*'
    $P=Fixture; [IO.File]::AppendAllText((Join-Path $P 'DiagnosticMod/LoadFolders.xml'),'changed'); Reject 'Incorrect hash rejected' $P '*digest mismatch*'
    $P=Fixture; $Target=Join-Path $P 'Outside'; $null=[IO.Directory]::CreateDirectory($Target); $null=New-Item -ItemType Junction -Path (Join-Path $P 'DiagnosticMod/Link') -Target $Target; Reject 'Junction rejected' $P '*reparse*'
}
if ($script:Passed -ne 9) { throw 'Unexpected test count.' }
Write-Host "Distribution tests passed: $script:Passed"
Write-Host "Synthetic evidence: $Evidence"
