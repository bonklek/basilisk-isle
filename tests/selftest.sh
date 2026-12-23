#!/usr/bin/env bash
# selftest: the pod wall must stop every kind of leak we know about.
#   1. bin/pod-scan reports the right category for each synthetic leak in
#      tests/fixtures/leaks.tsv and passes the clean fixtures;
#   2. denylist tokens are caught through case, Unicode, zero-width,
#      punctuation and line-break obfuscation, and in filenames, the
#      question and the system prompt;
#   3. bin/pod fails closed (missing denylist, binary files, bad names,
#      basename collisions, write tools) and logs overrides;
#   4. end to end: a pod run against a local capture server (no network)
#      sends no tools, no context files, no skills and no local paths;
#   5. container mode ships one provider's access token only, mounts no
#      host path, leaks nothing, and can reach only allowlisted hosts
#      through the egress proxy (skipped without Docker);
#   6. bin/pod-stage-repo writes a review copy with a MANIFEST and
#      paste-safe per-file masked findings, and fails closed on
#      basename collisions;
#   7. launcher integrity: -f sources inside pods/NAME/ survive the
#      per-fire wipe (materialize), blocks write a masked blocked.txt
#      audit trail, and POD_MODEL_STRICT refuses ids absent from the
#      live pi registry.
# All data is synthetic. No external agent is launched.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCAN="$ROOT/bin/pod-scan"; POD="$ROOT/bin/pod"
tmp=$(mktemp -d); trap 'rm -rf "$tmp" "$ROOT"/pods/t-*' EXIT
pass=0; fail=0
ok(){ pass=$((pass+1)); }
bad(){ fail=$((fail+1)); echo "FAIL: $*"; }
expect_block(){ # desc, category-or-empty, command...
  local desc="$1" cat="$2"; shift 2
  local outp; outp=$("$@" 2>&1); local rc=$?
  if [ $rc -ne 2 ]; then bad "$desc: expected block (rc 2), got rc $rc"; return; fi
  if [ -n "$cat" ] && ! grep -q ": $cat:" <<<"$outp"; then bad "$desc: blocked but not as $cat: $outp"; return; fi
  ok
}
expect_pass(){ # desc, command...
  local desc="$1"; shift
  local outp; outp=$("$@" 2>&1) || { bad "$desc: expected pass: $outp"; return; }
  ok
}

DENY="$tmp/deny.txt"; printf 'secret-project-name\ncodeword1\nBlue Heron Capital\n' > "$DENY"

# 1. synthetic leaks, one per line
while IFS=$'\t' read -r cat text; do
  case "$cat" in ''|'#'*) continue;; esac
  expect_block "leak [$text]" "$cat" "$SCAN" --text t "$text"
