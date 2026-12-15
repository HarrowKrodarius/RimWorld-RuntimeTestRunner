#!/usr/bin/env bash

# RimWorld RuntimeTestRunner
# Author: Harrow Krodarius
#
# Independent diagnostic assembly build system.

set -euo pipefail

export LC_ALL=C

RUNNER_DIR="$(
    cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd
)"

source "$RUNNER_DIR/Config/paths.sh"

SOURCE_DIR="$RUNNER_DIR/Source/RuntimeDiagnostics"
PROJECT="$SOURCE_DIR/RuntimeDiagnostics.csproj"

MOD_DIR="$RUNNER_DIR/DiagnosticMod"
ASSEMBLIES_DIR="$MOD_DIR/1.7/Assemblies"

ASSEMBLY_NAME="GrimWorld.RuntimeDiagnostics"

GAME_DIR=""
HARMONY_PATH=""
MODE="build"

#region Command-line interface

show_help() {

    cat <<'HELP'
RimWorld RuntimeTestRunner Build System

Usage:
    bash build.sh [options]

Options:
    --game-dir PATH       Override the RimWorld installation.
    --harmony-path PATH   Override the Harmony assembly path.
    --preflight           Validate build requirements only.
    --verify              Verify existing diagnostic distribution.
    --help                Display this help.

Environment variables:
    GW_RIMWORLD_DIR
    GW_MODS_DIR
    GW_HARMONY_PATH

Configuration:
    Config/local-settings.json

Build requirements:
    .NET 10 SDK
    RimWorld 1.7
    Compatible Harmony installation

This script builds the external diagnostic distribution only.
It does not modify production content modules.

An existing installed diagnostic mod is not overwritten.
Previous external distributions are preserved under Local/Builds/.
HELP
}

require_argument() {

    if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then
        gw_rt_error "Missing value for $1"
        exit 1
    fi
}

select_mode() {

    [[ "$MODE" == "build" ]] ||
        gw_rt_error "Build modes cannot be combined."

    MODE="$1"
}

while [[ $# -gt 0 ]]; do

    case "$1" in

        --game-dir)
            require_argument "$@"
            GAME_DIR="$2"
            shift 2
            ;;

        --harmony-path)
            require_argument "$@"
            HARMONY_PATH="$2"
            shift 2
            ;;

        --preflight)
            select_mode preflight
            shift
            ;;

        --verify)
            select_mode verify
            shift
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

#endregion

#region Distribution verification

verify_distribution() {

    echo "=== VERIFY DIAGNOSTIC DISTRIBUTION ==="

    [[ -s "$RUNNER_DIR/diagnostic-mod.sha256" ]] ||
        gw_rt_error "Diagnostic distribution manifest is missing."

    local extension

    for extension in dll xml deps.json; do

        [[ -s "$ASSEMBLIES_DIR/$ASSEMBLY_NAME.$extension" ]]

    done

    [[ "$(find "$ASSEMBLIES_DIR" -type f | wc -l)" -eq 3 ]]
    [[ "$(find "$MOD_DIR" -type f | wc -l)" -eq 5 ]]

    (
        cd "$MOD_DIR"

        sha256sum --check \
            "$RUNNER_DIR/diagnostic-mod.sha256"
    )

    echo "[PASS] Diagnostic distribution verified."
}

if [[ "$MODE" == "verify" ]]; then

    verify_distribution
    exit 0

fi

#endregion

#region Build preflight

echo "=== VERIFY BUILD REQUIREMENTS ==="

gw_rt_require_tools
gw_rt_require_game_closed

command -v dotnet >/dev/null 2>&1 ||
    gw_rt_error ".NET SDK not found."

GAME_DIR="$(gw_rt_resolve_game_dir "$GAME_DIR")"
HARMONY_PATH="$(gw_rt_resolve_harmony_path "$HARMONY_PATH")"

[[ -f "$GAME_DIR/Assembly-CSharp.dll" ]]
[[ -f "$GAME_DIR/UnityStubs.dll" ]]
[[ -f "$HARMONY_PATH" ]]
[[ -f "$PROJECT" ]]

