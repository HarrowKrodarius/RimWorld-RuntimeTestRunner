# RimWorld RuntimeTestRunner

An independent development utility for automated RimWorld runtime startup
validation, diagnostic assertions and environment integrity verification.

Developed and maintained by **Harrow Krodarius**.

Originally developed to support the GrimWorld 40,000 unofficial continuation
and RimWorld 1.7 migration, RuntimeTestRunner can also execute generic startup
tests without active GrimWorld content modules.

## Current Version

The project is independent of GrimWorld content modules. Historical diagnostic
assembly names, package identifiers, installation paths and `GW_*` environment
variables are retained for compatibility with the validated implementation.

- Proposed release: 1.0.0
- Target game version: RimWorld 1.7
- Target runtime: .NET 10
- Diagnostic request schema: 1
- Diagnostic report schema: 1
- Supported operating system: Windows
- Repository distribution: Source only

## Features

- Automated RimWorld startup and shutdown.
- Isolated runtime save-data directories.
- Configurable module profiles.
- Verification of active modules and load order.
- Verification of native game initialization.
- Managed assembly identity and checksum assertions.
- Native RimWorld definition assertions.
- Harmony patch registration assertions.
- Configurable protected directory verification.
- Configurable expected module installation locations.
- Original configuration and save backups.
- Before-and-after filesystem integrity manifests.
- Diagnostic distribution integrity verification.
- Runtime log collection and error classification.
- Machine-readable JSON acceptance reports.
- Independent diagnostic assembly compilation.
- Configurable runtime timeouts.
- Process exit-code verification.
- Controlled cleanup of runner-owned game processes.

## Architecture

RuntimeTestRunner consists of three primary components:

| Component | Responsibility |
| --- | --- |
| Bash launcher | Configuration resolution, argument validation and preflight checks |
| PowerShell runner | Environment protection, process management and acceptance verification |
| RuntimeDiagnostics | In-game inspection and diagnostic report generation |

The diagnostic module executes inside RimWorld and reports the actual loaded
modules, managed assemblies and requested diagnostic assertions.

The external runner verifies the diagnostic report, collects runtime logs,
checks environment integrity and determines final acceptance.

## Repository Structure

    RimWorld-RuntimeTestRunner/
    |-- build.sh
    |-- run.sh
    |-- Run-RuntimeTest.ps1
    |-- README.md
    |-- CHANGELOG.md
    |-- Config/
    |   |-- paths.sh
    |   |-- Resolve-LocalSettings.ps1
    |   |-- ProtectionSettings.ps1
    |   |-- LogErrorClassification.ps1
    |   |-- known-log-errors.json
    |   |-- local-settings.example.json
    |   |-- Test-ProtectionSettings.ps1
    |   |-- Test-ProtectionReparsePoints.ps1
    |   |-- Test-IntegrityHelpers.ps1
    |   |-- Test-LogErrorClassification.ps1
    |   `-- Test-RecordedLogClassification.ps1
    |-- Profiles/
    |   |-- framework-standalone.txt
    |   |-- framework-core.txt
    |   `-- generic-startup.txt
    |-- Checks/
    |   `-- shield-apparel.json
    |-- DiagnosticMod/
    |   |-- About/
    |   |   `-- About.xml
    |   `-- LoadFolders.xml
    `-- Source/
        `-- RuntimeDiagnostics/
            |-- RuntimeDiagnostics.csproj
            |-- DiagnosticBootstrap.cs
            |-- DiagnosticChecks.cs
            `-- DiagnosticModels.cs

Generated build outputs, private settings and runtime evidence are excluded
from version control.

## Requirements

- Windows.
- Git Bash.
- Windows PowerShell.
- .NET 10 SDK.
- A working RimWorld 1.7 installation.
- A compatible Harmony installation.
- Access to the required RimWorld and Harmony managed assemblies.
- Sufficient disk space for isolated runtime directories and backups.

The diagnostic project references locally installed game assemblies.

