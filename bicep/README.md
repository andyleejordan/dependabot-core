## `dependabot-bicep`

Bicep support for [`dependabot-core`](https://github.com/dependabot/dependabot-core).

This gem implements two ecosystems backed by the `bicep dependency` CLI (`schemaVersion: 1`, [REP 0028](https://github.com/Azure/bicep-reps/blob/main/active/0028-bicep-update-discovery.md)):

- `bicep-artifacts` (`bicep_artifacts`): OCI registry modules and extensions declared in `.bicep`, `.bicepparam`, and `bicepconfig.json`.
- `bicep-compiler` (`bicep_compiler`): Exact `bicep.version` pins in `bicepconfig.json`.

Both jobs use the same CLI bundled in the `bicep` updater image. Neither job installs the project's compiler, compiles the project, or changes resource API versions. Compiler ranges are reported in the log and left alone.

The [dependency commands](https://github.com/Azure/bicep/blob/853255efb56d71be1dcc83eb8eb2b887d0274056/docs/experimental/dependency-commands.md) are experimental and **not in the release pinned in the Dockerfile**. For local integration, pass a `bicep-local` build context containing the prerelease Linux executable named `bicep-linux-x64` or `bicep-linux-arm64`. The default image needs a release with these commands before rollout. Private registry support still needs verification through the credential proxy.

```yaml
version: 2
updates:
  - package-ecosystem: bicep-artifacts
    directory: /infra
    schedule:
      interval: weekly
  - package-ecosystem: bicep-compiler
    directory: /infra
    schedule:
      interval: monthly
```

The configured directories select `.bicep` and `.bicepparam` entrypoints. Bicep follows local references and inherited configuration in the repository, so an update can edit a shared file outside `/infra`. Excluded files remain readable but aren't edited.

`bicep dependency outdated --kind artifact` or `--kind compiler` supplies candidate versions, publication dates for cooldowns, and exact targets. Dependabot passes the selected `target` unchanged to `bicep dependency update` with `--from` set to the current version. Both commands use [schema version 1 JSON](https://github.com/Azure/bicep/blob/853255efb56d71be1dcc83eb8eb2b887d0274056/docs/experimental/dependency-json.md). A nonzero exit or any reported error discards the entire inventory or temporary workspace, including files already written.

### Running the tests

1. Start a development shell

   ```sh
   $ bin/docker-dev-shell bicep
   ```

2. Run the test suite

   ```sh
   [dependabot-core-dev] ~ $ cd bicep && rspec
   ```