[[ -f "$MOD_DIR/About/About.xml" ]]
[[ -f "$MOD_DIR/LoadFolders.xml" ]]

SDK_VERSION="$(dotnet --version)"

[[ "$SDK_VERSION" == 10.* ]] ||
    gw_rt_error "Expected .NET 10 SDK; found $SDK_VERSION."

echo "[PASS] .NET SDK: $SDK_VERSION"
echo "[PASS] Game assembly references available."
echo "[PASS] Harmony assembly reference available."
echo "[PASS] Diagnostic project available."
echo "[PASS] Diagnostic metadata available."

if [[ "$MODE" == "preflight" ]]; then

    echo "[PASS] Build preflight completed."
    echo "[PASS] No compilation performed."

    exit 0

fi

#endregion

#region Prepare independent build

echo
echo "=== PREPARE INDEPENDENT BUILD DIRECTORY ==="

mkdir -p "$RUNNER_DIR/Local/Builds"

BUILD_DIR="$(
    mktemp -d "$RUNNER_DIR/Local/Builds/Build.XXXXXX"
)"

OUTPUT_DIR="$BUILD_DIR/Output"
CANDIDATE_DIR="$BUILD_DIR/CandidateDistribution"

mkdir -p \
    "$OUTPUT_DIR" \
    "$CANDIDATE_DIR/About" \
    "$CANDIDATE_DIR/1.7/Assemblies"

printf '%s\n' "$BUILD_DIR" \
    > "$RUNNER_DIR/Local/latest-build.txt"

echo "Build evidence: $BUILD_DIR"

#endregion

#region Compile diagnostic assembly

echo
echo "=== COMPILE RUNTIME DIAGNOSTICS ==="

dotnet build "$(cygpath -m "$PROJECT")" \
    --configuration Release \
    --no-incremental \
    "-p:RimWorldPath=$(cygpath -m "$GAME_DIR")" \
    "-p:HarmonyPath=$(cygpath -m "$HARMONY_PATH")" \
    "-p:OutputPath=$(cygpath -m "$OUTPUT_DIR")/" \
    2>&1 | tee "$BUILD_DIR/build.log"

echo
echo "=== VERIFY COMPILATION OUTPUT ==="

EXPECTED="$(
    printf '%s\n' \
        "$ASSEMBLY_NAME.dll" \
        "$ASSEMBLY_NAME.xml" \
        "$ASSEMBLY_NAME.deps.json" |
        sort
)"

ACTUAL="$(
    find "$OUTPUT_DIR" \
        -type f \
        -printf '%P\n' |
        sort
)"

[[ "$ACTUAL" == "$EXPECTED" ]] ||
    gw_rt_error "Unexpected diagnostic build output inventory."

for extension in dll xml deps.json; do

    [[ -s "$OUTPUT_DIR/$ASSEMBLY_NAME.$extension" ]]

    echo "[PASS] $ASSEMBLY_NAME.$extension"

    cp -- \
        "$OUTPUT_DIR/$ASSEMBLY_NAME.$extension" \
        "$CANDIDATE_DIR/1.7/Assemblies/"

done

echo "[PASS] No bundled game or Harmony assemblies."

#endregion

#region Prepare candidate distribution

echo
echo "=== PREPARE CANDIDATE DISTRIBUTION ==="

cp -- \
    "$MOD_DIR/About/About.xml" \
    "$CANDIDATE_DIR/About/About.xml"

cp -- \
    "$MOD_DIR/LoadFolders.xml" \
    "$CANDIDATE_DIR/LoadFolders.xml"

(
    cd "$CANDIDATE_DIR"

    find . -type f -print0 |
        sort -z |
        xargs -0 sha256sum \
        > "$BUILD_DIR/candidate-distribution.sha256"

    sha256sum --check \
        "$BUILD_DIR/candidate-distribution.sha256"

    [[ "$(find . -type f | wc -l)" -eq 5 ]]
)

echo
echo "=== RECORD BUILD SOURCE MANIFEST ==="

