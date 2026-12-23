#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
first=""
cleanup() {
  [ -z "$first" ] || { touch "$d/go"; wait "$first" || true; }
  rm -rf "$d" pods/t-same-race pods/t-same-race-other
}
trap cleanup EXIT
printf 'synthetic-forbidden-token\n' > "$d/deny"
printf 'SYNTHETIC_FIRST\n' > "$d/first"
printf 'SYNTHETIC_SECOND\n' > "$d/second"
mkdir "$d/fake"
real_shasum=$(command -v shasum)
export REAL_SHASUM="$real_shasum"
cat > "$d/fake/shasum" <<'SH'
#!/usr/bin/env bash
if [ "${PAUSE_POD:-0}" = 1 ]; then
  : > "$PAUSE_DIR/ready"
  while [ ! -f "$PAUSE_DIR/go" ]; do sleep 0.02; done
fi
exec "$REAL_SHASUM" "$@"
SH
cat > "$d/fake/pi" <<'SH'
#!/usr/bin/env bash
# Local synthetic stand-in, never contacts a provider.
cat -- first second 2>/dev/null || true
SH
chmod +x "$d/fake/"*
unset POD_DRY POD_ALLOW POD_MODEL_STRICT POD_NO_DENYLIST
export PATH="$d/fake:$PATH" POD_FORBIDDEN="$d/deny" POD_MODEL=fake/model POD_TIMEOUT=5 POD_ISOLATION=none POD_AGENT_DIR="$d/agent"
PAUSE_POD=1 PAUSE_DIR="$d" bin/pod t-same-race -f "$d/first" q > "$d/first.log" 2>&1 &
first=$!
for _ in $(seq 1 100); do [ -e "$d/ready" ] && break; sleep 0.02; done
[ -e "$d/ready" ] || { echo "first launcher did not reach post-scan barrier"; exit 1; }
if POD_DRY=1 bin/pod t-same-race -f "$d/second" q > "$d/second.log" 2>&1; then
  echo "concurrent same-tag launch accepted"; exit 1
fi
grep -q 'already active' "$d/second.log"
# Unrelated lane can still launch while this tag is locked.
POD_DRY=1 bin/pod t-same-race-other -f "$d/second" q >/dev/null
touch "$d/go"
wait "$first"; first=""
grep -Fxq SYNTHETIC_FIRST pods/t-same-race/out.txt
! grep -q SYNTHETIC_SECOND pods/t-same-race/out.txt
# A normal exit releases the lock for a subsequent dry launch.
POD_DRY=1 bin/pod t-same-race -f "$d/second" q >/dev/null
# A blocked scan also releases the lock.
printf 'synthetic-forbidden-token\n' > "$d/blocked"
if POD_DRY=1 bin/pod t-same-race -f "$d/blocked" q >/dev/null 2>&1; then exit 1; fi
POD_DRY=1 bin/pod t-same-race -f "$d/first" q >/dev/null
echo "same-tag pod isolation tests passed"
