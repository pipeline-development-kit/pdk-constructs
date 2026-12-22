#!/bin/sh
# Contract tests for scripts/sync-spec.sh (the spec.lock / sync-spec contract),
# plus the cross-check that `just test-all` runs the bun suite.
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

# Expected stderr messages of the canonical ADR 015 script (a byte-identical
# copy of pdk-cli's scripts/sync-spec.sh).
MSG_MISMATCH="sync-spec: checksum mismatch for pdk-spec 0.1.0: spec.lock expects "
MSG_PARTIAL_VERSION='sync-spec: spec.lock: "sha256" must be 64 lowercase hex characters when pinned (got: null)'
MSG_PARTIAL_SHA='sync-spec: spec.lock: "version" must be a semver string when pinned (got: null)'
MSG_MISSING_TARBALL="sync-spec: PDK_SPEC_TARBALL does not exist: "
MSG_BAD_VERSION='sync-spec: spec.lock: "version" must be a semver string when pinned (got: '
MSG_BAD_SHA='sync-spec: spec.lock: "sha256" must be 64 lowercase hex characters when pinned (got: '
MSG_NO_SCHEMA="sync-spec: archive must contain schema/ and conformance/ at its root"
MSG_NO_CONFORMANCE="sync-spec: archive must contain schema/ and conformance/ at its root"
MSG_DOWNLOAD_FAILED="sync-spec: download failed: https://github.com/pipeline-development-kit/pdk-spec/releases/download/v0.1.0/pdk-spec-0.1.0.tar.gz"

# SHA-256 of the canonical script: pdk-cli commit 6729eda, scripts/sync-spec.sh.
# Change the script in pdk-cli first, then copy it here and update this value.
CANONICAL_SCRIPT_SHA256="0b85078b6df51e6d9217218825893426880502be9e19e851c16bd6898b8a6699"

# Fake curl on PATH for every run: records its arguments and fails, so no
# case can reach the network and every case can assert whether curl ran.
FAKEBIN="$WORK/fakebin"
CURL_LOG="$WORK/curl.log"
mkdir -p "$FAKEBIN"
cat >"$FAKEBIN/curl" <<'FAKE'
#!/bin/sh
printf '%s\n' "$*" >>"$CURL_LOG"
exit 22
FAKE
chmod +x "$FAKEBIN/curl"
export CURL_LOG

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

assert_stderr() { # expected-message
  if [ -z "$1" ]; then
    fail "expected stderr message not filled in yet (stderr was: $errors)"
  else
    assert_contains "$errors" "$1" "stderr names the failure"
  fi
}

assert_contains() { # haystack needle message
  case "$1" in
    *"$2"*) ;;
    *) fail "$3 (output was: $1)" ;;
  esac
}

# Fresh fake repository with the script, a sentinel in vendor/spec/ and a
# fixture tarball. Sets REPO and TARBALL. An optional second argument lists
# the top-level directories to archive (default: schema conformance).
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
  # shellcheck disable=SC2086 # the directory list is split on purpose
  (cd "$src" && tar -czf "$TARBALL" ${2:-schema conformance})
  EXPECTED_SRC="$src"
}

write_lock() { # content
  printf '%s' "$1" >"$REPO/spec.lock"
}

# Runs the script with the fixture tarball. Sets status, output (stdout)
# and errors (stderr).
run_sync() {
  output=$(cd "$REPO" && PATH="$FAKEBIN:$PATH" PDK_SPEC_TARBALL="$TARBALL" \
    sh scripts/sync-spec.sh 2>"$WORK/stderr")
  status=$?
  errors=$(cat "$WORK/stderr")
}

# Same, but with PDK_SPEC_TARBALL unset so the script downloads (via the
# fake curl).
run_sync_download() {
  output=$(cd "$REPO" && unset PDK_SPEC_TARBALL && PATH="$FAKEBIN:$PATH" \
    sh scripts/sync-spec.sh 2>"$WORK/stderr")
  status=$?
  errors=$(cat "$WORK/stderr")
}

