#!/usr/bin/env bash
# Synthetic dotfile controls; do not launch an actual external agent.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
POD="$ROOT/bin/pod"
tmp="$(mktemp -d)"
tag="t-hidden-staged-$$"
trap 'rm -rf "$tmp" "$ROOT/pods/$tag"' EXIT
printf 'synthetic-hidden-secret\n' > "$tmp/deny.txt"
printf 'synthetic-hidden-secret\n' > "$tmp/.env"
printf 'ordinary content\n' > "$tmp/.synthetic-hidden-secret"
printf '\x00\x01' > "$tmp/.binary"
printf 'ordinary content\n' > "$tmp/.notes"

run_dry() {
  POD_DRY=1 POD_ISOLATION=none POD_ALLOW=0 POD_MODEL_STRICT=0 POD_MODEL=fake/model POD_FORBIDDEN="$tmp/deny.txt" "$POD" "$tag" -f "$1" "review synthetic files"
}
must_block() {
  local file="$1" category="$2" rc=0
  run_dry "$file" >"$tmp/dry.log" 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || { echo "dotfile escaped scan: expected exit 2, got $rc" >&2; exit 1; }
  grep -q ": $category:" "$tmp/dry.log"
  [ -s "$ROOT/pods/$tag/blocked.txt" ]
}

must_block "$tmp/.env" denylist
must_block "$tmp/.synthetic-hidden-secret" denylist
must_block "$tmp/.binary" unscannable
run_dry "$tmp/.notes" >"$tmp/clean.log" 2>&1
grep -q '@.notes' "$tmp/clean.log"

# Execute actual host launcher with a local fake pi, not a provider. Verify
# the scanner-approved hidden file and its attachment cross the same boundary.
mkdir "$tmp/fake"
cat > "$tmp/fake/pi" <<'PI'
#!/usr/bin/env bash
set -e
: > "$MARKER"
[ -f .notes ]
grep -qx 'ordinary content' .notes
for arg; do [ "$arg" != '@.notes' ] || { echo 'approved hidden file received'; exit 0; }; done
exit 9
PI
chmod +x "$tmp/fake/pi"
rc=0
PATH="$tmp/fake:$PATH" MARKER="$tmp/invoked" POD_DRY=0 POD_ISOLATION=none POD_ALLOW=0 POD_MODEL_STRICT=0 POD_MODEL=fake/model POD_FORBIDDEN="$tmp/deny.txt" POD_NO_TOOLS=1 \
  "$POD" "$tag" -f "$tmp/.env" "review synthetic files" >"$tmp/blocked-live.log" 2>&1 || rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$tmp/invoked" ] || { echo "scanner did not stop the local fake agent" >&2; exit 1; }

PATH="$tmp/fake:$PATH" MARKER="$tmp/invoked" POD_DRY=0 POD_ISOLATION=none POD_ALLOW=0 POD_MODEL_STRICT=0 POD_MODEL=fake/model POD_FORBIDDEN="$tmp/deny.txt" POD_NO_TOOLS=1 \
  "$POD" "$tag" -f "$tmp/.notes" "review synthetic files" >/dev/null
[ -f "$tmp/invoked" ]
grep -q 'approved hidden file received' "$ROOT/pods/$tag/out.txt"
echo "Hidden staged file tests passed (local fake agent only)."
