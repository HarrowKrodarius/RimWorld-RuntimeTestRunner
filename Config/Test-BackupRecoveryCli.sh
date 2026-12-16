#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname -- "${BASH_SOURCE[0]}")/.."
ROOT="$PWD"
mkdir -p Local/BackupStoreTests
FIXTURE="$(mktemp -d "$ROOT/Local/BackupStoreTests/RecoveryCli.XXXXXX")"
mkdir "$FIXTURE/Config"
cp recover.sh "$FIXTURE/"
for component in BackupStore BackupObjects BackupSnapshots BackupRecovery BackupReferences BackupOutcomes BackupOperationLock BackupStartup BackupReconciliation BackupHistorical BackupHistoricalProvenance BackupHistoricalCompletion BackupHistoricalImport DiagnosticBuildGuard Invoke-BackupRecovery; do
    cp "Config/$component.ps1" "$FIXTURE/Config/"
done
cat > "$FIXTURE/Setup.ps1" <<'PS'
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$Root=$PSScriptRoot
foreach ($Name in @('BackupStore','BackupObjects','BackupSnapshots','BackupRecovery','BackupReferences','BackupOutcomes','BackupOperationLock','BackupStartup','BackupReconciliation')) { . (Join-Path $Root ('Config/'+$Name+'.ps1')) }
$Runs=Join-Path $Root 'Runs'; $Config=Join-Path $Root 'SyntheticConfig'; $Saves=Join-Path $Root 'SyntheticSaves'
New-Item -ItemType Directory -Path $Runs,$Config,$Saves | Out-Null
[IO.File]::WriteAllText((Join-Path $Config 'a.txt'),'shared')
function Fixture {
    $Id=[Guid]::NewGuid().ToString('N'); $Store=Join-Path $Root "Backups"; $null=Initialize-BackupStore $Store
    $C=@(Get-BackupSourceTree $Config); $S=@(Get-BackupSourceTree $Saves)
    $Ref=New-BackupSnapshot $Store $Id $Config $C $Saves $S
    $Dir=Join-Path $Runs $Id; New-Item -ItemType Directory -Path $Dir | Out-Null
    [IO.File]::Copy((Join-Path $Store ('References/'+$Id+'.json')),(Join-Path $Dir 'backup-reference.json'))
    foreach ($Stage in @('before','after')) {
        [IO.File]::WriteAllText((Join-Path $Dir ('original-config-'+$Stage+'.txt')),($C -join "`n"))
        [IO.File]::WriteAllText((Join-Path $Dir ('original-saves-'+$Stage+'.txt')),($S -join "`n"))
    }
    $Results=@(foreach ($Name in @('Original configuration unchanged','Original saves unchanged','Recovery snapshot and reference unchanged and verified')) { [ordered]@{Name=$Name;Passed=$true;Details='Synthetic'} })
    $Report=[ordered]@{RunId=$Id;Profile='Synthetic';Check='Synthetic';CompletedUtc=[DateTime]::UtcNow.ToString('O');Passed=$true;GameStarted=$true;GameExited=$true;ForcedShutdown=$false;DetectedLogErrorCount=0;UnexpectedLogErrorCount=0;KnownLogErrors=@();ProtectedDirectories=@();ExpectedModuleLocations=@();Results=$Results}
    [IO.File]::WriteAllText((Join-Path $Dir 'acceptance.json'),(ConvertTo-Json -InputObject $Report -Depth 40),(New-Object Text.UTF8Encoding($false)))
    return [PSCustomObject]@{Id=$Id;Store=$Store;Dir=$Dir;Ref=$Ref;Report=$Report}
}

Invoke-BackupOperationLocked -Operation {
    $F=Fixture
    $Id=[Guid]::NewGuid().ToString('N')
    $R=New-BackupSnapshot $F.Store $Id $Config @(Get-BackupSourceTree $Config) $Saves @(Get-BackupSourceTree $Saves)
    $Dir=Join-Path $Runs $Id
    New-Item -ItemType Directory -Path $Dir | Out-Null
    [IO.File]::Copy((Join-Path $F.Store ('References/'+$Id+'.json')),(Join-Path $Dir 'backup-reference.json'))
    [IO.File]::WriteAllLines((Join-Path $Root 'ids.txt'),[string[]]@($F.Id,$Id,$R.SnapshotId))
}
PS
MSYS2_ARG_CONV_EXCL='*' powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$(cygpath -w "$FIXTURE/Setup.ps1")"
mapfile -t ids < <(tr -d '\r' < "$FIXTURE/ids.txt")
[[ ${#ids[@]} == 3 && ${ids[0]} =~ ^[0-9a-f]{32}$ && ${ids[1]} =~ ^[0-9a-f]{32}$ && ${ids[2]} =~ ^[0-9a-f]{64}$ ]]
cd "$FIXTURE"
passed=0
check() { passed=$((passed+1)); echo "[PASS] $1"; }
reject() { local pattern="$1"; shift; if bash recover.sh "$@" >last-command.log 2>&1; then cat last-command.log; return 1; fi; cat last-command.log; grep -Fq "$pattern" last-command.log; }
reject 'Pending runtime outcome' --status
check 'Pending status blocked'
bash recover.sh --finalize-run "${ids[0]}" | tee finalize.log
grep -Fq 'Recovery outcome: Passed' finalize.log
check 'Public finalization passed'
sha256sum "Backups/References/${ids[0]}.outcome.json" > outcome.sha256
bash recover.sh --finalize-run "${ids[0]}"
sha256sum -c outcome.sha256
check 'Public finalization idempotent'
reject 'acceptance.json' --finalize-run "${ids[1]}"
check 'Missing acceptance rejected'
reason='Reviewed synthetic interruption with spaces & punctuation!'
bash recover.sh --acknowledge-interrupted "${ids[1]}" --reason "$reason"
export TEST_REVIEW_REASON="$reason" TEST_REVIEW_ID="${ids[1]}"
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command '$ErrorActionPreference="Stop"; $r=Get-Content -LiteralPath (Join-Path (Get-Location).Path ("Backups/References/"+$env:TEST_REVIEW_ID+".interrupted.json")) -Raw | ConvertFrom-Json; if ($r.Reason -cne $env:TEST_REVIEW_REASON -or $r.CleanupEligible -ne $false -or $r.Disposition -cne "Interrupted") { throw "Review evidence mismatch" }'
check 'Acknowledgment arguments and protection verified'
bash recover.sh --status
check 'Reconciled store ready'
bash recover.sh --restore "${ids[2]}"
mapfile -t restored < <(find Backups/Recovery -mindepth 1 -maxdepth 1 -type d)
[[ ${#restored[@]} == 1 && -f "${restored[0]}/complete.json" ]]
cmp SyntheticConfig/a.txt "${restored[0]}/original-config/a.txt"
[[ -d "${restored[0]}/original-saves" ]]
check 'Public isolated reconstruction verified'
bash recover.sh --status
check 'Completed recovery permits startup'
[[ $passed == 8 ]]
echo "Recovery CLI tests passed: $passed"
echo "Synthetic evidence: $FIXTURE"
