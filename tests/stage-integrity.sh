#!/usr/bin/env bash
# Regression for review-copy namespace and output integrity. Synthetic only.
set -eu
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE="$ROOT/bin/pod-stage-repo"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/src"
printf 'synthetic forbidden marker\n' > "$tmp/deny"
printf 'clean source\n' > "$tmp/src/normal.txt"
printf 'clean source\n' > "$tmp/src/MANIFEST.tsv"
printf 'clean source\n' > "$tmp/src/findings.txt"
printf 'clean source\n' > "$tmp/src/NORMAL.TXT"
printf 'clean source\n' > "$tmp/src/"$'bad\tname'
printf 'clean source\n' > "$tmp/src/"$'bad\n'
pass=0; fail=0
check_reject() {
  local label="$1" out="$2"; shift 2
  local rc=0
  "$STAGE" --out "$out" --forbidden "$tmp/deny" "$@" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -eq 64 ]; then pass=$((pass+1)); else echo "FAIL: $label (exit $rc)"; fail=$((fail+1)); fi
}
check_reject "reserved manifest" "$tmp/reserved1" "$tmp/src/normal.txt" "$tmp/src/MANIFEST.tsv"
check_reject "case-insensitive reserved findings" "$tmp/reserved2" "$tmp/src/findings.txt"
check_reject "case-insensitive collision" "$tmp/duplicate" "$tmp/src/normal.txt" "$tmp/src/NORMAL.TXT"
check_reject "tab delimiter" "$tmp/tab" "$tmp/src/"$'bad\tname'
check_reject "newline delimiter" "$tmp/newline" "$tmp/src/"$'bad\n'
if [ ! -e "$tmp/tab" ] && [ ! -e "$tmp/newline" ] && [ ! -e "$tmp/reserved1" ] && [ ! -e "$tmp/reserved2" ] && [ ! -e "$tmp/duplicate" ]; then pass=$((pass+1)); else echo "FAIL: rejected source namespace left an output copy"; fail=$((fail+1)); fi
mkdir "$tmp/existing"
printf 'original canary\n' > "$tmp/target"
ln -s "$tmp/target" "$tmp/existing/MANIFEST.tsv"
printf 'old staged file\n' > "$tmp/existing/old.txt"
check_reject "existing output directory" "$tmp/existing" "$tmp/src/normal.txt"
if [ "$(cat "$tmp/target")" = "original canary" ] && [ ! -e "$tmp/existing/normal.txt" ] && [ "$(cat "$tmp/existing/old.txt")" = "old staged file" ]; then pass=$((pass+1)); else echo "FAIL: existing output changed"; fail=$((fail+1)); fi
"$STAGE" --out "$tmp/new/actual" --forbidden "$tmp/deny" "$tmp/src/normal.txt" >/dev/null
expected="$(shasum -a 256 "$tmp/src/normal.txt" | cut -d' ' -f1)"
if [ "$(awk -F '\t' 'NR==2 {print $3}' "$tmp/new/actual/MANIFEST.tsv")" = "$expected" ] && cmp -s "$tmp/src/normal.txt" "$tmp/new/actual/normal.txt"; then pass=$((pass+1)); else echo "FAIL: valid fresh review copy mismatch"; fail=$((fail+1)); fi
echo "stage-integrity: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
