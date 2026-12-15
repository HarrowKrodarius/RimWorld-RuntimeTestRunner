#!/usr/bin/env bash

# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius

set -euo pipefail

export LC_ALL=C

RUNNER_DIR="$(
    cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd
)"

source "$RUNNER_DIR/Config/paths.sh"

PROFILE="generic-startup"
CHECK="startup-only"
TIMEOUT=600

GAME_DIR=""
ORIGINAL_DATA=""
PREFLIGHT_ONLY=0

show_help() {

    cat <<'HELP'
RimWorld RuntimeTestRunner

Usage:
    bash run.sh [options]

Options:
    --profile NAME       Select a reusable mod profile.
    --check NAME         Select a diagnostic specification.
    --timeout SECONDS    Maximum runtime, default 600.
    --game-dir PATH      Override the RimWorld installation.
    --data-dir PATH      Override original RimWorld data path.
    --preflight          Validate configuration without launching.
    --list               List available profiles and checks.
    --help               Display this help.

Included profiles:
    generic-startup (default)
    framework-standalone
    framework-core
    normal-modlist

Built-in checks:
    startup-only (default)

Configuration priority:
    1. Command-line arguments.
    2. Environment variables.
    3. Config/local-settings.json.
    4. Standard Windows data directory, where applicable.

Environment variables:
    GW_RIMWORLD_DIR
    GW_MODS_DIR
    GW_RIMWORLD_DATA

Additional profiles and checks can be added under
Profiles/ and Checks/.

The original mod list is never intentionally replaced.
Test configuration and reports use isolated directories.

Run bash build.sh before using a fresh source checkout.
HELP
}

list_options() {

    echo "=== AVAILABLE PROFILES ==="

    find "$RUNNER_DIR/Profiles" \
        -maxdepth 1 \
        -type f \
        -name '*.txt' \
        -printf '%f\n' |
        sed 's/\.txt$//' |
        sort

    echo "normal-modlist"

    echo
    echo "=== AVAILABLE CHECKS ==="

    echo "startup-only"

    find "$RUNNER_DIR/Checks" \
        -maxdepth 1 \
        -type f \
        -name '*.json' \
        -printf '%f\n' |
        sed 's/\.json$//' |
        sort
}

require_argument() {

    if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then
        gw_rt_error "Missing value for $1"
        exit 1
    fi
}

while [[ $# -gt 0 ]]; do

    case "$1" in

        --profile)
            require_argument "$@"
            PROFILE="$2"
            shift 2
            ;;

        --check)
            require_argument "$@"
            CHECK="$2"
            shift 2
            ;;

        --timeout)
            require_argument "$@"
            TIMEOUT="$2"
            shift 2
            ;;

        --game-dir)
            require_argument "$@"
            GAME_DIR="$2"
            shift 2
            ;;

        --data-dir)
            require_argument "$@"
            ORIGINAL_DATA="$2"
            shift 2
            ;;

        --preflight)
            PREFLIGHT_ONLY=1
            shift
            ;;

        --list)
            list_options
            exit 0
            ;;

        --help|-h)
            show_help
            exit 0
            ;;

        *)
            gw_rt_error "Unknown argument: $1"
            exit 1
            ;;

    esac
done

[[ "$TIMEOUT" =~ ^[0-9]{1,4}$ ]] ||
    gw_rt_error "Timeout must be an integer between 30 and 3600."

TIMEOUT=$((10#$TIMEOUT))

(( TIMEOUT >= 30 && TIMEOUT <= 3600 )) ||
    gw_rt_error "Timeout must be between 30 and 3600."

[[ "$PROFILE" =~ ^[a-zA-Z0-9_-]+$ ]] ||
    gw_rt_error "Invalid profile name."

[[ "$CHECK" =~ ^[a-zA-Z0-9_-]+$ ]] ||
    gw_rt_error "Invalid check specification name."

if [[ "$PROFILE" != "normal-modlist" ]]; then

    [[ -s "$RUNNER_DIR/Profiles/$PROFILE.txt" ]] ||
        gw_rt_error "Profile not found: $PROFILE"

fi

if [[ "$CHECK" != "startup-only" ]]; then

    [[ -s "$RUNNER_DIR/Checks/$CHECK.json" ]] ||
        gw_rt_error "Check specification not found: $CHECK"

fi

gw_rt_require_tools

GAME_DIR="$(gw_rt_resolve_game_dir "$GAME_DIR")"
ORIGINAL_DATA="$(gw_rt_resolve_data_dir "$ORIGINAL_DATA")"

gw_rt_require_game_closed

echo "=== VERIFY DIAGNOSTIC MOD CHECKSUMS ==="

[[ -s "$RUNNER_DIR/diagnostic-mod.sha256" ]] ||
    gw_rt_error "Diagnostic distribution missing. Run bash build.sh first."

(
    cd "$RUNNER_DIR/DiagnosticMod"

    sha256sum --check \
        "$RUNNER_DIR/diagnostic-mod.sha256"

    [[ "$(find . -type f | wc -l)" -eq 5 ]]
)

echo
echo "=== VERIFY RUNTIME CONFIGURATION ==="

echo "[PASS] RimWorld installation resolved."
echo "[PASS] Original data directory resolved."
echo "[PASS] Profile: $PROFILE"
echo "[PASS] Check specification: $CHECK"
echo "[PASS] Timeout: $TIMEOUT seconds"

if [[ "$PREFLIGHT_ONLY" -eq 1 ]]; then

    echo "[PASS] Runtime preflight completed."
    echo "[PASS] No game launch performed."

    exit 0

fi

mkdir -p "$RUNNER_DIR/Runs"

echo
echo "=== START AUTOMATED RUNTIME TEST ==="

MSYS2_ARG_CONV_EXCL='*' \
    powershell.exe \
        -NoProfile \
        -NonInteractive \
        -ExecutionPolicy Bypass \
        -File "$(cygpath -w "$RUNNER_DIR/Run-RuntimeTest.ps1")" \
        -GameDirectory "$(cygpath -w "$GAME_DIR")" \
        -OriginalDataDirectory "$(cygpath -w "$ORIGINAL_DATA")" \
        -Profile "$PROFILE" \
        -Check "$CHECK" \
        -TimeoutSeconds "$TIMEOUT"