run_case() { # name
  case_ok=0
  CURL_EXPECTED=0
  : >"$CURL_LOG"
  printf '%s\n' "$1"
  "$1"
  if [ "$CURL_EXPECTED" -eq 0 ] && [ -s "$CURL_LOG" ]; then
    fail "curl was called: $(cat "$CURL_LOG")"
  fi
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
  assert_stderr "$MSG_MISMATCH"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

matching_checksum_vendors_tarball_contents() {
  setup_case match
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
  run_sync
  assert_eq 0 "$status" "exit status ($errors)"
  assert_eq "$(tree_digest "$EXPECTED_SRC")" "$(tree_digest "$REPO/vendor/spec")" \
    "vendor/spec/ equals the archive contents, stale files removed"
}

lock_with_only_one_value_set_fails() {
  setup_case partial
  before=$(tree_digest "$REPO/vendor/spec")
  write_lock '{"version": "0.1.0", "sha256": null}'
  run_sync
  assert_ne 0 "$status" "version without sha256 fails"
  assert_stderr "$MSG_PARTIAL_VERSION"
  write_lock "{\"version\": null, \"sha256\": \"$(sha256 "$TARBALL")\"}"
  run_sync
  assert_ne 0 "$status" "sha256 without version fails"
  assert_stderr "$MSG_PARTIAL_SHA"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

missing_tarball_fails_without_touching_vendor() {
  setup_case missing
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
  before=$(tree_digest "$REPO/vendor/spec")
  rm "$TARBALL"
  run_sync
  assert_ne 0 "$status" "exit status"
  assert_stderr "$MSG_MISSING_TARBALL"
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
    assert_eq 0 "$status" "variant $i syncs ($errors)"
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

malformed_version_fails_without_touching_vendor() {
  setup_case bad-version
  before=$(tree_digest "$REPO/vendor/spec")
  for version in "1.0" "v0.1.0" "0.1.0.1" "latest"; do
    write_lock "{\"version\": \"$version\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
    run_sync
    assert_ne 0 "$status" "version $version fails"
    assert_stderr "$MSG_BAD_VERSION"
  done
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

wrong_length_sha_fails_without_touching_vendor() {
  setup_case short-sha
  sum=$(sha256 "$TARBALL")
  before=$(tree_digest "$REPO/vendor/spec")
  for wrong in "$(printf '%s' "$sum" | cut -c 1-63)" "${sum}0" ""; do
    write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$wrong\"}"
    run_sync
    assert_ne 0 "$status" "sha256 of length ${#wrong} fails"
    assert_stderr "$MSG_BAD_SHA"
  done
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

uppercase_sha_fails_without_touching_vendor() {
  setup_case upper-sha
  upper=$(sha256 "$TARBALL" | tr 'a-f' 'A-F')
  before=$(tree_digest "$REPO/vendor/spec")
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$upper\"}"
  run_sync
  assert_ne 0 "$status" "uppercase sha256 fails"
  assert_stderr "$MSG_BAD_SHA"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

archive_without_schema_fails_without_touching_vendor() {
  setup_case no-schema conformance
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
  before=$(tree_digest "$REPO/vendor/spec")
  run_sync
  assert_ne 0 "$status" "exit status"
  assert_stderr "$MSG_NO_SCHEMA"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

archive_without_conformance_fails_without_touching_vendor() {
  setup_case no-conformance schema
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
  before=$(tree_digest "$REPO/vendor/spec")
  run_sync
  assert_ne 0 "$status" "exit status"
  assert_stderr "$MSG_NO_CONFORMANCE"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

download_failure_requests_release_asset_and_leaves_vendor_untouched() {
  CURL_EXPECTED=1
  setup_case download
  write_lock "{\"version\": \"0.1.0\", \"sha256\": \"$(sha256 "$TARBALL")\"}"
  before=$(tree_digest "$REPO/vendor/spec")
  run_sync_download
  assert_ne 0 "$status" "exit status"
  assert_stderr "$MSG_DOWNLOAD_FAILED"
  assert_eq 1 "$(wc -l <"$CURL_LOG" | tr -d ' ')" "curl called once"
  assert_contains "$(cat "$CURL_LOG")" \
    "https://github.com/pipeline-development-kit/pdk-spec/releases/download/v0.1.0/pdk-spec-0.1.0.tar.gz" \
    "curl fetches the release asset"
  assert_eq "$before" "$(tree_digest "$REPO/vendor/spec")" "vendor/spec/ untouched"
}

script_is_the_canonical_adr_015_copy() {
  assert_eq "$CANONICAL_SCRIPT_SHA256" "$(sha256 "$SCRIPT")" \
    "scripts/sync-spec.sh is byte-identical to pdk-cli's canonical copy"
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

# Cross-check: the bun suite (tests/just-gates.test.ts) pins every test-all
# line, including the one that runs this shell suite, but it cannot guard the
# line that runs bun itself: `|| true`, a `-` prefix or deleting that line
# silences the bun suite and its guard together. So this suite, run from a
# different test-all line, asserts that test-all runs the bun suite exactly.
test_all_runs_the_bun_suite() {
  bun_line="CI=true bun test --coverage"
  dump=$(cd "$REPO_ROOT" && just --dump --dump-format json) || {
    fail "just --dump failed"
    return
  }
  lines=$(printf '%s' "$dump" | node -e '
    let text = "";
    process.stdin.on("data", (chunk) => (text += chunk));
    process.stdin.on("end", () => {
      const recipe = JSON.parse(text).recipes["test-all"];
      for (const line of recipe ? recipe.body : []) {
        console.log(line.map((part) => (typeof part === "string" ? part : "{{interpolation}}")).join(""));
      }
    });
  ') || {
    fail "could not read test-all from just --dump"
    return
  }
  count=$(printf '%s\n' "$lines" | grep -cxF -- "$bun_line")
  assert_eq 1 "$count" "test-all runs exactly '$bun_line' once (body: $lines)"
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
run_case malformed_version_fails_without_touching_vendor
run_case wrong_length_sha_fails_without_touching_vendor
run_case uppercase_sha_fails_without_touching_vendor
run_case archive_without_schema_fails_without_touching_vendor
run_case archive_without_conformance_fails_without_touching_vendor
run_case download_failure_requests_release_asset_and_leaves_vendor_untouched
run_case script_is_the_canonical_adr_015_copy
run_case committed_spec_lock_is_unpinned
run_case test_all_runs_the_bun_suite

printf '\nsync-spec: %d passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