RuntimeTestRunner does not distribute RimWorld, Harmony or third-party
managed assemblies.

Close RimWorld before building, installing diagnostics or executing tests.

## Local Configuration

Copy the example configuration:

```bash
cp Config/local-settings.example.json Config/local-settings.json
```

Edit the private configuration with your local installation paths.

Example:

```json
{
  "SchemaVersion": 1,
  "GameDirectory": "C:/Games/RimWorld",
  "OriginalDataDirectory": "C:/Users/Example/AppData/LocalLow/Ludeon Studios/RimWorld by Ludeon Studios",
  "HarmonyAssemblyPath": "C:/Mods/Harmony/1.7/Assemblies/0Harmony.dll",
  "ProtectedDirectories": [],
  "ExpectedModuleLocations": []
}
```

The paths above are illustrative and must be replaced with actual paths.

Do not commit `Config/local-settings.json`.

### Configuration Resolution

Game installation resolution:

1. Explicit `--game-dir` argument.
2. `GW_RIMWORLD_DIR` environment variable.
3. Parent directory of `GW_MODS_DIR`.
4. Private local configuration.

Original save-data resolution:

1. Explicit `--data-dir` argument.
2. `GW_RIMWORLD_DATA` environment variable.
3. Private local configuration.
4. Standard Windows RimWorld save-data directory.

Harmony assembly resolution:

1. Explicit `--harmony-path` argument.
2. `GW_HARMONY_PATH` environment variable.
3. Private local configuration.

## Building RuntimeDiagnostics

Run the build preflight:

```bash
bash build.sh --preflight
```

Compile the diagnostic module:

```bash
bash build.sh
```

Verify the generated diagnostic distribution:

```bash
bash build.sh --verify
```

Explicit installation paths can also be supplied:

```bash
bash build.sh \
    --game-dir "/c/Games/RimWorld" \
    --harmony-path "/c/Mods/Harmony/1.7/Assemblies/0Harmony.dll"
```

The build produces:

- GrimWorld.RuntimeDiagnostics.dll
- GrimWorld.RuntimeDiagnostics.xml
- GrimWorld.RuntimeDiagnostics.deps.json

These files are placed in the generated diagnostic distribution under
`DiagnosticMod/1.7/Assemblies/`.

The build process retains compilation evidence and preserves an existing
verified external distribution before replacing its generated artifacts.

Generated build outputs are not committed.

The build system does not overwrite the diagnostic module installed in the
game's Mods directory.

If an existing installed diagnostic distribution differs from a newly built
distribution, an explicit installation update is required before further
runtime testing.

Automated replacement of an existing mismatched installation is not
implemented in this release.

## Running Tests

Running `bash run.sh` without arguments uses the `generic-startup` profile
and the `startup-only` diagnostic specification.

GrimWorld-specific diagnostic assertions must be selected explicitly using
`--check shield-apparel`.

Display available profiles and diagnostic specifications:

```bash
bash run.sh --list
```

Display launcher help:

```bash
bash run.sh --help
```

Execute a runtime preflight without launching RimWorld:

```bash
bash run.sh \
    --profile generic-startup \
    --check startup-only \
    --preflight
```

Execute a generic startup test:

```bash
bash run.sh \
    --profile generic-startup \
    --check startup-only
```

Execute a Framework standalone test:

```bash
bash run.sh \
    --profile framework-standalone \
    --check shield-apparel
```

Execute a Framework and Core Imperialis integration test:

```bash
bash run.sh \
    --profile framework-core \
    --check shield-apparel
```

Specify a runtime timeout:

```bash
bash run.sh \
    --profile generic-startup \
    --check startup-only \
    --timeout 600
```

The supported timeout range is 30 through 3600 seconds.

## Included Profiles

### Generic Startup

Profile: `generic-startup`

Configured modules:

- Harmony
- RimWorld base game

RuntimeDiagnostics is automatically appended.

This profile is intended for generic startup validation without active
GrimWorld content modules or DLC requirements.

