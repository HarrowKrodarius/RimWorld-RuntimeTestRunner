#!/usr/bin/env bash
# RimWorld RuntimeTestRunner - shared lock entry point.
set -euo pipefail
export LC_ALL=C
RUNNER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$RUNNER_DIR/Config/paths.sh"
gw_rt_require_tools
command -v base64 >/dev/null
export GW_RT_BUILD_BASH="$(cygpath -w "$(type -P bash)")"
export GW_RT_BUILD_BOOTSTRAP="$(cygpath -a -u "$RUNNER_DIR/Config/Invoke-DiagnosticBuild.sh")"
GW_RT_BUILD_ARGS_B64=""
if (( $# > 0 )); then
    GW_RT_BUILD_ARGS_B64="$(printf '%s\0' "$@" | base64 -w 0)"
fi
export GW_RT_BUILD_ARGS_B64
MSYS2_ARG_CONV_EXCL='*' powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
    -File "$(cygpath -w "$RUNNER_DIR/Config/Invoke-DiagnosticBuild.ps1")"