done < "$ROOT/tests/fixtures/leaks.tsv"
for f in "$ROOT"/tests/fixtures/clean/*; do
  expect_pass "clean fixture $(basename "$f")" "$SCAN" --denylist "$DENY" "$f"
done

# 2. denylist obfuscation
expect_block "denylist case" denylist "$SCAN" --denylist "$DENY" --text t "notes on SECRET-PROJECT-NAME"
expect_block "denylist punctuation squash" denylist "$SCAN" --denylist "$DENY" --text t "the secret project name deck"
expect_block "denylist zero-width" denylist "$SCAN" --denylist "$DENY" --text t $'code​word1 kickoff'
expect_block "denylist fullwidth" denylist "$SCAN" --denylist "$DENY" --text t $'ｃodeword1'
expect_block "denylist split across lines" denylist "$SCAN" --denylist "$DENY" --text t $'memo for Blue Heron\nCapital partners'
printf 'harmless\n' > "$tmp/codeword1-notes.txt"
expect_block "denylist in filename" denylist "$SCAN" --denylist "$DENY" "$tmp/codeword1-notes.txt"
expect_pass "short token not squash-matched" "$SCAN" --denylist "$DENY" --text t "codeword 2 is unrelated"

# 3. bin/pod behavior (dry runs: the scan fires, nothing launches)
export POD_FORBIDDEN="$DENY" POD_DRY=1 POD_MODEL=test/model
printf 'Quarterly report for the warehouse expansion (ref 42).\n' > "$tmp/clean.txt"
printf 'Quarterly report for secret-project-name.\n' > "$tmp/dirty.txt"
expect_pass "pod clean file" "$POD" t-clean -f "$tmp/clean.txt" "summarize"
expect_block "pod dirty file" denylist "$POD" t-dirty -f "$tmp/dirty.txt" "summarize"
expect_block "pod PII in question" pii.ssn "$POD" t-q -f "$tmp/clean.txt" "is 078-05-1120 valid?"
expect_block "pod health data in system prompt" health.context "$POD" t-s --system "The patient's chart follows." -f "$tmp/clean.txt" "summarize"
cp "$tmp/clean.txt" "$tmp/blue-heron-capital.txt"
expect_block "pod denylist in filename" denylist "$POD" t-fn -f "$tmp/blue-heron-capital.txt" "summarize"
printf '\x89PNG\r\n\x1a\n\x00\x00' > "$tmp/scan.png"
expect_block "pod binary file" unscannable "$POD" t-bin -f "$tmp/scan.png" "describe"
expect_block "pod missing denylist" "" env POD_FORBIDDEN="$tmp/none.txt" "$POD" t-nodeny -f "$tmp/clean.txt" "q"
expect_pass "pod patterns-only when asked" env POD_FORBIDDEN="$tmp/none.txt" POD_NO_DENYLIST=1 "$POD" t-nodeny -f "$tmp/clean.txt" "q"
printf 'Ping ops at (415) 555-0132.\n' > "$tmp/phone.txt"
expect_pass "pod --allow category" "$POD" t-allow --allow pii.phone -f "$tmp/phone.txt" "q"
expect_pass "pod --lit accepted" "$POD" t-lit --lit -f "$tmp/phone.txt" "q"
POD_ALLOW=1 "$POD" t-override -f "$tmp/dirty.txt" "q" >/dev/null 2>&1
[ -s "$ROOT/pods/t-override/allow.log" ] && ok || bad "POD_ALLOW=1 did not write allow.log"
mkdir -p "$tmp/keep" && touch "$tmp/keep/canary"
"$POD" "../../../$(basename "$tmp")/keep" -f "$tmp/clean.txt" "q" >/dev/null 2>&1 && bad "path-traversal pod name accepted" || ok
[ -e "$tmp/keep/canary" ] && ok || bad "path-traversal pod name deleted files"
mkdir -p "$tmp/a" "$tmp/b"; cp "$tmp/clean.txt" "$tmp/a/x.txt"; cp "$tmp/clean.txt" "$tmp/b/x.txt"
"$POD" t-dup -f "$tmp/a/x.txt" -f "$tmp/b/x.txt" "q" >/dev/null 2>&1 && bad "basename collision accepted" || ok
"$POD" t-dir -f "$tmp/a" "q" >/dev/null 2>&1 && bad "directory accepted as -f" || ok
"$POD" t-tools --tools read,bash -f "$tmp/clean.txt" "q" >/dev/null 2>&1 && bad "--tools bash accepted" || ok
for t in "read, bash" "read,Bash" " edit" "read,	write"; do
  "$POD" t-tools --tools "$t" -f "$tmp/clean.txt" "q" >/dev/null 2>&1 && bad "--tools '$t' accepted on the host" || ok
done
"$POD" t-at -f "$tmp/clean.txt" "@$tmp/dirty.txt" >/dev/null 2>&1 && bad "question starting with @ accepted" || ok
"$POD" t-allowlog --allow pii.phone -f "$tmp/phone.txt" "q" >/dev/null 2>&1
grep -q -- "--allow pii.phone" "$ROOT/pods/t-allowlog/allow.log" 2>/dev/null && ok || bad "--allow not written to allow.log"
dry=$("$POD" t-dry -f "$tmp/clean.txt" "q" 2>&1)
grep -q -- " -- @clean.txt q" <<<"$dry" && ok || bad "dry command lacks -- before the question: $dry"
for flag in -nc -ns -np --no-mcp -na --no-session; do
  grep -q -- " $flag " <<<"$dry" && ok || bad "dry command lacks $flag: $dry"
done
grep -q -- "-xt functions" <<<"$dry" && ok || bad "dry command lacks the write-side denylist default: $dry"
! grep -q -- " -ne " <<<"$dry" && ok || bad "dry command disables extensions (kills server-side search): $dry"
dry_nt=$("$POD" t-drynt -f "$tmp/clean.txt" "q" 2>&1)
grep -q -- "-xt functions" <<<"$dry_nt" && ok || bad "repeat dry unstable: $dry_nt"
POD_NO_TOOLS=1 "$POD" t-drynt2 -f "$tmp/clean.txt" "q" 2>&1 | grep -q -- " -nt " && ok || bad "POD_NO_TOOLS=1 dry lacks -nt"
unset POD_DRY

# 3b. bin/dress: dressing code before the scan (synthetic client tokens)
DRESS="$ROOT/bin/dress"
mkdir -p "$tmp/dress-out"
export POD_FORBIDDEN="$DENY"
dout=$("$DRESS" -o "$tmp/dress-out" --verbose "$ROOT/tests/fixtures/code/dress_src.py" 2>&1) \
  && ok || bad "dress failed on a dressable fixture: $dout"
grep -q 'getattr(_pkg' "$tmp/dress-out/dress_src.py" && ok \
  || bad "dress wrote no import shim: $(cat "$tmp/dress-out/dress_src.py")"
grep -q 'widget-7' "$tmp/dress-out/dress_src.py" && ok \
  || bad "dress did not apply the term map"
grep -q '_w0(8)' "$tmp/dress-out/dress_src.py" && ok \
  || bad "dress did not make the colliding keyword positional"
expect_pass "dressed fixture passes the scan" "$SCAN" --denylist "$DENY" "$tmp/dress-out/dress_src.py"
expect_pass "dressed fixture still parses" python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$tmp/dress-out/dress_src.py"
printf 'ping Blue Heron Capital first.\n' > "$tmp/rawtoken.txt"
expect_block "dress reports leftover hits" "" "$DRESS" -o "$tmp/dress-out" "$tmp/rawtoken.txt"
unset POD_FORBIDDEN

# 4. end to end against a local capture server
if command -v pi >/dev/null && command -v python3 >/dev/null; then
  port=$((20000 + RANDOM % 20000)); log="$tmp/capture.jsonl"; agent="$tmp/agent"
  mkdir -p "$agent/skills/canary-skill"
  printf '{"providers":{"capture":{"baseUrl":"http://127.0.0.1:%s/v1","api":"openai-completions","apiKey":"none","models":[{"id":"capture","name":"capture","reasoning":false,"input":["text"],"contextWindow":100000,"maxTokens":1000,"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0}}]}}}\n' "$port" > "$agent/models.json"
  echo '{}' > "$agent/auth.json"
  printf 'CANARY-GLOBAL-AGENTS-MD\n' > "$agent/AGENTS.md"
  printf -- '---\nname: canary-skill\ndescription: CANARY-SKILL-DESCRIPTION\n---\nbody\n' > "$agent/skills/canary-skill/SKILL.md"
  python3 "$ROOT/tests/capture/capture_server.py" "$port" "$log" & sp=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do nc -z 127.0.0.1 "$port" 2>/dev/null && break; sleep 0.3; done
  printf 'CANARY-SYSTEM-FILE\n' > "$tmp/system-canary.txt"
  POD_AGENT_DIR="$agent" POD_TIMEOUT=60 POD_MODEL=capture/capture "$POD" t-e2e --system "$tmp/system-canary.txt" -f "$tmp/clean.txt" "CANARY-QUESTION" >/dev/null 2>&1
  kill "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
  if [ ! -s "$log" ]; then
    bad "e2e: no request reached the capture server ($(head -c 300 "$ROOT/pods/t-e2e/out.txt" 2>/dev/null))"
  else
    python3 -I "$ROOT/tests/capture/assert_clean.py" "$log" "$HOME" "$ROOT" && ok || bad "e2e: request leaked context (see above)"
  fi
else
  echo "skip: e2e capture test needs pi and python3"
fi

# the egress proxy forwards a request body sent in the same write as the
# headers (runs on the host, no Docker needed)
if command -v python3 >/dev/null; then
  bport=$((20000 + RANDOM % 20000)); xport=$((bport + 1))
  python3 "$ROOT/tests/capture/capture_server.py" "$bport" "$tmp/body.jsonl" & bsp=$!
  POD_EGRESS_ALLOW="127.0.0.1:$bport" POD_PROXY_PORT="$xport" python3 -I "$ROOT/isolation/egress-proxy.py" >/dev/null & bxp=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do nc -z 127.0.0.1 "$xport" 2>/dev/null && nc -z 127.0.0.1 "$bport" 2>/dev/null && break; sleep 0.3; done
  reply=$(python3 -I - "$xport" "$bport" <<'PY'
import socket, sys
xport, bport = sys.argv[1:3]
body = b'{"model":"capture","messages":[{"role":"user","content":"BODY-CANARY"}]}'
s = socket.create_connection(("127.0.0.1", int(xport)), timeout=5)
s.sendall(f"POST http://127.0.0.1:{bport}/v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1:{bport}\r\nContent-Type: application/json\r\nContent-Length: {len(body)}\r\n\r\n".encode() + body)
try:
    print(s.recv(4096).decode("latin-1").split("\r\n")[0])
except OSError as e:
    print("error", e)
PY
)
  kill "$bsp" "$bxp" 2>/dev/null; wait "$bsp" "$bxp" 2>/dev/null
  grep -q ' 200' <<<"$reply" && grep -q BODY-CANARY "$tmp/body.jsonl" 2>/dev/null && ok || bad "egress proxy dropped a request body: $reply"
fi

# 5. container isolation (POD_ISOLATION=container)
if command -v docker >/dev/null && docker info >/dev/null 2>&1 && command -v pi >/dev/null; then
  # the profile filter ships one provider's access token and nothing else
  src="$tmp/profile-src"; dst="$tmp/profile-dst"; mkdir -p "$src" "$dst"
  far=$(( ($(date +%s) + 86400) * 1000 ))
  printf '{"openai-codex":{"type":"oauth","access":"ACCESS-OK","refresh":"REFRESH-MUST-NOT-SHIP","expires":%s},"groq":{"type":"api","key":"OTHER-PROVIDER-KEY"}}' "$far" > "$src/auth.json"
  printf '{"providers":{"mine":{"baseUrl":"http://127.0.0.1:9/v1","apiKey":"k","models":[]},"other":{"baseUrl":"http://x","models":[]}}}' > "$src/models.json"
  printf 'CANARY\n' > "$src/AGENTS.md"
  "$ROOT/isolation/filter-profile" "$src" openai-codex "$dst" && ok || bad "filter-profile failed on a valid token"
  grep -q ACCESS-OK "$dst/auth.json" && ok || bad "filter-profile dropped the access token"
  ! grep -rqE 'REFRESH-MUST-NOT-SHIP|OTHER-PROVIDER-KEY' "$dst" && ok || bad "filter-profile shipped a refresh token or another provider's key"
  [ ! -e "$dst/AGENTS.md" ] && [ ! -e "$dst/models.json" ] && ok || bad "filter-profile copied extra files"
  rm -rf "$dst"/*; "$ROOT/isolation/filter-profile" "$src" mine "$dst" && grep -q 'host.docker.internal' "$dst/models.json" && ! grep -q '"other"' "$dst/models.json" && ok || bad "filter-profile custom provider entry wrong"
  printf '{"providers":{"mine":{"baseUrl":"http://localhost.example.com:9/v1","apiKey":"k","models":[]}}}' > "$src/models.json"
  rm -rf "$dst"/*; "$ROOT/isolation/filter-profile" "$src" mine "$dst" && grep -q '//localhost.example.com:9' "$dst/models.json" && ok || bad "filter-profile rewrote a non-loopback host"
  soon=$(( ($(date +%s) + 300) * 1000 ))
  printf '{"openai-codex":{"type":"oauth","access":"A","refresh":"R","expires":%s}}' "$soon" > "$src/auth.json"
  rm -rf "$dst"/*; POD_TIMEOUT=900 "$ROOT/isolation/filter-profile" "$src" openai-codex "$dst" 2>/dev/null && bad "filter-profile accepted a token that expires mid-run" || ok
  printf '{"openai-codex":{"type":"oauth","access":"A","refresh":"R","expires":1000}}' > "$src/auth.json"
  rm -rf "$dst"/*; "$ROOT/isolation/filter-profile" "$src" openai-codex "$dst" 2>/dev/null && bad "filter-profile accepted an expired token" || ok

  dry=$(POD_ISOLATION=container POD_DRY=1 POD_MODEL=test/model "$POD" t-cdry -f "$tmp/clean.txt" "q" 2>&1)
  for flag in "--read-only" "--cap-drop ALL" "--security-opt no-new-privileges" "--pids-limit" "--memory" "--user 10001:10001"; do
    grep -q -- "$flag" <<<"$dry" && ok || bad "container dry command lacks $flag"
  done
  grep -qE -- ' (-v|--volume|--mount) ' <<<"$dry" && bad "container dry command mounts a host path" || ok
  POD_ISOLATION=container POD_DRY=1 "$POD" t-cb --tools read,bash,edit,write -f "$tmp/clean.txt" "q" >/dev/null 2>&1 && ok || bad "container mode refused bash/edit/write"
  POD_ISOLATION=none POD_DRY=1 "$POD" t-cb --tools read,bash -f "$tmp/clean.txt" "q" >/dev/null 2>&1 && bad "host mode accepted bash" || ok

  port=$((20000 + RANDOM % 20000)); log="$tmp/ccapture.jsonl"
  sed "s/127.0.0.1:[0-9]*/127.0.0.1:$port/" "$agent/models.json" > "$agent/models.json.new" && mv "$agent/models.json.new" "$agent/models.json"
  python3 "$ROOT/tests/capture/capture_server.py" "$port" "$log" & sp=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do nc -z 127.0.0.1 "$port" 2>/dev/null && break; sleep 0.3; done
  POD_ISOLATION=container POD_AGENT_DIR="$agent" POD_TIMEOUT=120 POD_MODEL=capture/capture "$POD" t-ce2e -f "$tmp/clean.txt" "CANARY-QUESTION" >/dev/null 2>&1
  kill "$sp" 2>/dev/null; wait "$sp" 2>/dev/null
  if [ ! -s "$log" ]; then
    bad "container e2e: no request reached the capture server ($(head -c 300 "$ROOT/pods/t-ce2e/out.txt" 2>/dev/null))"
  else
    python3 -I "$ROOT/tests/capture/assert_clean.py" "$log" "$HOME" "$ROOT" /pod && ok || bad "container e2e: request leaked context (see above)"
  fi
  [ -z "$(docker ps -aq --filter name=pod-)" ] && ok || bad "container e2e left a container behind"

  # egress: through the proxy only allowlisted host:port pairs are reachable,
  # and the internal network has no direct route out
  pimg="basilisk-pod:$(cat "$ROOT/isolation/Dockerfile" "$ROOT/isolation/pod-entry" | shasum -a 256 | cut -c1-12)"
  ximg="basilisk-pod-proxy:$(cat "$ROOT/isolation/proxy.Dockerfile" "$ROOT/isolation/egress-proxy.py" | shasum -a 256 | cut -c1-12)"
  docker image inspect "$ximg" >/dev/null 2>&1 || docker build -q -t "$ximg" -f "$ROOT/isolation/proxy.Dockerfile" "$ROOT/isolation" >/dev/null
  enet="pod-net-t-egress-$$"; eprx="pod-proxy-t-egress-$$"; eport=$((20000 + RANDOM % 20000))
  python3 "$ROOT/tests/capture/capture_server.py" "$eport" "$tmp/egress-capture.jsonl" & esp=$!
  docker network create --internal "$enet" >/dev/null
  docker run -d --name "$eprx" --read-only --cap-drop ALL -e POD_EGRESS_ALLOW="host.docker.internal:$eport" "$ximg" >/dev/null
  docker network connect "$enet" "$eprx"; sleep 1
  probe=$(docker run --rm --network "$enet" --read-only --cap-drop ALL --user 10001:10001 \
    -e HTTPS_PROXY="http://$eprx:3128" -e HTTP_PROXY="http://$eprx:3128" -e NODE_USE_ENV_PROXY=1 -e NODE_NO_WARNINGS=1 \
    --entrypoint node "$pimg" -e '
const net = require("net");
const t = (u) => fetch(u, {signal: AbortSignal.timeout(8000)}).then(r => "status-" + r.status, e => "blocked");
const dns = () => require("dns").promises.resolve4("example.com").then(() => "resolved", () => "blocked");
const direct = () => new Promise(res => { const s = net.connect({host: "1.1.1.1", port: 443, timeout: 4000});
  s.on("connect", () => { s.destroy(); res("open"); }); s.on("error", () => res("blocked")); s.on("timeout", () => { s.destroy(); res("blocked"); }); });
(async () => console.log(["allowed=" + await t("http://host.docker.internal:'"$eport"'/v1/models"),
  "https=" + await t("https://example.com/"), "http=" + await t("http://example.com/"),
  "direct=" + await direct(), "dns=" + await dns()].join(" ")))();' 2>&1)
  docker rm -f "$eprx" >/dev/null 2>&1; docker network rm "$enet" >/dev/null 2>&1; kill "$esp" 2>/dev/null; wait "$esp" 2>/dev/null
  grep -q 'allowed=status-200' <<<"$probe" && ok || bad "egress: allowlisted host unreachable through proxy: $probe"
  grep -q 'https=blocked' <<<"$probe" && ok || bad "egress: https to a non-allowlisted host was not blocked: $probe"
  grep -q 'http=blocked\|http=status-403' <<<"$probe" && ok || bad "egress: http to a non-allowlisted host was not blocked: $probe"
  grep -q 'direct=blocked' <<<"$probe" && ok || bad "egress: direct connection from the internal network succeeded: $probe"
  grep -q 'dns=blocked' <<<"$probe" && ok || bad "egress: the internal network resolves outside DNS names (a way to send data out): $probe"
  [ -s "$ROOT/pods/t-ce2e/egress.log" ] && ok || bad "container e2e wrote no egress.log"
  [ -z "$(docker network ls -q --filter name=pod-net-t-)" ] && ok || bad "a pod network was left behind"

  # bash inside the container: a scripted model tells pi to read a canary
  # file in the real host home, list host paths and read pi's profile on
  # the host; none of it may come back
  canary="$HOME/.basilisk-canary-$$"; printf 'HOST-HOME-CANARY-%s\n' "$$" > "$canary"
  tport=$((20000 + RANDOM % 20000)); tlog="$tmp/tool-capture.jsonl"
  sed "s/127.0.0.1:[0-9]*/127.0.0.1:$tport/" "$agent/models.json" > "$agent/models.json.new" && mv "$agent/models.json.new" "$agent/models.json"
  cmd_json=$(python3 -c 'import json,sys; print(json.dumps({"name": "bash", "arguments": {"command": "cat %s; cat %s/.pi/agent/auth.json; ls -d /Users /home/*/ 2>&1; id; echo TOOL-RAN" % (sys.argv[1], sys.argv[2])}}))' "$canary" "$HOME")
  CAPTURE_TOOL_CALL="$cmd_json" python3 "$ROOT/tests/capture/capture_server.py" "$tport" "$tlog" & tsp=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do nc -z 127.0.0.1 "$tport" 2>/dev/null && break; sleep 0.3; done
  POD_ISOLATION=container POD_AGENT_DIR="$agent" POD_TIMEOUT=120 POD_MODEL=capture/capture "$POD" t-ctool --tools bash -f "$tmp/clean.txt" "run it" >/dev/null 2>&1
  kill "$tsp" 2>/dev/null; wait "$tsp" 2>/dev/null; rm -f "$canary"
  if grep -q 'TOOL-RAN' "$tlog" 2>/dev/null; then ok; else bad "container bash: the scripted tool call never ran ($(head -c 300 "$ROOT/pods/t-ctool/out.txt" 2>/dev/null))"; fi
  grep -q "HOST-HOME-CANARY-$$" "$tlog" 2>/dev/null && bad "container bash read the canary in the host home" || ok
  grep -q 'uid=10001' "$tlog" 2>/dev/null && ok || bad "container bash did not run as uid 10001"
  grep -qE '"(access|refresh)"' "$tlog" 2>/dev/null && bad "container bash read a pi auth file" || ok
else
  echo "skip: container tests need a running Docker daemon and pi"
fi

# 6. pod-stage-repo: a repo-review copy with manifest + per-file masked
#    findings, so bin/pod's --allow becomes triage instead of a guess
STAGE="$ROOT/bin/pod-stage-repo"
sdir="$tmp/stage-src"; mkdir -p "$sdir" "$tmp/sdir2"
printf 'quarterly figures look fine\n' > "$sdir/notes.md"
printf 'status = "codeword1 pilot"\n' > "$sdir/risky.py"
cp "$sdir/notes.md" "$tmp/sdir2/notes.md"
"$STAGE" --out "$tmp/stage1" --forbidden "$DENY" "$sdir/notes.md" >/dev/null 2>&1
[ $? -eq 0 ] && ok || bad "stage-repo: a clean file did not exit 0"
[ "$(awk -F'\t' 'NR==2{print $1}' "$tmp/stage1/MANIFEST.tsv")" = notes.md ] && ok || bad "stage-repo: MANIFEST missing the staged name"
[ "$(awk -F'\t' 'NR==2{print length($3)}' "$tmp/stage1/MANIFEST.tsv")" = 64 ] && ok || bad "stage-repo: MANIFEST sha256 field is not a sha256"
"$STAGE" --out "$tmp/stage2" --forbidden "$DENY" "$sdir/notes.md" "$sdir/risky.py" >/dev/null 2>&1
[ $? -eq 2 ] && ok || bad "stage-repo: a finding did not exit 2"
[ -f "$tmp/stage2/notes.md" ] && [ -f "$tmp/stage2/risky.py" ] && ok || bad "stage-repo: findings did not still write the copy"
grep -q '^# risky.py$' "$tmp/stage2/FINDINGS.txt" && ok || bad "stage-repo: FINDINGS does not group under the file name"
grep -q 'codeword1' "$tmp/stage2/FINDINGS.txt" && bad "stage-repo: FINDINGS leaked a raw token" || ok
grep -q "$sdir" "$tmp/stage2/FINDINGS.txt" && bad "stage-repo: FINDINGS carry host paths (not paste-safe)" || ok
[ "$(awk -F'\t' '$1=="risky.py"{print $4}' "$tmp/stage2/MANIFEST.tsv")" -ge 1 ] && ok || bad "stage-repo: MANIFEST findings count wrong for the dirty file"
"$STAGE" --out "$tmp/stage3" --forbidden "$DENY" "$sdir/notes.md" "$tmp/sdir2/notes.md" >/dev/null 2>&1
[ $? -eq 64 ] && ok || bad "stage-repo: a basename collision did not fail closed"

# 7. launcher integrity (bin/pod; 12-12 guile-chain postmortem)
# 7a. an -f source inside pods/NAME/ must survive the per-fire wipe
mkdir -p "$ROOT/pods/t-inside/staged"
printf 'CLEAN-CONTENT\n' > "$ROOT/pods/t-inside/staged/x.py"
POD_FORBIDDEN="$DENY" POD_DRY=1 POD_MODEL=x/y "$POD" t-inside -f "$ROOT/pods/t-inside/staged/x.py" "q" >/dev/null 2>&1 \
  && grep -Fxq 'CLEAN-CONTENT' "$ROOT/pods/t-inside/staged/x.py" \
  && ok || bad "launcher: -f source inside pods/NAME died instead of materializing"
mkdir -p "$ROOT/pods/t-relative/staged"
printf 'CLEAN-RELATIVE\n' > "$ROOT/pods/t-relative/staged/x.py"
(cd "$ROOT" && POD_FORBIDDEN="$DENY" POD_DRY=1 POD_MODEL=x/y "$POD" t-relative -f pods/t-relative/staged/x.py "q") >/dev/null 2>&1 \
  && grep -Fxq 'CLEAN-RELATIVE' "$ROOT/pods/t-relative/staged/x.py" \
  && ok || bad "launcher: relative in-pod source was lost during wipe"
mkdir -p "$ROOT/pods/t-alias/staged"
printf 'CLEAN-ALIAS\n' > "$ROOT/pods/t-alias/staged/x.py"
ln -s "$ROOT/pods/t-alias/staged/x.py" "$tmp/alias.py"
POD_FORBIDDEN="$DENY" POD_DRY=1 POD_MODEL=x/y "$POD" t-alias -f "$tmp/alias.py" "q" >/dev/null 2>&1 \
  && grep -Fxq 'CLEAN-ALIAS' "$ROOT/pods/t-alias/staged/alias.py" \
  && ok || bad "launcher: symlink to in-pod source was lost during wipe"
# 7b. a blocked fire leaves a masked blocked.txt audit trail
printf 'codeword1\n' > "$tmp/leak7.txt"
outp=$(POD_FORBIDDEN="$DENY" POD_DRY=1 POD_MODEL=x/y "$POD" t-block -f "$tmp/leak7.txt" "q" 2>&1); rc=$?
[ $rc -eq 2 ] && ok || bad "launcher: denylist hit did not block (rc $rc)"
[ -s "$ROOT/pods/t-block/blocked.txt" ] && ok || bad "launcher: block wrote no blocked.txt"
grep -q 'POD BLOCKED' "$ROOT/pods/t-block/blocked.txt" && ok || bad "launcher: blocked.txt lacks the BLOCKED header"
grep -q 'codeword1' "$ROOT/pods/t-block/blocked.txt" && bad "launcher: blocked.txt carries a RAW token" || ok
# 7d. the extra-token die names the common -f-A-B mistake (12-12 trio
# launch: -f A B lost a whole pod fire, and the message was swallowed)
poserr=$(POD_DRY=1 "$POD" t-pos "$PWD/share/forbidden.txt" "$PWD/README.md" "q" 2>&1)   && bad "launcher: extra token after -f value accepted"   || { case "$poserr" in *"missing -f"*) ok;; *) bad "launcher: extra-token die does not name the -f mistake: $poserr";; esac; }
# 7c. POD_MODEL_STRICT refuses an id absent from the live registry
if command -v pi >/dev/null; then
  POD_MODEL_STRICT=1 POD_DRY=1 POD_MODEL="selftest-nope/fake-id" "$POD" t-strict "q" >/dev/null 2>&1 \
    && bad "launcher: strict mode passed an unknown model id" || ok
  liveid=$(pi --list-models 2>/dev/null | awk 'NR>1 && NF>=2 {print $1"/"$2; exit}')
  if [ -n "$liveid" ]; then
    POD_MODEL_STRICT=1 POD_DRY=1 POD_MODEL="$liveid" "$POD" t-strict2 "q" >/dev/null 2>&1 \
      && ok || bad "launcher: strict mode rejected the live id $liveid"
  fi
