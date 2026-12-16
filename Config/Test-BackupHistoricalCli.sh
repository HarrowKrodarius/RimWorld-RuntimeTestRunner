#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

cd "$(dirname -- "${BASH_SOURCE[0]}")/.."

ROOT="$PWD"

mkdir -p Local/BackupStoreTests

FIXTURE="$(mktemp -d "$ROOT/Local/BackupStoreTests/HistoricalCli.XXXXXXXX")"

mkdir "$FIXTURE/Config"

cp recover.sh "$FIXTURE/"

for component in \
    BackupStore \
    BackupObjects \
    BackupSnapshots \
    BackupRecovery \
    BackupReferences \
    BackupOutcomes \
    BackupOperationLock \
    BackupStartup \
    BackupReconciliation \
    BackupHistorical \
    BackupHistoricalProvenance \
    BackupHistoricalCompletion \
    BackupHistoricalImport \
    DiagnosticBuildGuard \
    Invoke-BackupRecovery
do
    cp "Config/$component.ps1" "$FIXTURE/Config/"
done

cat > "$FIXTURE/Setup.ps1" <<'PS'
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$Root=$PSScriptRoot

foreach ($Name in @(
    'BackupStore',
    'BackupObjects',
    'BackupSnapshots',
    'BackupRecovery',
    'BackupReferences',
    'BackupOutcomes',
    'BackupOperationLock'
)) {
    . (Join-Path $Root ('Config/'+$Name+'.ps1'))
}

$Store=Join-Path $Root 'Backups'
$Runs=Join-Path $Root 'Runs'
$Id=[Guid]::NewGuid().ToString('N')

$Dir=Join-Path $Runs $Id
$Old=Join-Path $Dir 'OriginalBackup'
$Config=Join-Path $Old 'Config'
$Saves=Join-Path $Old 'Saves'

$Utf8=New-Object Text.UTF8Encoding($false)

Invoke-BackupOperationLocked -Operation {
    $null=Initialize-BackupStore $Store

    New-Item -ItemType Directory -Path $Config,$Saves -Force | Out-Null

    [IO.File]::WriteAllText(
        (Join-Path $Config 'config.xml'),
        '<Synthetic>historical</Synthetic>',
        $Utf8
    )

    [IO.File]::WriteAllText(
        (Join-Path $Saves 'synthetic.rws'),
        'Synthetic historical save',
        $Utf8
    )

    [IO.File]::WriteAllText(
        (Join-Path $Old 'Player-before.log'),
        'Synthetic historical log',
        $Utf8
    )

    $CM=@(Get-BackupSourceTree $Config)
    $SM=@(Get-BackupSourceTree $Saves)

    foreach ($Stage in @('before','after')) {
        [IO.File]::WriteAllLines(
            (Join-Path $Dir ('original-config-'+$Stage+'.txt')),
            [string[]]$CM,
            $Utf8
        )

        [IO.File]::WriteAllLines(
            (Join-Path $Dir ('original-saves-'+$Stage+'.txt')),
            [string[]]$SM,
            $Utf8
        )
    }

    $Names=@(
        'Original configuration and saves backed up and verified',
        'Original configuration unchanged',
        'Original saves unchanged'
    )

    $Report=[ordered]@{
        RunId=$Id
        Profile='Synthetic'
        Check='HistoricalCli'
        CompletedUtc=[DateTime]::UtcNow.AddDays(-1).ToString('o')
        Passed=$true
        GameStarted=$true
        GameExited=$true
        ForcedShutdown=$false
        Results=@(
            foreach ($Name in $Names) {
                [ordered]@{
                    Name=$Name
                    Passed=$true
                    Details='Synthetic'
                }
            }
        )
    }

    [IO.File]::WriteAllText(
        (Join-Path $Dir 'acceptance.json'),
        (ConvertTo-Json -InputObject $Report -Depth 40),
        $Utf8
    )

    [IO.File]::WriteAllText(
        (Join-Path $Root 'run-id.txt'),
        $Id,
        $Utf8
    )
}
PS

