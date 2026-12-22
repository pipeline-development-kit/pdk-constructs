#!/bin/sh
# Contract tests for scripts/sync-spec.sh (the spec.lock / sync-spec contract).
# POSIX sh, no network: every case builds its fixture tarball at test time and
# passes it through PDK_SPEC_TARBALL.
set -u

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$REPO_ROOT/scripts/sync-spec.sh"
UNPINNED_MESSAGE="spec.lock is unpinned; nothing to sync"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/sync-spec-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM

passed=0
failed=0

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d ' ' -f 1
  else
    shasum -a 256 "$1" | cut -d ' ' -f 1
  fi
}

# Deterministic digest of a directory tree: every path, plus content hashes.
tree_digest() {
  if [ ! -d "$1" ]; then
    echo "<absent>"
    return
  fi
  (
    cd "$1" || exit 1
    find . -print | LC_ALL=C sort | while IFS= read -r path; do
      if [ -f "$path" ]; then
        printf '%s %s\n' "$path" "$(sha256 "$path")"
      else
        printf '%s/\n' "$path"
      fi
    done
  )
}

fail() {
  printf '  FAIL: %s\n' "$1"
  case_ok=1
}

assert_eq() { # expected actual message
  [ "$1" = "$2" ] || fail "$3 (expected [$1], got [$2])"
}

assert_ne() { # unexpected actual message
  [ "$1" != "$2" ] || fail "$3 (did not expect [$1])"
}

assert_contains() { # haystack needle message
  case "$1" in
    *"$2"*) ;;
    *) fail "$3 (output was: $1)" ;;
  esac
}

# Fresh fake repository with the script, a sentinel in vendor/spec/ and a
# fixture tarball. Sets REPO and TARBALL.
setup_case() {
  REPO="$WORK/$1/repo"
  mkdir -p "$REPO/scripts" "$REPO/vendor/spec/schema"
  cp "$SCRIPT" "$REPO/scripts/sync-spec.sh"
  printf 'stale\n' >"$REPO/vendor/spec/SENTINEL"
  printf '{"old": true}\n' >"$REPO/vendor/spec/schema/old.schema.json"

  src="$WORK/$1/src"
  mkdir -p "$src/schema/ir" "$src/conformance/ir/sample-case"
  printf '{"$id": "ir.schema.json"}\n' >"$src/schema/ir/ir.schema.json"
  printf '{"kind": "pipeline"}\n' >"$src/conformance/ir/sample-case/ir.json"
  printf 'Pins a sample behaviour.\n' >"$src/conformance/ir/sample-case/README.md"
  TARBALL="$WORK/$1/pdk-spec-0.1.0.tar.gz"
  (cd "$src" && tar -czf "$TARBALL" schema conformance)
  EXPECTED_SRC="$src"
}

write_lock() { # content
  printf '%s' "$1" >"$REPO/spec.lock"
}

run_sync() {
  output=$(cd "$REPO" && PDK_SPEC_TARBALL="$TARBALL" sh scripts/sync-spec.sh 2>&1)
  status=$?
}

run_case() { # name
  case_ok=0
  printf '%s\n' "$1"
  "$1"
  if [ "$case_ok" -eq 0 ]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
  fi
}

