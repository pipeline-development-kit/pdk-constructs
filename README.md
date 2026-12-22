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

## Licence

Apache-2.0. The `LICENSE` file is added in work package 01.