(
    cd "$RUNNER_DIR"

    sha256sum \
        Source/RuntimeDiagnostics/RuntimeDiagnostics.csproj \
        Source/RuntimeDiagnostics/DiagnosticModels.cs \
        Source/RuntimeDiagnostics/DiagnosticBootstrap.cs \
        Source/RuntimeDiagnostics/DiagnosticChecks.cs \
        DiagnosticMod/About/About.xml \
        DiagnosticMod/LoadFolders.xml \
        > "$BUILD_DIR/diagnostic-source.sha256"
)

#endregion

#region Preserve previous distribution

echo
echo "=== PRESERVE PREVIOUS EXTERNAL DISTRIBUTION ==="

if [[ -f "$RUNNER_DIR/diagnostic-mod.sha256" ]]; then

    verify_distribution

    cp -a -- \
        "$MOD_DIR" \
        "$BUILD_DIR/PreviousDistribution"

    cp -- \
        "$RUNNER_DIR/diagnostic-mod.sha256" \
        "$BUILD_DIR/previous-distribution.sha256"

    if [[ -f "$RUNNER_DIR/diagnostic-source.sha256" ]]; then

        cp -- \
            "$RUNNER_DIR/diagnostic-source.sha256" \
            "$BUILD_DIR/previous-source.sha256"

    fi

    (
        cd "$BUILD_DIR/PreviousDistribution"

        sha256sum --check \
            "$BUILD_DIR/previous-distribution.sha256"
    )

    echo "[PASS] Previous external distribution preserved."

else

    if [[ -d "$ASSEMBLIES_DIR" ]] &&
        [[ "$(find "$ASSEMBLIES_DIR" -type f | wc -l)" -ne 0 ]]
    then

        gw_rt_error "Unverified existing diagnostic artifacts found."

    fi

    echo "[INFO] No previous external distribution."

fi

#endregion

#region Publish external distribution

echo
echo "=== PUBLISH VERIFIED EXTERNAL DISTRIBUTION ==="

gw_rt_require_game_closed

mkdir -p "$ASSEMBLIES_DIR"

for extension in dll xml deps.json; do

    cp -- \
        "$CANDIDATE_DIR/1.7/Assemblies/$ASSEMBLY_NAME.$extension" \
        "$ASSEMBLIES_DIR/$ASSEMBLY_NAME.$extension"

    cmp -s \
        "$CANDIDATE_DIR/1.7/Assemblies/$ASSEMBLY_NAME.$extension" \
        "$ASSEMBLIES_DIR/$ASSEMBLY_NAME.$extension"

done

cp -- \
    "$BUILD_DIR/candidate-distribution.sha256" \
    "$RUNNER_DIR/diagnostic-mod.sha256"

cp -- \
    "$BUILD_DIR/diagnostic-source.sha256" \
    "$RUNNER_DIR/diagnostic-source.sha256"

verify_distribution

#endregion

#region Inspect installed diagnostic mod

echo
echo "=== CHECK EXISTING LOCAL INSTALLATION ==="

INSTALLED_MOD="$GAME_DIR/Mods/GW-RuntimeDiagnostics-DevelopmentOnly"

if [[ -d "$INSTALLED_MOD" ]]; then

    if (
        cd "$INSTALLED_MOD"

        sha256sum --check --status \
            "$RUNNER_DIR/diagnostic-mod.sha256" &&

        [[ "$(find . -type f | wc -l)" -eq 5 ]]
    ); then

        echo "[PASS] Installed diagnostic mod matches the build."

    else

        echo "[INFO] Installed diagnostic mod differs from this build."
        echo "[INFO] An explicit installation update is required."
        echo "[INFO] Existing installed mod was not modified."

    fi

else

    echo "[INFO] No existing diagnostic mod installation."
    echo "[INFO] The runtime runner will install it on first use."

fi

#endregion

echo
echo "=== BUILD RESULT ==="

echo "[PASS] Independent diagnostic compilation completed."
echo "[PASS] External diagnostic distribution verified."
echo "[PASS] Production content modules not modified."
echo "[PASS] Installed diagnostic mod not overwritten."
echo "[PASS] Build evidence retained."

echo
echo "Build directory:"
echo "$BUILD_DIR"
