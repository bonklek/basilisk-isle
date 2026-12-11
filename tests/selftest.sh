#!/usr/bin/env bash
# selftest: the pod leak scanner must BLOCK a fixture holding denylist
# tokens and PASS a clean one (dry runs, no agent launches).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp=$(mktemp -d)
printf 'Quarterly report for secret-project-name (ref codeword1).\n' > "$tmp/dirty.txt"
printf 'Quarterly report for the warehouse expansion (ref 42).\n' > "$tmp/clean.txt"
fail=0
tokens="$ROOT/share/forbidden.txt.example"
if POD_FORBIDDEN="$tokens" POD_DRY=1 "$ROOT/bin/pod" t-dirty --model test/model -f "$tmp/dirty.txt" "q" 2>/dev/null; then
  echo "FAIL: dirty fixture passed the leak check"; fail=1; else echo "ok: dirty blocked"; fi
if ! POD_FORBIDDEN="$tokens" POD_DRY=1 "$ROOT/bin/pod" t-clean --model test/model -f "$tmp/clean.txt" "q" >/dev/null 2>&1; then
  echo "FAIL: clean fixture was blocked"; fail=1; else echo "ok: clean passed"; fi
rm -rf "$tmp" "$ROOT/pods/t-dirty" "$ROOT/pods/t-clean"
[ $fail -eq 0 ] && echo "SELFTEST PASS" || { echo "SELFTEST FAIL"; exit 1; }
