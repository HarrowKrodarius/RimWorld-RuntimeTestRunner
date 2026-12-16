#!/usr/bin/env bash
# Internal supervisor bridge. Invoke through build.sh.
set -euo pipefail
RUNNER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
a=()
if [[ -n ${GW_RT_BUILD_ARGS_B64:-} ]]; then
    printf '%s' "$GW_RT_BUILD_ARGS_B64" | base64 -d >/dev/null
    mapfile -d '' -t a < <(printf '%s' "$GW_RT_BUILD_ARGS_B64" | base64 -d)
fi
unset GW_RT_BUILD_ARGS_B64
exec bash "$RUNNER_DIR/Build-DiagnosticInternal.sh" "${a[@]}"
