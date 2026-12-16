# Changelog

All significant changes to RimWorld RuntimeTestRunner are documented
in this file.

## [1.0.0] - Unreleased

Initial independently maintained RuntimeTestRunner release candidate.

### Added

- Automated RimWorld 1.7 startup validation.
- Development-only in-game RuntimeDiagnostics module.
- Versioned JSON diagnostic requests and reports.
- Native game initialization verification.
- Active module inventory and load-order verification.
- Managed assembly identity, version and checksum assertions.
- Native definition presence assertions.
- Harmony patch registration assertions.
- Automatic native game shutdown.
- Process exit-code verification.
- Runtime timeout handling and controlled process cleanup.
- Isolated runtime save-data directories.
- Original configuration and save backups.
- Before-and-after environment integrity manifests.
- Configurable protected directories.
- Configurable expected module installation locations.
- Runtime log collection and error classification.
- Narrowly scoped known-error allowlist.
- Machine-readable external acceptance reports.
- Portable Git Bash launcher.
- Shared local path resolution.
- Independent diagnostic build system.
- Diagnostic distribution verification.
- Private local configuration template.
- Framework standalone runtime profile.
- Framework and Core Imperialis integration profile.
- Generic startup runtime profile.
- Generic startup and startup-only diagnostics as launcher defaults.
- Normal active mod list support.
- Built-in startup-only diagnostic specification.
- ShieldApparel diagnostic specification.
- Independent infrastructure validation utilities.
- Repository privacy exclusions and line-ending rules.
- Independent RimWorld RuntimeTestRunner project branding.

### Fixed

- Windows process exit-code retention.
- Overly environment-specific runner configuration.
- Hardcoded mandatory GrimWorld distribution protection.
- Hardcoded expected GrimWorld module installation locations.
- Diagnostic installation integrity verification.
- Historical run identifier requirements in reusable log validation.
- Missing Vanilla Expanded Framework dependency in the
  Framework-Core test profile.

### Validation

- Independent infrastructure tests: 62/62 passed.
- Additional launcher default and override preflights: 8/8 passed.
- Combined infrastructure and launcher tests: 70/70 passed.
- Framework standalone runtime assertions: 34/34 passed.
- Framework-Core runtime assertions: 35/35 passed.
- Generic startup runtime assertions: 17/17 passed.
- Initial portable runtime assertions: 86/86.
- Default generic startup revalidation: 19/19 passed.
- Combined accepted runtime assertions: 105/105.
- In-game diagnostic assertions: 36/36, included in the combined total.
- Independent diagnostic compilation: zero warnings and errors.
- Rebuilt diagnostic distribution: byte-identical on the tested machine.
- Unexpected error markers in accepted configurations: zero.
- Forced shutdowns in accepted configurations: zero.
- Original configuration and saves: unchanged.
- Production GrimWorld distributions: unchanged.

### Known Limitations

- Startup validation does not establish gameplay compatibility.
- Automatic dependency resolution is not implemented.
- Automatic replacement of mismatched installed diagnostic modules
  is not implemented.
- Automatic restoration of unexpectedly modified original configuration
  or saves is not implemented.
- Distribution publication is not an atomic transaction.
- Cross-machine build reproducibility has not been established.
- The normal-modlist profile has not received runtime acceptance
  within the initial portable validation matrix.
- A completely clean RimWorld installation has not been tested.
- Linux and macOS execution have not been validated.
- Public redistribution licensing remains undecided.

## Core runtime check addition - 2026-12-16

- Added the reusable `core-imperialis` diagnostic specification.
- Added three managed assembly expectations and twelve required
  Core definition expectations.
- Documented usage with the `framework-core` profile.
- No changes to the diagnostic assembly or launcher implementation.
