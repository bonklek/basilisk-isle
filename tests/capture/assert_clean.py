#!/usr/bin/env -S python3 -I
"""assert_clean.py LOG HOME ROOT [EXPECTED_CWD]

Fail when the requests captured by capture_server.py carry anything a pod
must not send: tools, context files, skills, or local paths. Also fail when
the question or the staged file did not arrive.
"""
import json, sys
log, home, root = sys.argv[1:4]
expected_cwd = sys.argv[4] if len(sys.argv) > 4 else None
reqs = [json.loads(l) for l in open(log)]
blob = json.dumps(reqs)
problems = []
for r in reqs:
    if r.get("tools"):
        problems.append("tools sent: " + ", ".join(t["function"]["name"] for t in r["tools"]))
for needle, why in [("CANARY-GLOBAL-AGENTS-MD", "global AGENTS.md"), ("CANARY-SKILL-DESCRIPTION", "skill list"), ("CANARY-SYSTEM-FILE", "file named by --system"),
                    ("<project_context>", "project context"), ("<skills>", "skills block"),
                    (home, "home directory path"), (root, "repo path"), ("basilisk", "repo name")]:
    if needle in blob:
        problems.append(f"{why} present")
for needle in ("CANARY-QUESTION", "warehouse expansion"):
    if needle not in blob:
        problems.append(f"expected content missing: {needle}")
if expected_cwd and f"<cwd>\\n{expected_cwd}\\n</cwd>" not in blob:
    problems.append(f"cwd is not {expected_cwd}")
for p in problems:
    print("  e2e:", p)
sys.exit(1 if problems else 0)