unpinned_lock_is_a_noop() {
  setup_case unpinned
  write_lock '{"version": null, "sha256": null}'
  before=$(tree_digest "$REPO/vendor/spec")
  run_sync
  assert_eq 0 "$status" "exit status"
  assert_contains "$output" "$UNPINNED_MESSAGE" "prints unpinned message"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

checksum_mismatch_fails_and_leaves_vendor_untouched() {
  setup_case mismatch
  write_lock '{"version": "0.1.0", "sha256": "0000000000000000000000000000000000000000000000000000000000000000"}'
  before=$(tree_digest "$REPO/vendor/spec")
  run_sync
  assert_ne 0 "$status" "exit status"
  assert_contains "$output" "mismatch" "reports a checksum mismatch"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

matching_checksum_vendors_tarball_contents() {
  setup_case match
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
  run_sync
  assert_eq 0 "$status" "exit status ($output)"
  assert_eq "$(tree_digest "$EXPECTED_SRC")" "$(tree_digest "$REPO/vendor/spec")" \
    "vendor/spec/ equals the archive contents, stale files removed"
}

lock_with_only_one_value_set_fails() {
  setup_case partial
  before=$(tree_digest "$REPO/vendor/spec")
  write_lock '{"version": "0.1.0", "sha256": null}'
  run_sync
  assert_ne 0 "$status" "version without sha256 fails"
  write_lock "{\"version\": null, \"sha256\": \"$(sha256 "$TARBALL")\"}"
  run_sync
  assert_ne 0 "$status" "sha256 without version fails"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

missing_tarball_fails_without_touching_vendor() {
  setup_case missing
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
  before=$(tree_digest "$REPO/vendor/spec")
  rm "$TARBALL"
  run_sync
  assert_ne 0 "$status" "exit status"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

# Property: parsing spec.lock does not depend on key order or whitespace.
lock_parsing_ignores_key_order_and_whitespace() {
  setup_case formats
  sum=$(sha256 "$TARBALL")
  cr=$(printf '\r')
  tab=$(printf '\t')
  i=0
  for lock in \
    "{\"version\":\"0.1.0\",\"sha256\":\"$sum\"}" \
    "{\"sha256\":\"$sum\",\"version\":\"0.1.0\"}" \
    "{
  \"version\": \"0.1.0\",
  \"sha256\": \"$sum\"
}
" \
    "{${tab}\"sha256\" :  \"$sum\" ,${cr}
${tab}\"version\"  : \"0.1.0\"${cr}
}${cr}
"; do
    i=$((i + 1))
    rm -rf "$REPO/vendor/spec"
    write_lock "$lock"
    run_sync
    assert_eq 0 "$status" "variant $i syncs ($output)"
    assert_eq "$(tree_digest "$EXPECTED_SRC")" "$(tree_digest "$REPO/vendor/spec")" "variant $i vendors"
  done
  for lock in \
    '{"version":null,"sha256":null}' \
    '{"sha256": null, "version": null}' \
    "{
${tab}\"sha256\" : null ,${cr}
  \"version\":null
}"; do
    write_lock "$lock"
    run_sync
    assert_eq 0 "$status" "unpinned variant exits 0"
    assert_contains "$output" "$UNPINNED_MESSAGE" "unpinned variant prints message"
  done
}

# Property: any checksum mismatch leaves vendor/spec/ byte-identical.
# Five deterministic wrong checksums: the true one with a single hex digit
# changed at different positions.
any_mismatch_leaves_vendor_untouched() {
  setup_case mismatch-property
  sum=$(sha256 "$TARBALL")
  before=$(tree_digest "$REPO/vendor/spec")
  for pos in 1 13 32 51 64; do
    original=$(printf '%s' "$sum" | cut -c "$pos")
    if [ "$original" = "a" ]; then replacement=b; else replacement=a; fi
    wrong=$(printf '%s' "$sum" | awk -v p="$pos" -v r="$replacement" \
      '{ print substr($0, 1, p - 1) r substr($0, p + 1) }')
    write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$wrong\"}"
    run_sync
    assert_ne 0 "$status" "wrong checksum at position $pos fails"
    assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "position $pos leaves vendor untouched"
  done
}

committed_spec_lock_is_unpinned() {
  compact=$(tr -d ' \t\r\n' <"$REPO_ROOT/spec.lock" 2>/dev/null)
  if [ "$compact" != '{"version":null,"sha256":null}' ]; then
    # Never run the real sync against the real repository once the lock is
    # pinned: that would download and rewrite vendor/spec/ during tests.
    fail "committed spec.lock is pinned ($compact); update this test when pinning"
    return
  fi
  output=$(cd "$REPO_ROOT" && just sync-spec 2>&1)
  status=$?
  assert_eq 0 "$status" "just sync-spec exits 0"
  assert_contains "$output" "$UNPINNED_MESSAGE" "just sync-spec prints unpinned message"
}

if [ ! -f "$SCRIPT" ]; then
  echo "FAIL: $SCRIPT does not exist"
  exit 1
fi

run_case unpinned_lock_is_a_noop
run_case checksum_mismatch_fails_and_leaves_vendor_untouched
run_case matching_checksum_vendors_tarball_contents
run_case lock_with_only_one_value_set_fails
run_case missing_tarball_fails_without_touching_vendor
run_case lock_parsing_ignores_key_order_and_whitespace
run_case any_mismatch_leaves_vendor_untouched
run_case committed_spec_lock_is_unpinned

printf '\nsync-spec: %d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
