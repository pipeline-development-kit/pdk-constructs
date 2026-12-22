# pdk-constructs

The construct library teams import to write pipelines, published as **`pipeline-dev-kit`** on npm, PyPI, Maven (`dev.joss:pipeline-dev-kit`), NuGet and Go. One jsii package with submodules: core, github, jenkins, patterns. Also holds the cross-language parity suite.

This is not the CLI; the `pdk` command-line tool is built in [`pdk-cli`](https://github.com/pipeline-development-kit/pdk-cli).

> Status: not started. Implementation follows the [pdk specification](https://github.com/pipeline-development-kit/pdk-spec/blob/main/docs/spec.md).

Part of the [pipeline-development-kit](https://github.com/pipeline-development-kit) project. The specification, architecture decisions and shared schemas live in [`pdk-spec`](https://github.com/pipeline-development-kit/pdk-spec).

## Work packages owned here

06, 11 (tokens), 20, 25

## Relevant spec sections

- Spec: construct library (jsii)
- Standard pipelines

## Toolchain

TypeScript with jsii, Bun for installs, scripts and `bun test`; Node 22 LTS must also be installed for jsii (ADR 012). jsii-pacmak runs in the jsii superchain container in CI.

## Development

Install Node 22 LTS (see `.node-version`), Bun (version in `package.json` `packageManager`) and `just`, then:

```sh
just bootstrap   # check toolchains, install pinned dependencies
just test        # bun test plus the sync-spec contract tests
just lint        # eslint with TypeScript rules, then tsc --noEmit on src/ and tests/
just ci          # exactly what CI runs
just sync-spec   # vendor the pdk-spec release pinned in spec.lock into vendor/spec/
```

`scripts/sync-spec.sh` is a byte-identical copy of pdk-cli's (pdk-spec ADR 015, pinned by its SHA-256 in `tests/sync-spec.test.sh`); change it there first.

Builds currently run on the host toolchain (Node 22 and Bun). Building inside the `jsii/superchain` container, together with jsii-pacmak for the other languages, is deferred to WP-20.

Supported `pdk-spec` versions: none pinned yet (`spec.lock` is unpinned until pdk-spec v0.1.0 is tagged).

## Licence

Apache-2.0; see [LICENSE](LICENSE).