Use the `startup-only` diagnostic specification.

### Framework Standalone

Profile: `framework-standalone`

Configured modules:

- Harmony
- RimWorld base game
- Royalty
- Ideology
- Biotech
- Anomaly
- Odyssey
- GrimWorld Framework

RuntimeDiagnostics is automatically appended.

This profile is intended for GrimWorld Framework development and regression
testing independently of Core Imperialis.

### Framework and Core

Profile: `framework-core`

Configured modules:

- Harmony
- RimWorld base game
- Royalty
- Ideology
- Biotech
- Anomaly
- Odyssey
- Vanilla Expanded Framework
- GrimWorld Framework
- Core Imperialis

RuntimeDiagnostics is automatically appended.

Vanilla Expanded Framework is required by Core Imperialis and must not be
omitted from this profile.

### Normal Mod List

Profile: `normal-modlist`

Uses the active module list from the original RimWorld configuration.

Original mod settings and existing saves are not copied into the isolated
test directory.

RuntimeDiagnostics is appended for the isolated test.

This profile may expose unrelated third-party startup errors. Such errors
remain blocking unless explicitly covered by the reviewed error allowlist.

The normal-modlist profile has not been runtime-accepted as part of the
initial portable runner acceptance matrix.

## Custom Profiles

Create a text file in `Profiles/` containing one package ID per line in the
required load order.

Example:

```text
brrainz.harmony
ludeon.rimworld
```

For a file named `custom-test.txt`, execute:

```bash
bash run.sh \
    --profile custom-test \
    --check startup-only
```

Profiles must include their required dependencies.

RuntimeTestRunner does not automatically resolve missing mod dependencies,
download mods or reorder the requested module list.

The actual loaded module order must match the requested module order.

## Diagnostic Specifications

### Startup Only

The built-in `startup-only` specification verifies:

- Native game initialization.
- Exact active module inventory and order.

It does not require custom assembly, definition or Harmony assertions.

### Shield Apparel

The included `shield-apparel` specification verifies:

- Expected GrimWorld assemblies.
- The accepted ShieldApparel candidate assembly checksum.
- Shared shield and two-handed categories.
- Draft-state Harmony patch registrations.
- Shield visibility Harmony patch registration.
- Absence of legacy ShieldApparel TickRare patches.
- Presence of the existing GW4KArmor apparel graphics postfix.

This specification is tied to the accepted GrimWorld migration baseline.

If the targeted ShieldApparel assembly is legitimately rebuilt or changed,
its expected checksum must be reviewed and updated.

### Custom Diagnostic Specifications

Additional JSON diagnostic specifications can be placed in `Checks/`.

Supported assertion categories include:

- Assemblies
- Definitions
- Patches

Assembly assertions can verify identity, version, checksum and expected
loaded assembly count.

Definition assertions can verify whether a named definition of a specified
type is present.

Harmony assertions can verify patch kind, owner, patch assembly and expected
registration count for an explicitly identified native method signature.

Refer to the included diagnostic specification and diagnostic data models
for the supported field structure.

## Optional Environment Protection

Original configuration, saves and diagnostic integrity are always protected.

Additional mod distributions can be protected through the private
configuration.

Example:

```json
{
  "SchemaVersion": 1,
  "GameDirectory": "",
  "OriginalDataDirectory": "",
  "HarmonyAssemblyPath": "",
  "ProtectedDirectories": [
    {
      "Id": "framework",
      "Label": "Framework distribution",
      "RelativePath": "Mods/GrimWorld-Framework/1.7/Assemblies"
    },
    {
      "Id": "core",
      "Label": "Core distribution",
      "RelativePath": "Mods/Core-Imperialis/1.7/Assemblies"
    }
  ],
  "ExpectedModuleLocations": [
    {
      "PackageId": "grimworld.framework",
      "RelativePath": "Mods/GrimWorld-Framework"
    },
    {
      "PackageId": "grimworld.core",
      "RelativePath": "Mods/Core-Imperialis"
    }
  ]
}
```

