#!/bin/sh
# Vendor the pdk-spec release pinned in spec.lock into vendor/spec/.
#
# spec.lock is JSON: {"version": "<semver>", "sha256": "<hex>"}; both null
# means unpinned. Releases are git tags v<version> of
# pipeline-development-kit/pdk-spec with the asset pdk-spec-<version>.tar.gz,
# holding schema/ and conformance/ at the archive root.
#
# PDK_SPEC_TARBALL, if set, is a local tarball used instead of downloading
# (tests use it; tests never touch the network). On a checksum mismatch, or
# any other failure, vendor/spec/ is left untouched.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LOCK="$ROOT/spec.lock"
VENDOR="$ROOT/vendor"
DEST="$VENDOR/spec"
REPO_URL="https://github.com/pipeline-development-kit/pdk-spec"

die() {
  printf 'sync-spec: %s\n' "$1" >&2
  exit 1
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d ' ' -f 1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d ' ' -f 1
  else
    die "neither sha256sum nor shasum is installed"
  fi
}

# Print the raw JSON value (null or "string") of a top-level key in the
# whitespace-free lock text, or nothing if the key is absent.
lock_value() {
  printf '%s' "$compact" | sed -n -E "s/.*[{,]\"$1\":(null|\"[^\"]*\")[,}].*/\\1/p"
}

[ -f "$LOCK" ] || die "spec.lock not found at $LOCK"
compact=$(tr -d ' \t\r\n' <"$LOCK")

version=$(lock_value version)
sha256=$(lock_value sha256)
[ -n "$version" ] || die "spec.lock has no \"version\" key"
[ -n "$sha256" ] || die "spec.lock has no \"sha256\" key"

if [ "$version" = null ] && [ "$sha256" = null ]; then
  echo "spec.lock is unpinned; nothing to sync"
  exit 0
fi
[ "$version" != null ] || die "spec.lock pins a sha256 but no version"
[ "$sha256" != null ] || die "spec.lock pins a version but no sha256"

version=$(printf '%s' "$version" | tr -d '"')
sha256=$(printf '%s' "$sha256" | tr -d '"' | tr 'A-F' 'a-f')
printf '%s' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$' ||
  die "spec.lock version is not semver: $version"
printf '%s' "$sha256" | grep -Eq '^[0-9a-f]{64}$' ||
  die "spec.lock sha256 is not 64 hex digits: $sha256"

work=$(mktemp -d "${TMPDIR:-/tmp}/sync-spec.XXXXXX")
staging=""
cleanup() {
  rm -rf "$work"
  if [ -n "$staging" ]; then rm -rf "$staging"; fi
}
trap cleanup EXIT HUP INT TERM

if [ -n "${PDK_SPEC_TARBALL:-}" ]; then
  [ -f "$PDK_SPEC_TARBALL" ] || die "PDK_SPEC_TARBALL does not exist: $PDK_SPEC_TARBALL"
  tarball="$PDK_SPEC_TARBALL"
else
  tarball="$work/pdk-spec-$version.tar.gz"
  url="$REPO_URL/releases/download/v$version/pdk-spec-$version.tar.gz"
  echo "sync-spec: downloading $url"
  curl -fsSL --retry 3 -o "$tarball" "$url" || die "download failed: $url"
fi

actual=$(sha256_of "$tarball")
if [ "$actual" != "$sha256" ]; then
  die "checksum mismatch for pdk-spec $version: spec.lock has $sha256, tarball is $actual; vendor/spec/ left untouched"
fi

extracted="$work/extracted"
mkdir "$extracted"
tar -xzf "$tarball" -C "$extracted" || die "could not extract $tarball"
[ -d "$extracted/schema" ] || die "archive has no schema/ at its root"
[ -d "$extracted/conformance" ] || die "archive has no conformance/ at its root"

# Stage inside vendor/ so the final swap is a rename on one filesystem.
mkdir -p "$VENDOR"
staging=$(mktemp -d "$VENDOR/.spec-staging.XXXXXX")
chmod 755 "$staging" # mktemp -d creates it 0700
cp -R "$extracted/." "$staging/"
rm -rf "$DEST"
mv "$staging" "$DEST"
staging=""
echo "sync-spec: vendored pdk-spec $version into vendor/spec/"
