# pdk-constructs task runner. `just ci` runs exactly what CI runs, in order.

set shell := ["sh", "-eu", "-c"]

# List the recipes.
default:
    @just --list

# Check toolchains (Node 22 LTS for jsii, Bun) and install pinned dependencies.
bootstrap:
    node --version
    bun --version
    bun install --frozen-lockfile

# Install the pinned dependencies from bun.lock.
install:
    bun install --frozen-lockfile

# Compile with jsii; any compiler warning fails the build.
build:
    node node_modules/.bin/jsii --fail-on-warnings

# Run the unit, snapshot, property and contract tests.
test:
    bun test
    sh tests/sync-spec.test.sh

# Run every test with the coverage gate (no affected-only filter exists yet).
# CI=true makes bun fail on missing snapshots instead of writing them.
test-all:
    CI=true bun test --coverage
    sh tests/sync-spec.test.sh

# Re-record snapshots and print the diff. Never run in CI.
golden:
    status=0; bun test --update-snapshots || status=$?; git --no-pager diff -- tests/__snapshots__; git status --short -- tests/__snapshots__; exit "$status"

# Parity suite and act smoke tests.
e2e:
    @echo "e2e: nothing to do yet; the cross-language parity suite arrives in WP-20."

# Mutation testing.
mutants:
    @echo "mutants: nothing to do yet; cargo-mutants targets the Rust crates in pdk-cli and pdk-synth-github, not this repository."

# eslint with TypeScript rules, then the type check of src/ and tests/
# (clippy and rustfmt do not apply: no Rust here).
lint:
    node node_modules/.bin/eslint --max-warnings=0 src tests
    node node_modules/typescript/bin/tsc --noEmit -p tsconfig.dev.json

# Vendor the pdk-spec release pinned in spec.lock into vendor/spec/.
sync-spec:
    sh scripts/sync-spec.sh

# Exactly what CI runs, in the same order.
ci: install lint build test-all