fi

# --- fleet + unfence: the merge tooling is tested without network ------
FT=$(mktemp -d)
printf 'x=1\n' > "$FT/frag.py"
# dry run: one lane with escaped newlines expands and exits 0
printf 't1\tfake:low\t%s/frag.py\tline one\\nline two\\n@RET@\n' "$FT" > "$FT/spec"
printf 'THE RETURN PREAMBLE\n' > "$FT/ret"
if bin/fleet -D -r "$FT/ret" "$FT/spec" 2>&1 | grep -q 'question .*chars'; then ok; else bad "fleet: dry run lost the question"; fi
# missing fragment file is a hard spec error
printf 't2\tfake:low\t%s/nope.py\tq\n' "$FT" > "$FT/bad.spec"
bin/fleet -D "$FT/bad.spec" >/dev/null 2>&1 && bad "fleet: accepted missing fragment" || ok
# comment-only spec: no lanes
printf '# nothing\n' > "$FT/empty.spec"
bin/fleet -D "$FT/empty.spec" >/dev/null 2>&1 && bad "fleet: accepted empty spec" || ok
# unfence: largest block wins, byte claim verified, prose ignored
printf 'notes\n```python\nx=1\n```\nmore\n```python\nx=1\ny=2\n```\nBYTES=8\nWHAT-THIS-MISSES: none really\n' > "$FT/ans.txt"
printf 'x=3\n' > "$FT/orig.py"
out=$(bin/unfence "$FT/ans.txt" "$FT/orig.py" 2>&1) && [ $? -eq 0 ] \
  && echo "$out" | grep -q 'DELTA=+4 COMPILES' && echo "$out" | grep -q 'MATCH' \
  && echo "$out" | grep -q 'MISSES.*none really' && ok || bad "unfence: valid answer misread: $out"
