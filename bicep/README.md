# `dependabot-bicep`

Bicep support for [`dependabot-core`][core-repo].

## Prototype scope

This proof of concept updates exact SemVer tags for public Azure Verified
Modules referenced from `.bicep` module declarations:

```bicep
module storage 'br/public:avm/res/storage/storage-account:0.18.0' = {
  name: 'storage'
}
```

The equivalent explicit MCR form and aliases configured directly in the
configured directory's `bicepconfig.json` are supported. The parser is a
self-contained C# helper pinned to `Azure.Bicep.Core` 0.47.16. That NuGet
package does not currently promise API stability, so production support needs
an upstream stability agreement or an explicit adapter-maintenance commitment.

ARM resource API dates are not dependencies and are never updated.

## Prototype limitations

- Private registries and non-AVM modules are ignored.
- `.bicepparam` registry `using`, compile-time imports, extensions, digests,
  floating tags, and future module version ranges are not supported.
- Config discovery, inherited `extends` chains, and local-file traversal are
  not implemented. An encountered `extends` property is reported rather than
  silently falling back to the built-in `public` alias.
- MCR tag listings do not provide an accepted publication timestamp contract,
  so cooldown handling is disabled rather than inventing release dates.
- Hosted Dependabot requires separate service onboarding before
  `package-ecosystem: bicep` can be used in production.

## Running locally

All Ruby tests and the parser helper run in Linux containers. From a normal
terminal, including VS Code's integrated terminal, start at the repository
root.

### Live public-MCR demo

The validated Podman path uses:

- a running Podman machine with amd64 emulation;
- a cached native arm64 .NET SDK image for cross-publishing the helper;
- the prebuilt amd64 Dependabot development image with this checkout mounted.

The demo script deliberately refuses to pull these images, so it cannot
silently start a large download. Prepare the development image once:

```bash
podman machine start dependabot-dev
podman build \
  --platform linux/amd64 \
  --build-arg FROM_IMAGE=ghcr.io/dependabot/dependabot-updater-docker:latest \
  -t localhost/dependabot/dependabot-core-development-docker:latest \
  -f Dockerfile.development \
  .
```

Cache the native SDK image named by `BICEP_DOTNET_SDK_IMAGE` in
`bicep/script/demo`, then run:

```bash
podman pull --platform linux/arm64 \
  mcr.microsoft.com/dotnet/sdk@sha256:b34bf8cc85260c2a729f6ea4d49e49346bcd5160a0de27b1db0e3a32de9cd371
bicep/script/demo
```

The first run reconstructs an ignored fixture repository under `bicep/tmp`,
cross-publishes the parser as a self-contained `linux-x64` executable, shows
the original AVM tag and ARM resource API date, and invokes the registered
`bin/dry-run.rb` Bicep ecosystem against live public MCR. It verifies that the
diff changes only the exact module tag:

```diff
-module storage 'br/public:avm/res/storage/storage-account:0.18.0' = {
+module storage 'br/public:avm/res/storage/storage-account:0.33.1' = {
```

`0.33.1` is an example observed during development; the live latest version
may advance. The resource declaration
`Microsoft.Storage/storageAccounts@2023-05-01` must remain unchanged.

The script does not deploy Azure resources, require Azure credentials, write
to the fixture source, create a Dependabot pull request, or publish anything.
Reruns reuse the ignored helper and reset the task-owned demo fixture from the
checked-in source fixture. Set `CONTAINER_ENGINE` or the image environment
variables in the script if your local names differ.

For deterministic component coverage with mocked MCR responses:

```bash
bicep/script/demo --mocked-tests
```

This exercises the real parser, checker, and updater interfaces, but it is not
a live-registry demonstration.

### Packaging and type-check caveats

A fresh `dependabot-updater-bicep` image has not yet been validated with
Podman. The current Podman baseline cannot complete the shared updater-core
build because Buildah treats an ignored `COPY --parents */.bundle` no-match as
fatal.

The mounted-source demo is therefore a component and registered-runner proof,
not a packaged-image or hosted-service proof. Whole-checkout Sorbet validation
can also report duplicate RBI definitions when the mounted checkout is combined
with the prebuilt image's vendored RBIs; Bicep-specific type errors should still
be checked separately.

[core-repo]: https://github.com/dependabot/dependabot-core
