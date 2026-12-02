# Princeton Della deployment example

This is one public, deployment-specific example. Its paths and module names
are not shared application defaults.

[`config/examples/princeton-della.yml`](../../config/examples/princeton-della.yml)
is a sub-app override that selects:

- Open OnDemand cluster `della-vis2`
- shared cache `/scratch/gpfs/DDSS/.blackfish`
- Blackfish 1.0.0 at `/scratch/gpfs/DDSS/.blackfish/envs/1.0.0/bin/blackfish`
  (via `envs/%{version}/bin/blackfish`)
- runtime module `anaconda3/2024.6`
- a duration maximum of 8 hours

Verify the paths, permissions, available modules, and supported Python
version on the target nodes before deploying. Provision images in the shared
cache using the Blackfish administration workflow.

## Shared installation

Run once as the shared installation owner, into a fresh destination:

```bash
module load anaconda3/2024.6
umask 022
install_dir=/scratch/gpfs/DDSS/.blackfish/envs/1.0.0
test ! -e "$install_dir" || exit 1
python -m venv "$install_dir"
"$install_dir/bin/python" -m pip install 'blackfish-ai==1.0.0'
PYTHONNOUSERSITE=1 "$install_dir/bin/blackfish" version
```

Ordinary app users need read and execute access to the installation and all
parent directories. Only installation administrators should have write
access. To offer a new version, install it alongside under `envs/<version>`
and add it to `blackfish_version.options` in the override.

## Production

The generic app is deployed once, for example as
`/var/www/ood/apps/sys/blackfish`. The Della settings live in
`/etc/ood/config/apps/blackfish/della-vis.yml`, a copy of the example adjusted
as needed and kept under site configuration management. Add one file per
cluster or node type. Updating the app checkout never touches these files.

## Dev sandbox

```bash
cd "$HOME/ondemand/dev/blackfish-ondemand"
mkdir -p local
cp config/examples/princeton-della.yml local/della-vis.yml
```

`local/` is Git-ignored. Use **Help > Restart Web Server** and reopen the form
after changing it. Launch with a fresh app home, then with an existing one, to
check that the initial `Default` profile is created and that existing profiles
and defaults are preserved.

## Migrating from 0.4/0.5 (`config/site.yml`)

| `site.yml` | Override file |
| --- | --- |
| `cluster` | `cluster` |
| `cache_dir` | `attributes.cache_dir.value` |
| `default` | `attributes.blackfish_version.value` |
| `versions` keys | `attributes.blackfish_version.options` |
| `versions.<v>.executable` | `attributes.blackfish_executable.value`, using `%{version}` for the varying part |
| `versions.<v>.modules` | `attributes.blackfish_modules.value`, space-separated |
| `duration_hours.default` / `max` | `attributes.bc_num_hours.value` / `max` |

`config/site.yml` and `BLACKFISH_OOD_CONFIG` are no longer read. Remove them
after migrating.
