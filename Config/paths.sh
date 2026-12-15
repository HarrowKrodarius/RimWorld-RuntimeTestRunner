#!/usr/bin/env bash

# RimWorld RuntimeTestRunner
# Shared Windows installation path resolution.

GW_RT_CONFIG_DIR="$(
    cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd
)"

gw_rt_error() {
    printf 'ERROR: %s\n' "$*" >&2
    return 1
}

gw_rt_require_tools() {

    local tool

    for tool in powershell.exe cygpath realpath sha256sum; do
        command -v "$tool" >/dev/null 2>&1 ||
            gw_rt_error "Required command unavailable: $tool" ||
            return 1
    done
}

gw_rt_read_setting() {

    local name="$1"

    (
        set -o pipefail

        MSYS2_ARG_CONV_EXCL='*' \
            powershell.exe \
                -NoProfile \
                -NonInteractive \
                -ExecutionPolicy Bypass \
                -File "$(cygpath -w "$GW_RT_CONFIG_DIR/Resolve-LocalSettings.ps1")" \
                -Name "$name" |
            tr -d '\r'
    )
}

gw_rt_normalize_path() {

    local value="$1"

    [[ -n "$value" ]] ||
        gw_rt_error "Cannot normalize an empty path." ||
        return 1

    cygpath -a -u "$value"
}

gw_rt_resolve_game_dir() {

    local value="${1:-}"

    if [[ -z "$value" ]]; then
        value="${GW_RIMWORLD_DIR:-}"
    fi

    if [[ -z "$value" && -n "${GW_MODS_DIR:-}" ]]; then
        value="$GW_MODS_DIR/.."
    fi

    if [[ -z "$value" ]]; then
        value="$(gw_rt_read_setting GameDirectory)" ||
            return 1
    fi

    [[ -n "$value" ]] ||
        gw_rt_error "Configure GameDirectory or provide --game-dir." ||
        return 1

    value="$(gw_rt_normalize_path "$value")" ||
        return 1

    value="$(realpath -e -- "$value")" ||
        return 1

    [[ -f "$value/RimWorld.exe" ]] ||
        gw_rt_error "RimWorld.exe not found in configured game directory." ||
        return 1

    printf '%s\n' "$value"
}

gw_rt_resolve_data_dir() {

    local value="${1:-}"

    if [[ -z "$value" ]]; then
        value="${GW_RIMWORLD_DATA:-}"
    fi

    if [[ -z "$value" ]]; then
        value="$(gw_rt_read_setting OriginalDataDirectory)" ||
            return 1
    fi

    if [[ -z "$value" ]]; then

        value="$(
            set -o pipefail

            powershell.exe \
                -NoProfile \
                -NonInteractive \
                -Command '
                    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

                    $root = Join-Path $env:USERPROFILE "AppData/LocalLow"

                    Join-Path $root "Ludeon Studios/RimWorld by Ludeon Studios"
                ' |
                tr -d '\r'
        )" || return 1

    fi

    value="$(gw_rt_normalize_path "$value")" ||
        return 1

    value="$(realpath -e -- "$value")" ||
        return 1

    [[ -f "$value/Config/ModsConfig.xml" ]] ||
        gw_rt_error "Original ModsConfig.xml not found." ||
        return 1

    printf '%s\n' "$value"
}

gw_rt_resolve_harmony_path() {

    local value="${1:-}"

    if [[ -z "$value" ]]; then
        value="${GW_HARMONY_PATH:-}"
    fi

    if [[ -z "$value" ]]; then
        value="$(gw_rt_read_setting HarmonyAssemblyPath)" ||
            return 1
    fi

    [[ -n "$value" ]] ||
        gw_rt_error "Configure HarmonyAssemblyPath or provide --harmony-path." ||
        return 1

    value="$(gw_rt_normalize_path "$value")" ||
        return 1

    value="$(realpath -e -- "$value")" ||
        return 1

    [[ -f "$value" && "$(basename "$value")" == "0Harmony.dll" ]] ||
        gw_rt_error "Configured Harmony assembly is invalid." ||
        return 1

    printf '%s\n' "$value"
}

gw_rt_require_game_closed() {

    powershell.exe \
        -NoProfile \
        -NonInteractive \
        -Command '
            if (@(
                Get-Process -Name "RimWorld" -ErrorAction SilentlyContinue
            ).Count -gt 0) {

                Write-Host "[FAIL] RimWorld must be closed."
                exit 1
            }

            exit 0
        '
}
