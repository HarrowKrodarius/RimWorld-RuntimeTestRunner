#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
RUNNER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
usage() {
    cat <<'HELP'
RimWorld RuntimeTestRunner recovery interface
Usage:
  bash recover.sh --status
  bash recover.sh --finalize-run RUN_ID
  bash recover.sh --acknowledge-interrupted RUN_ID --reason REASON
  bash recover.sh --import-historical RUN_ID --confirm-import
  bash recover.sh --restore SNAPSHOT_ID
  bash recover.sh --help
Status is read-only. A blocked status returns nonzero.
Historical import requires explicit confirmation and retains original backups.
Restore creates an isolated recovery directory only.
No deletion or direct live-data restoration is supported.
HELP
}
invalid() { echo 'Invalid recovery arguments. See --help.' >&2; exit 2; }
export GW_RT_RECOVERY_ACTION='' GW_RT_RECOVERY_ID='' GW_RT_RECOVERY_REASON='' GW_RT_RECOVERY_CONFIRM_IMPORT=''
case "${1:-}" in
    --help|-h) [[ $# == 1 ]] || invalid; usage; exit 0 ;;
    --status) [[ $# == 1 ]] || invalid; GW_RT_RECOVERY_ACTION=status ;;
    --finalize-run) [[ $# == 2 && $2 =~ ^[0-9a-f]{32}$ ]] || invalid; GW_RT_RECOVERY_ACTION=finalize; GW_RT_RECOVERY_ID="$2" ;;
    --acknowledge-interrupted) [[ $# == 4 && $2 =~ ^[0-9a-f]{32}$ && $3 == --reason && -n $4 ]] || invalid; GW_RT_RECOVERY_ACTION=acknowledge; GW_RT_RECOVERY_ID="$2"; GW_RT_RECOVERY_REASON="$4" ;;
    --import-historical) [[ $# == 3 && $2 =~ ^[0-9a-f]{32}$ && $3 == --confirm-import ]] || invalid; GW_RT_RECOVERY_ACTION=import-historical; GW_RT_RECOVERY_ID="$2"; GW_RT_RECOVERY_CONFIRM_IMPORT=yes ;;
    --restore) [[ $# == 2 && $2 =~ ^[0-9a-f]{64}$ ]] || invalid; GW_RT_RECOVERY_ACTION=restore; GW_RT_RECOVERY_ID="$2" ;;
    *) invalid ;;
esac
MSYS2_ARG_CONV_EXCL='*' powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
    -File "$(cygpath -w "$RUNNER_DIR/Config/Invoke-BackupRecovery.ps1")"