MSYS2_ARG_CONV_EXCL='*' powershell.exe \
    -NoProfile \
    -NonInteractive \
    -ExecutionPolicy Bypass \
    -File "$(cygpath -aw "$FIXTURE/Setup.ps1")"

cd "$FIXTURE"

id="$(tr -d '\r\n' < run-id.txt)"

[[ "$id" =~ ^[0-9a-f]{32}$ ]]

passed=0

check() {
    passed=$((passed+1))
    echo "[PASS] $1"
}

reject() {
    local pattern="$1"
    shift

    if bash recover.sh "$@" > rejected.log 2>&1; then
        cat rejected.log
        echo 'Unexpected successful command.'
        return 1
    fi

    cat rejected.log
    grep -Fq "$pattern" rejected.log
}

find Runs -type f -print0 |
    sort -z |
    xargs -0 sha256sum > original-evidence.sha256

bash recover.sh --status
check 'Unimported historical fixture permits startup'

reject 'Invalid recovery arguments' --import-historical "$id"

[[ ! -e "Backups/References/$id.json" ]]
check 'Missing confirmation publishes nothing'

bash recover.sh \
    --import-historical "$id" \
    --confirm-import |
    tee import.log

grep -Fq "Historical import: $id" import.log
grep -Fq 'Historical outcome: Passed' import.log

check 'Public historical import succeeds'

snapshot="$(
    grep '^Recovery snapshot: ' import.log |
        tr -d '\r' |
        sed 's/^Recovery snapshot: //'
)"

[[ "$snapshot" =~ ^[0-9a-f]{64}$ ]]
[[ -f "Backups/Snapshots/$snapshot.json" ]]
[[ -f "Backups/References/$id.historical.json" ]]
[[ -f "Backups/References/$id.outcome.json" ]]
[[ -f "Backups/Transactions/$id.import.json" ]]
[[ -f "Backups/Transactions/$id.import.complete.json" ]]

check 'Historical publication records present'

sha256sum -c original-evidence.sha256
check 'Original historical evidence and full copies unchanged'

find Backups -type f -print0 |
    sort -z |
    xargs -0 sha256sum > imported-store.sha256

bash recover.sh \
    --import-historical "$id" \
    --confirm-import

find Backups -type f -print0 |
    sort -z |
    xargs -0 sha256sum > repeated-store.sha256

cmp imported-store.sha256 repeated-store.sha256

check 'Public repeated import is idempotent'

if bash recover.sh --finalize-run "$id" > native-finalize.log 2>&1; then
    echo 'Historical native finalization unexpectedly succeeded.'
    exit 1
fi

cat native-finalize.log

grep -qi 'historical' native-finalize.log
sha256sum -c imported-store.sha256

check 'Native finalization cannot modify historical import'

bash recover.sh --restore "$snapshot"

mapfile -t restored < <(
    find Backups/Recovery -mindepth 1 -maxdepth 1 -type d
)

[[ ${#restored[@]} -eq 1 ]]
[[ -f "${restored[0]}/complete.json" ]]

cmp \
    "Runs/$id/OriginalBackup/Config/config.xml" \
    "${restored[0]}/original-config/config.xml"

cmp \
    "Runs/$id/OriginalBackup/Saves/synthetic.rws" \
    "${restored[0]}/original-saves/synthetic.rws"

check 'Public historical reconstruction verified'

completion="Backups/Transactions/$id.import.complete.json"

mv "$completion" completion.preserved.json

reject '[BLOCKED]' --status

if bash recover.sh \
    --import-historical "$id" \
    --confirm-import > incomplete-import.log 2>&1
then
    echo 'Incomplete import unexpectedly succeeded.'
    exit 1
fi

cat incomplete-import.log

[[ ! -e "$completion" ]]

check 'Incomplete import blocks startup and repeated publication'

mv completion.preserved.json "$completion"

bash recover.sh --status

sha256sum -c imported-store.sha256
sha256sum -c original-evidence.sha256

check 'Restored fixture permits startup with evidence unchanged'

[[ "$passed" -eq 10 ]]

echo "Historical CLI tests passed: $passed"
echo "Synthetic evidence: $FIXTURE"
