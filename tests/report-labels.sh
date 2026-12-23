#!/usr/bin/env bash
# Native synthetic regressions for paste-safe diagnostics (never launch an agent).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCAN="$ROOT/bin/pod-scan"
STAGE="$ROOT/bin/pod-stage-repo"
POD="$ROOT/bin/pod"
tmp="$(mktemp -d)"
token="synthetic-case-omega"
podname="$token-report-test-$$"
trap 'rm -rf "$tmp" "$ROOT/pods/$podname"' EXIT
printf '%s\n' "$token" > "$tmp/deny.txt"
printf '%s\n' "$token" > "$tmp/$token.txt"
printf '%s\n' "$token" > "$tmp/notes.txt"
printf 'Phone: (415) 555-0132\n' > "$tmp/$token-phone.txt"

blocked() {
  local log="$1"; shift
  local rc=0
  "$@" >"$log" 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || { echo "expected exit 2, got $rc" >&2; exit 1; }
}
no_raw_label() {
  if grep -qF "$token" "$1"; then
    echo "raw synthetic label escaped masking in report" >&2
    exit 1
  fi
}

blocked "$tmp/scanner.log" "$SCAN" --denylist "$tmp/deny.txt" "$tmp/$token.txt"
no_raw_label "$tmp/scanner.log"
grep -q 'filename).*denylist:' "$tmp/scanner.log"

blocked "$tmp/clean-name.log" "$SCAN" --denylist "$tmp/deny.txt" "$tmp/notes.txt"
grep -q '^notes.txt:1: denylist:' "$tmp/clean-name.log"

blocked "$tmp/allowed-label.log" "$SCAN" --denylist "$tmp/deny.txt" --allow denylist "$tmp/$token-phone.txt"
no_raw_label "$tmp/allowed-label.log"
grep -q ': pii.phone:' "$tmp/allowed-label.log"

blocked "$tmp/text-label.log" "$SCAN" --denylist "$tmp/deny.txt" --text "$token" "$token"
no_raw_label "$tmp/text-label.log"

blocked "$tmp/stage.log" "$STAGE" --out "$tmp/review" --forbidden "$tmp/deny.txt" "$tmp/notes.txt" "$tmp/$token.txt"
no_raw_label "$tmp/review/FINDINGS.txt"
grep -qF "$token.txt" "$tmp/review/MANIFEST.tsv" # local mapping remains available
grep -q '^# staged file 2' "$tmp/review/FINDINGS.txt"

blocked "$tmp/pod.log" env POD_DRY=1 POD_MODEL=fake/model POD_FORBIDDEN="$tmp/deny.txt" "$POD" "$podname" -f "$tmp/$token.txt" "Synthetic review"
no_raw_label "$ROOT/pods/$podname/blocked.txt"
no_raw_label "$ROOT/pods/$podname/scan.log"
echo "Paste-safe report labels passed (synthetic only)."
