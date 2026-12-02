# Changelog

All notable changes to this app are documented here. Versions follow
[Semantic Versioning](https://semver.org/) and match the Git tags in this
repository.

## [0.6.0] - Unreleased

### Changed

- **Breaking:** Site configuration now uses standard Open OnDemand sub-app
  overrides of `form.yml.erb` (for example
  `/etc/ood/config/apps/blackfish/<cluster>.yml`) instead of
  `config/site.yml`, so one generic system app can serve several clusters.
  The cluster, versions, executable, modules, cache directory, and duration
  limits are now form attributes; executable, modules, and cache are hidden,
  non-cached fields. `config/site.yml` and `BLACKFISH_OOD_CONFIG` are no
  longer read; see `docs/deployments/princeton-della.md` for migration.
- The duration maximum and version list are now enforced by the form, not
  re-checked against a trusted file when staging.

## [0.5.0] - 2026-11-18

### Added

- Added `LICENSE` (MIT), `CHANGELOG.md`, and `appverse.yml` catalog metadata
  to prepare the app for submission to the Open OnDemand Appverse.

### Changed

- Reshaped `README.md` into the Overview/Requirements/Installation/
  Configuration/Known Limitations structure, and corrected the description
  of where the Blackfish server runs: on a login/visualization node, not as
  a Slurm batch job on a compute node.
- Added `min` and `required` to the `bc_num_hours` form field.

## [0.4.0] - 2026-11-12

### Changed

- Separated site configuration (`config/site.yml`) from the shared app code,
  so administrators no longer edit tracked templates to deploy or update a
  site.

### Fixed

- Ignored inherited user site-packages so they cannot shadow a shared
  Blackfish installation.

## [0.3.0] - 2026-04-16

### Changed

- Bumped the default Blackfish version to `1.0.0a0`.
- Updated the default shared cache directory for the Princeton Della
  deployment.
- Updated README documentation.

### Fixed

- Used a conda-managed environment and upgraded `pip` for shared
  installations.

## [0.2.0] - 2026-01-17

### Changed

- Removed the runtime UI build step; installations now ship as a single
  per-user Blackfish installation.
- Used a compatible release specifier for the selected Blackfish version and
  pinned to the latest compatible patch.

## [0.1.0] - 2025-07-18

### Added

- Initial release: launches a shared Blackfish server on a single HPC
  compute node via Open OnDemand Batch Connect, with a form for selecting a
  shared installation, app home directory, and session duration.