Replace the example paths with paths appropriate for your installation.

Protected directories are verified even when their corresponding modules
are not active.

Expected module locations are checked when the corresponding packages are
active.

Configured paths must resolve to existing directories within the game
installation.

Absolute paths, traversal components, duplicate protection identifiers and
unsupported reparse-point paths are rejected.

Protection paths outside the game installation, including external Workshop
directories, are not supported by this configuration mechanism.

Generic operation can use empty protection arrays.

Optional directory protections remain enabled when configured, even when
running the default generic startup profile.

## Runtime Isolation

Each test receives a dedicated runtime directory.

The runner:

1. Verifies that RimWorld is closed.
2. Validates the requested configuration.
3. Backs up and verifies the original configuration and saves.
4. Records integrity manifests.
5. Prepares or verifies the development-only diagnostic installation.
6. Generates an isolated module configuration.
7. Launches RimWorld with an explicit isolated save-data directory.
8. Waits for the in-game diagnostic report.
9. Requests and verifies native game shutdown.
10. Collects available runtime logs.
11. Verifies the original environment.
12. Records the final acceptance outcome.

The original active module configuration is not intentionally replaced.

The diagnostic module is installed under:

    Mods/GW-RuntimeDiagnostics-DevelopmentOnly

It is enabled in the isolated test configuration only.

An existing installation must match the expected diagnostic distribution.

The development-only installation is retained after testing.

## Runtime Evidence

Runtime results are stored under the local `Runs/` directory.

Evidence may include:

- Diagnostic request JSON.
- In-game diagnostic report JSON.
- External acceptance JSON.
- Acceptance status.
- Collected runtime logs.
- Detected, known and unexpected error reports.
- Original configuration and save backups.
- Before-and-after integrity manifests.
- Process output.

The latest run pointer identifies the most recent runtime evidence
directory.

An accepted run must satisfy all applicable diagnostic, process, log and
integrity requirements.

A successful process exit alone does not establish runtime acceptance.

## Runtime Error Classification

Runtime logs are scanned for supported error markers.

Unknown matching error markers block runtime acceptance.

The known-error allowlist is stored in:

    Config/known-log-errors.json

Allowlist entries are reviewed and narrowly scoped using:

- Exact error message.
- Allowed runtime profiles.
- Excluded active packages.
- Documented reason and evidence.

Missing dependencies, failed definition loading and genuine gameplay
compatibility errors must not be broadly suppressed.

The initial allowlist contains a narrowly scoped duplicate-package
environment error for the relevant GrimWorld test profiles.

Generic startup does not inherit that profile-specific exception.

All detected errors remain recorded even when classified as known.

## Validation Status

The initial portable implementation was validated using RimWorld 1.7,
.NET SDK 10.0.400 and the available Harmony 3.0.0.0 assembly.

### Independent Infrastructure Tests

| Test category | Passed |
| --- | ---: |
| Process exit-code handling | 2/2 |
| Error classification | 9/9 |
| Launcher argument validation | 9/9 |
| Build argument validation | 7/7 |
| Protection configuration validation | 19/19 |
| Reparse-point validation | 4/4 |
| Integrity helper validation | 12/12 |
| Additional launcher default and override preflights | 8/8 |
| Total | 70/70 |

The independent diagnostic compilation completed with zero warnings and
zero errors.

On the tested development machine, the rebuilt diagnostic distribution was
byte-identical to the previously accepted distribution.

Cross-machine binary reproducibility has not been established.

### Runtime Acceptance

| Configuration | Active packages | In-game checks | Overall checks |
| --- | ---: | ---: | ---: |
| Framework standalone | 9 | 16/16 | 34/34 |
| Framework and Core | 11 | 16/16 | 35/35 |
| Generic startup | 3 | 2/2 | 17/17 |
| Default generic startup with configured protections | 3 | 2/2 | 19/19 |
| Total | | 36/36 | 105/105 |

