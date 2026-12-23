#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf "$d" pods/t-fleet-preflight-first pods/t-fleet-preflight-good' EXIT
printf 'synthetic-forbidden-token\n' > "$d/deny"
printf 'x=1\n' > "$d/frag"
export POD_DRY=1 POD_FORBIDDEN="$d/deny"
printf 't-fleet-preflight-first\tfake:low\t%s/frag\tq\nt-fleet-preflight-bad\tfake:low\t%s/missing\tq\n' "$d" "$d" > "$d/spec"
if bash bin/fleet "$d/spec"; then echo "invalid spec accepted"; exit 1; fi
[ ! -e "$d/podlog_t-fleet-preflight-first" ] || { echo "invalid fleet dispatched first lane"; exit 1; }
printf 'same\tfake:low\t%s/frag\tq\nsame\tfake:low\t%s/frag\tq\n' "$d" "$d" > "$d/duplicates"
if bash bin/fleet -D "$d/duplicates"; then echo "duplicate tag accepted"; exit 1; fi
printf 't-fleet-preflight-first\tfake:low\t%s/frag\tq\nt-fleet-preflight-bad\tfake:low\t%s/frag\t@unscanned\n' "$d" "$d" > "$d/invalid-question"
if bash bin/fleet "$d/invalid-question"; then echo "invalid question accepted"; exit 1; fi
[ ! -e "$d/podlog_t-fleet-preflight-first" ] || { echo "invalid question dispatched first lane"; exit 1; }
printf 't-fleet-preflight-bad\t\t%s/frag\tq\n' "$d" > "$d/empty-field"
if bash bin/fleet -D "$d/empty-field"; then echo "empty model accepted"; exit 1; fi
printf 't-fleet-preflight-good\tfake:low\t%s/frag\tq' "$d" > "$d/good"
if bash bin/fleet -D -c "$d/missing-contract" "$d/good"; then echo "missing preamble accepted"; exit 1; fi
bash bin/fleet "$d/good"
[ -s "$d/podlog_t-fleet-preflight-good" ] || { echo "valid unterminated spec did not dispatch"; exit 1; }
echo "fleet preflight tests passed"
