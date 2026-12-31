## `dependabot-bicep`

Bicep support for [`dependabot-core`](https://github.com/dependabot/dependabot-core).

This gem implements two ecosystems backed by the `bicep dependency` CLI (`schemaVersion: 1`, [REP 0028](https://github.com/Azure/bicep-reps/blob/main/active/0028-bicep-update-discovery.md)):

- `bicep-artifact` (`bicep_artifact`): OCI registry modules and extensions declared in `.bicep`, `.bicepparam`, and `bicepconfig.json`.
- `bicep-compiler` (`bicep_compiler`): Exact `bicep.version` pins in `bicepconfig.json`.

Both jobs use the same CLI bundled in the `bicep` updater image. Neither job installs the project's compiler, compiles the project, or changes resource API versions. Compiler ranges are reported in the log and left alone.

The [dependency commands](https://github.com/Azure/bicep/blob/853255efb56d71be1dcc83eb8eb2b887d0274056/docs/experimental/dependency-commands.md) are experimental and **not in the release pinned in the Dockerfile**. For local integration, pass a `bicep-local` build context containing the prerelease Linux executable named `bicep-linux-x64` or `bicep-linux-arm64`. The default image needs a release with these commands before rollout. Private registry support still needs verification through the credential proxy.

File fetching requires the beta ecosystems flag. These are the proposed configuration names, not yet available on GitHub:

```yaml
version: 2
updates:
  - package-ecosystem: bicep-artifact
    directory: /infra
    schedule:
      interval: weekly
  - package-ecosystem: bicep-compiler
    directory: /infra
    schedule:
      interval: monthly
```

The configured directories select `.bicep` and `.bicepparam` entrypoints. Bicep follows local references and inherited configuration in the repository, so an update can edit a shared file outside `/infra`. Excluded files remain readable but aren't edited.

Discovery reads the checkout directly when the fetched files match it and the working tree contains no symlinks. Otherwise, Dependabot uses a temporary copy with the current dependency files overlaid. Updates always use a temporary copy. The copy omits symlinks, so references through symlinks aren't supported.

`bicep dependency outdated --kind artifact` or `--kind compiler` supplies candidate versions, publication dates for cooldowns, and exact targets. Dependabot passes the selected `target` unchanged to `bicep dependency update` with `--from` set to the current version. Both commands use [schema version 1 JSON](https://github.com/Azure/bicep/blob/853255efb56d71be1dcc83eb8eb2b887d0274056/docs/experimental/dependency-json.md). A nonzero exit or any reported error discards the entire inventory or temporary workspace, including files already written.

### Previewing both updates

Use a trusted Linux build of the [Bicep dependency commands](https://github.com/Azure/bicep/pull/20744) for the container's architecture. From the repository root, copy the executable into the development shell's `tmp` mount:

```sh
mkdir -p tmp
install -m 755 /path/to/bicep-linux-x64 tmp/bicep-preview
bin/docker-dev-shell bicep
```

Inside the shell, run:

```sh
DEPENDABOT_BICEP_CLI_PATH="$PWD/tmp/bicep-preview" bash bicep/script/demo
```

The demo uses a temporary local repository and live public release data. It prints PR previews without opening PRs. With no cooldown, expect a module tag change in `infra/main.bicep` and a separate compiler pin change in `infra/bicepconfig.json`. Compare those with the 365-day runs. The versions that qualify depend on the run date and the releases' `publishedAt` values.

### Running the tests

Run `bin/test bicep` from the repository root. The specs don't need a preview CLI or registry access.
