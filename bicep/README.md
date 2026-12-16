## `dependabot-bicep`

Bicep support for [`dependabot-core`](https://github.com/dependabot/dependabot-core).

This gem implements two ecosystems backed by the `bicep dependency` CLI (`schemaVersion: 1`, [REP 0028](https://github.com/Azure/bicep-reps/blob/main/active/0028-bicep-update-discovery.md)):

- `bicep-artifacts` (`bicep_artifacts`): OCI registry modules and extensions declared in `.bicep`, `.bicepparam`, and `bicepconfig.json`.
- `bicep-cli` (`bicep_cli`): Exact `bicep.version` pins in `bicepconfig.json`.

### Running the tests

1. Start a development shell

   ```sh
   $ bin/docker-dev-shell bicep
   ```

2. Run the test suite

   ```sh
   [dependabot-core-dev] ~ $ cd bicep && rspec
   ```
