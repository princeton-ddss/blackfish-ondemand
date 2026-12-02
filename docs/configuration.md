# Site configuration

The app is generic: `form.yml.erb` contains no site-specific values. A site
configures it the standard Open OnDemand way, with
[sub-app](https://osc.github.io/ood-documentation/latest/how-tos/app-development/interactive/sub-apps.html)
files that override the form. Nothing else in the app needs to change, so one
shared checkout can serve several clusters.

## Where override files go

| Deployment | Directory |
| --- | --- |
| System app, e.g. `/var/www/ood/apps/sys/blackfish` | `/etc/ood/config/apps/blackfish/` |
| Dev sandbox app | `<app checkout>/local/` (Git-ignored) |

The directory under `/etc/ood/config/apps/` must match the **deployed app
directory name** (`blackfish` above), not the repository name. The dashboard
reads that global directory only for system apps, when external app
configuration is enabled and the directory exists. Otherwise it reads the
app's own `local/` directory.

Each `*.yml` (or `*.yml.erb`) file becomes one launchable sub-app, named after
the file, for example `della-vis.yml`. When any sub-app file exists, the menu
lists only the sub-apps, not the bare generic app. Use one file per cluster
or node type.

## How overrides combine

The dashboard deep-merges each sub-app file over `form.yml.erb`:

- Mappings such as `attributes:` merge key by key. Setting
  `attributes.cache_dir.value` changes only that value, and the field keeps
  its widget, label, and help text.
- Arrays such as `form:` and `options:` are **replaced**. Don't set `form:`
  unless you want to replace the whole field list. Do set
  `blackfish_version.options` to the full list of versions you offer.

## Settings

| Key in the override file | Meaning | Generic default |
| --- | --- | --- |
| `cluster` | Required. Open OnDemand cluster ID: the login/visualization node target where the server runs. | none |
| `title` | Optional menu title for the sub-app. | app name |
| `attributes.bc_num_hours.value` / `.max` | Default and maximum session length in hours. The browser enforces `max`. | `1` / none |
| `attributes.blackfish_version.options` | Versions offered, as `[label, version]` pairs. | `[["1.0.0", "1.0.0"]]` |
| `attributes.blackfish_version.value` | Preselected version. | `"1.0.0"` |
| `attributes.blackfish_executable.value` | Hidden field. An absolute path, or `blackfish` when the modules put it on `PATH`. `%{version}` is replaced with the selected version. | `blackfish` |
| `attributes.blackfish_modules.value` | Hidden field. Space-separated modules to load. `%{version}` is substituted. Use `""` for none. | `blackfish/%{version}` |
| `attributes.cache_dir.value` | Hidden field, required. Absolute shared cache path, used only when creating a user's first profile. | `""` (launch fails until set) |
| `attributes.home_dir.value` | Default per-user app home. | `~/.blackfish` |

The generic defaults suit a site that publishes `blackfish/<version>` modules.
Such a site only needs to set `cluster`, the version list, and `cache_dir`.
See [`config/examples/module-site.yml`](../config/examples/module-site.yml).
For an executable in a per-version virtual environment, see
[`config/examples/princeton-della.yml`](../config/examples/princeton-della.yml):

```yaml
cluster: "della-vis2"
attributes:
  blackfish_version:
    value: "1.0.0"
    options:
      - ["1.0.0", "1.0.0"]
  blackfish_executable:
    value: "/scratch/gpfs/DDSS/.blackfish/envs/%{version}/bin/blackfish"
  blackfish_modules:
    value: "anaconda3/2024.6"
  cache_dir:
    value: "/scratch/gpfs/DDSS/.blackfish"
```

The site fields are hidden and set to `cacheable: false`, so a user's cached
form values never pin an old executable or cache path after you change them.

## Validation

All values come from the submitted form. When a job is staged, the app checks
that:

- the version looks like a version string
- the executable is absolute, or is `blackfish` with at least one module
- module names don't start with `-`
- `cache_dir` is set and absolute
- the duration is a positive integer

On the node, it checks that the executable exists and that
`blackfish version` reports the selected version. Template values are
shell-escaped.

Hidden fields and browser limits such as `max` can be changed by a determined
user. This is not a privilege boundary, since the job runs as that user either
way, but the app-level duration maximum and version list are advisory. Use
scheduler or OnDemand policy for hard limits.

## Configuration changes

The dashboard reads override files when it renders the form. Already-staged
jobs are unaffected. Use **Help > Restart Web Server** if a change doesn't
show up.