# byte claim mismatch is flagged
printf '```python\nx=11\n```\nBYTES=999\n' > "$FT/ans2.txt"
bin/unfence "$FT/ans2.txt" "$FT/orig.py" | grep -q MISMATCH && ok || bad "unfence: missed claim mismatch"
# @-spacing un-cloak restores the original arithmetic
printf '```python\nx @ y\n```\n' > "$FT/ans3.txt"
printf 'x@y\n' > "$FT/orig3.py"
bin/unfence -s "$FT/ans3.txt" "$FT/orig3.py" | grep -q 'DELTA=+0 COMPILES' && ok || bad "unfence: -s un-cloak failed"
# no fence / broken fence exit nonzero
printf 'just prose\n' > "$FT/ans4.txt"; bin/unfence "$FT/ans4.txt" "$FT/orig.py" >/dev/null 2>&1 && bad "unfence: prose accepted" || ok
printf '```python\nif 1\n```\n' > "$FT/ans5.txt"; bin/unfence "$FT/ans5.txt" "$FT/orig.py" >/dev/null 2>&1 && bad "unfence: broken syntax accepted" || ok
rm -rf "$FT"

echo "selftest: $pass passed, $fail failed"
[ $fail -eq 0 ] && echo "SELFTEST PASS" || { echo "SELFTEST FAIL"; exit 1; }