The in-game checks are included within the overall runtime check totals.

The initial portable acceptance matrix contained 86 successful assertions.
Following the generic launcher default changes, a targeted runtime test
passed another 19 assertions without rebuilding the diagnostic assembly.

All four accepted runtime executions completed with:

- Zero detected error markers.
- Zero unexpected error markers.
- Successful native process shutdown.
- Process exit code zero.
- No forced process termination.
- Unchanged original configuration and saves.
- Unchanged diagnostic distribution and installation.

The Framework and Core production distributions also remained unchanged.

Negative integration tests demonstrated that missing dependency errors
correctly cause runtime rejection.

Private runtime reports and acceptance evidence are retained locally and
are not distributed with this repository.

## Safety and Limitations

RuntimeTestRunner is a development utility, not a complete gameplay
testing framework.

Important limitations:

- Startup acceptance does not establish gameplay compatibility.
- Visual rendering, combat behavior and save serialization require
  separate validation.
- Generic startup was tested without active GrimWorld content modules,
  but not on an installation where GrimWorld had never been installed.
- Runtime log scanning detects supported error markers rather than every
  possible game malfunction.
- Original configuration and save directories are backed up and verified,
  but automatic restoration after unexpected external modification is not
  implemented.
- Build publication uses verified files and recovery backups, but is not
  an atomic distribution transaction.
- Optional path protection is limited to supported directories within the
  game installation.
- Concurrent external changes to the game installation must be avoided.
- Forced process cleanup is a failure condition, not successful acceptance.
- A mismatched installed diagnostic distribution requires an explicit
  installation update.
- Linux and macOS execution have not been validated.

The runner cannot guarantee recovery from hardware failure, external
process interference or arbitrary third-party mod behavior.

Keep independent backups of important saves and development repositories.

Runtime evidence and backups can consume significant disk space.

Review local evidence before deleting old runtime directories.

## Repository Privacy

The repository is intended to contain source code, safe configuration
examples, diagnostic specifications and documentation.

The following must remain local:

- Private installation settings.
- Absolute personal filesystem paths.
- Original save files.
- Original game configuration.
- Runtime reports and logs.
- Historical run identifiers.
- Environment integrity manifests.
- Runtime backups.
- Generated build artifacts.
- Game assemblies.
- Harmony assemblies.
- Third-party assemblies.
- Credentials and access tokens.

Review staged Git changes before committing or pushing.

Do not rely exclusively on ignore rules to prevent accidental disclosure.

## Development Workflow

The intended branch structure is:

- `main`: accepted stable source.
- `staging`: integration and development validation.
- `feature/*`: new functionality.
- `fix/*`: targeted corrections.

Use focused changes, preserve accepted evidence locally and validate
modifications before integration.

Keep runtime infrastructure changes independent from production GrimWorld
module changes.

## Licensing

RuntimeTestRunner is independently developed by Harrow Krodarius.

The repository is initially intended for private development use.

No public redistribution license has been selected for the initial
repository.

Third-party software, game assemblies and referenced dependencies remain
subject to their respective licenses and ownership.

A separate licensing and publication review is required before public
distribution.

## Disclaimer

RuntimeTestRunner is an unofficial development utility.

It is not affiliated with or endorsed by Ludeon Studios, the Harmony
developers or the original GrimWorld development team.

### Core Imperialis diagnostics

The `core-imperialis` check verifies the presence and identities of the
maintained Core assemblies, the shared Framework assembly and
representative required Core definitions.

Run it using:

```bash
bash run.sh --profile framework-core --check core-imperialis
```

The reusable check does not pin assembly checksums or require optional
vehicle definitions to be absent. Candidate-specific acceptance runs
may add those expectations when appropriate.

The original candidate-specific check passed 39 of 39 automated checks,
including 20 of 20 in-game assertions, on 2026-12-16.

The check validates startup and definition availability. It does not
replace targeted gameplay or asset-resolution testing.
