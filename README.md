# Blackfish for Open OnDemand

## Overview

Blackfish for Open OnDemand is an Open OnDemand Batch Connect app that launches
a per-user [Blackfish](https://github.com/princeton-ddss/blackfish) AI
model-serving server, from a shared installation, as an interactive web
session directly on a login or
visualization node (the Open OnDemand cluster target for this app), not as a
Slurm batch job on a compute node. It is designed for researchers who need to
run AI models through Blackfish without installing or managing it themselves.
Blackfish itself submits model-serving jobs to compute nodes via Slurm and
forwards their ports from there, which is why its own server must run on a
login/visualization node rather than a compute node.

Users choose a site-provisioned Blackfish version, an application home
directory, and a session duration. Sites configure their cluster, shared
cache, installations, modules, and optional duration limits with standard
Open OnDemand sub-app overrides, without editing application code.

- Upstream project: [Blackfish](https://github.com/princeton-ddss/blackfish)
  ([Admin Guide](https://princeton-ddss.github.io/blackfish/latest/admin/architecture/))

## Features

- Launches a per-user Blackfish server, from a shared installation, via Open
  OnDemand Batch Connect
- Supports multiple shared Blackfish versions per site, selectable on the
  launch form
- Module-based or standalone executable installations
- Configurable session duration, with an optional site-enforced maximum
- Per-user application home directory, with automatic Slurm profile setup on
  first launch and preservation of existing profiles
- Timestamped launch-progress feedback in the session card

## Requirements

### Login/Visualization Node Software

- A shared [`blackfish-ai`](https://pypi.org/project/blackfish-ai/)
  installation (virtualenv executable or module-provided), provisioned by the
  site administrator; see [Installation](#installation) below
- Bash and `curl`
- Python 3 with its standard library (for first-time profile setup)
- Environment Modules or Lmod, only if a configured Blackfish version loads
  modules

### Open OnDemand

- Slurm (automatic profile setup currently creates a Slurm profile)
- Standard Open OnDemand Batch Connect (`role: batch_connect`); no OnDemand
  4.0+ automatic form fields are used

## Installation

### 1. Clone the repository

```bash
cd /var/www/ood/apps/sys
git clone https://github.com/princeton-ddss/blackfish-ondemand.git blackfish
cd blackfish

# Pin to a release (recommended)
git checkout v0.6.0
```

### 2. Provision shared Blackfish installations

Administrators must provision each Blackfish version in a shared location.
For example, with a compatible Python available:

```bash
install_dir=/shared/blackfish/envs/1.0.0
umask 022
test ! -e "$install_dir" || exit 1
python3.12 -m venv "$install_dir"
"$install_dir/bin/python" -m pip install 'blackfish-ai==1.0.0'
PYTHONNOUSERSITE=1 "$install_dir/bin/blackfish" version
```

The shared path should be writable only by administrators and
readable/executable by app users. Virtual environment entry points contain
absolute paths, so create environments directly in the shared directory
(do not copy or move an environment). Install each new version in a separate
directory, e.g. `/shared/blackfish/envs/1.0.1`. Module-provided installations
are also supported.

Beyond this OOD-specific setup, administrators should also follow the
recommended steps to provide shared Blackfish resources (models, images,
etc.); see the upstream
[Admin Guide](https://princeton-ddss.github.io/blackfish/latest/admin/architecture/).

### 3. Configure for your site

The app itself is generic. Configure it for a cluster with an Open OnDemand
sub-app override file. Don't edit the app's files. For a system app deployed
as `/var/www/ood/apps/sys/blackfish`:

```bash
mkdir -p /etc/ood/config/apps/blackfish
cp config/examples/princeton-della.yml /etc/ood/config/apps/blackfish/my-cluster.yml
# edit cluster, versions, executable, modules, and cache_dir
```

Each file in that directory becomes a launchable sub-app. Add one per cluster
or node type. For a dev sandbox app, put the file in `<app>/local/` instead (Git-ignored).

Use **Help > Restart Web Server** after changing overrides if values remain
stale (OnDemand may cache form configuration).

See [Configuration](#configuration) below, [docs/configuration.md](docs/configuration.md),
and the [Princeton Della](docs/deployments/princeton-della.md) example
deployment for details.

## Configuration

Override files are deep-merged over `form.yml.erb`, so they only set what
differs from the generic form. Leave `form:` alone, because arrays are
replaced, not merged.

| Key | Description | Default |
| --- | --- | --- |
| `cluster` | Required Open OnDemand cluster ID (the login/visualization node target). | none |
| `attributes.blackfish_version.options` / `.value` | Versions offered, as `[label, version]` pairs, and the preselected one. | `1.0.0` |
| `attributes.blackfish_executable.value` | Hidden. Absolute path, or `blackfish` when provided by modules; `%{version}` is substituted. | `blackfish` |
| `attributes.blackfish_modules.value` | Hidden. Space-separated modules to load; `%{version}` is substituted. | `blackfish/%{version}` |
| `attributes.cache_dir.value` | Hidden, required. Absolute shared cache path, used for first-time profile creation. | none |
| `attributes.bc_num_hours.value` / `.max` | Default and maximum session length, in hours (browser-enforced maximum). | `1` / none |

See [docs/configuration.md](docs/configuration.md) for override locations,
merge behavior, and validation.

## Known Limitations

- The duration maximum and version list are enforced by the form only; use
  scheduler or OnDemand policy for hard limits.
- See the [FAQs](#faqs) below for home-directory reuse across versions and
  running multiple simultaneous instances.
- The launcher creates a `Default` Slurm profile only when no profiles exist;
  existing profiles, including earlier `ondemand` entries, are preserved
  as-is and not renamed or added to.

## Development

### Testing

Developers can test the application locally by running:

```bash
ruby test/run.rb
```

Tests use temporary, neutral deployments and fake executables. They need
Ruby, Minitest, Bash, and Python 3; no cluster, shared
installation, or network access is required. They cover merging the example
overrides over the form, settings validation, staging snapshots, both executable/module forms,
profile preservation, failure handling, readiness, and escaped timestamped
feedback.

## FAQs

**Can I reuse a home directory across Blackfish versions?**

Blackfish applies database migrations at startup but does not enforce an
explicit downgrade guard. Earlier versions may not work with a home
initialized or upgraded by a newer version. Use separate homes for
incompatible Blackfish versions.

**Can a user run multiple instances of the app simultaneously?**

Yes, but they must use a separate home directory for each simultaneous
instance. Instances sharing a home also share database state and an
authentication-token file, which can cause conflicting initialization and CLI
authentication problems.

**I modified an override file, but I don't see any changes.**

OnDemand may cache form configuration: use **Help > Restart Web Server**
after override or form changes if values remain stale.
