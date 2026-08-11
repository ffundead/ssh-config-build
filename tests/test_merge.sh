#!/usr/bin/env bash
# Exercises bin/ssh-config-build against temporary manifests.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/bin/ssh-config-build"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/sshcfg-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0

ok() {
  pass=$((pass + 1))
  printf 'ok   %s\n' "$1"
}

no() {
  fail=$((fail + 1))
  printf 'FAIL %s\n' "$1"
}

expect_contains() {
  local label="$1" haystack="$2" needle="$3"
  if [[ $haystack == *"$needle"* ]]; then
    ok "$label"
  else
    no "$label"
  fi
}

expect_status() {
  local label="$1" want="$2" got="$3"
  if [[ $want == "$got" ]]; then
    ok "$label"
  else
    no "$label (want $want, got $got)"
  fi
}

write_manifest() {
  local dest="$1" order="$2"
  {
    printf '{ "order": [%s], "fragments": [\n' "$order"
    printf '  { "name": "base", "path": "fragments/10-base.conf" },\n'
    printf '  { "name": "work", "path": "fragments/20-work.conf" }\n'
    printf '] }\n'
  } >"$dest"
}

list_out="$("$BUILD" --list 2>/dev/null)"
first_line="$(printf '%s\n' "$list_out" | head -n 1)"
expect_contains "list starts with the base fragment" "$first_line" "fragments/10-base.conf"

merged="$("$BUILD" 2>/dev/null)"
bastion_count="$(printf '%s\n' "$merged" | grep -c '^Host bastion$')"
expect_status "bastion block emitted once" "1" "$bastion_count"
expect_contains "first fragment owns bastion" "$merged" "HostName bastion.internal"

warn="$("$BUILD" 2>&1 >/dev/null)"
expect_contains "duplicate skip is reported" "$warn" "duplicate host block skipped"

write_manifest "$WORK/reversed.json" '"work", "base"'
reversed="$("$BUILD" --manifest "$WORK/reversed.json" 2>/dev/null)"
expect_contains "reversed order changes the winner" "$reversed" "HostName bastion.work"

write_manifest "$WORK/ghost.json" '"base", "ghost"'
"$BUILD" --manifest "$WORK/ghost.json" >/dev/null 2>&1
expect_status "unknown fragment exits 2" "2" "$?"

"$BUILD" --manifest "$WORK/missing.json" >/dev/null 2>&1
expect_status "missing manifest exits 2" "2" "$?"

check_out="$("$BUILD" --check 2>/dev/null)"
expect_status "check exits 0" "0" "$?"
expect_contains "check reports fragment count" "$check_out" "manifest ok: 2 fragment(s)"

"$BUILD" --strict >/dev/null 2>&1
expect_status "strict exits 3 on duplicate" "3" "$?"

"$BUILD" --out "$WORK/out.conf" >/dev/null 2>&1
if [[ -s "$WORK/out.conf" ]]; then
  ok "out file is written"
else
  no "out file is written"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
if (( fail > 0 )); then
  exit 1
fi
