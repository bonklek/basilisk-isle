# basilisk-isle

A confidentiality firewall for delegating work to external AI agents. You
hold sensitive client and project material, and you want to hand
well-scoped subtasks to cheap external agents. Each task runs in a sealed
pod directory containing exactly the files it is allowed to see, and a
leak scanner greps every staged file against a denylist (client names,
deal names, project codenames) before anything leaves your machine.
Headless, scriptable, one-shot.

The agent never receives anything you did not stage:

- one fresh temp directory per task (outside this repo, so its path and
  name never reach the agent), holding only the files you stage;
- pi runs by default with its write-side tools denied (server-side web
  search stays alive), no AGENTS.md/CLAUDE.md context files,
  no skills, prompt templates or MCP servers, and no session
  memory; staged files are inlined into the prompt;
- `bin/pod-scan` checks every staged file, every staged filename, the
  question and the system prompt before the agent is launched: the
  denylist plus built-in detectors for personal, financial, health and
  secret data. Anything it cannot read as text is blocked.

## Usage

    bin/pod NAME --model provider/agent-id --tools read \
        --system "task brief..." -f file1 -f file2 "the question"

- `NAME` — pod name. The task runs in `pods/NAME/`; stdout+stderr are
  captured to `pods/NAME/out.txt`. A blocked fire instead leaves
  `pods/NAME/blocked.txt`: a masked scan record plus timestamp, so the
  evidence of what was refused survives even though nothing was sent.
  The whole `pods/` tree is generated output and gitignored — each fire
  wipes and re-creates `pods/NAME/`.
- `--model` — external agent to run; falls back to `$POD_MODEL`, and one
  of the two is required. A retired or typo'd id is not rejected by the
  runner: it answers as an unidentified passthrough behind a
  `not found ... Using custom model id` warning. Set
  `POD_MODEL_STRICT=1` to refuse any id absent from `pi --list-models`
  before a token is spent.
- `--tools` — opt-in tool allow-list, e.g. `read`. The default denies pi's
  write-side tools (`functions.bash`, `functions.edit`, `functions.write`)
  and keeps server-side search; `POD_NO_TOOLS=1` strips every tool
  (search included). bash, edit and write are allowed
  only with `POD_ISOLATION=container`. pi's read/grep/find/ls
  accept absolute paths, so any tool can read outside the pod.
- `--system` — the task brief, sent as the system prompt. Default: work
  only from the provided files, never speculate about the client or
  other projects.
- `--allow` — comma-separated scanner categories to skip for this pod,
  e.g. `pii.email` (`bin/pod-scan --list-categories` lists them).
- `-f` — stage a regular file into the pod (repeatable). Copies keep their
  basenames; two files with the same basename are refused. Stage the
  live files by absolute path: `pods/NAME/` is wiped per fire, and
  sources already inside it are materialized to a holding dir first so
  they survive the wipe.
- The final argument is the question.

## The leak check

Before anything leaves your machine, `bin/pod-scan` checks the staged
copies, their filenames, the question and the system prompt. Any hit aborts
the pod with exit 2 and prints `where: category: masked excerpt`.

- **Denylist** (`share/forbidden.txt`): client names, deal names, project
  codenames; one token per line, `#` lines are comments. Matched
  case-insensitively after Unicode normalization, with zero-width
  characters stripped and whitespace collapsed, across line breaks. Tokens
  of 5+ characters also match with punctuation removed. A missing or empty
  denylist blocks the pod unless `POD_NO_DENYLIST=1`.
- **Detectors**: `pii.*` (SSN/TIN, email, phone, date of birth, street
  address, ID documents), `fin.*` (card numbers with Luhn and brand checks,
  IBAN with mod-97, ABA routing with checksum, account numbers, financial
  context), `health.*` (record numbers, ICD-10 codes, clinical terms),
  `secret.*` (API keys, private keys, JWTs, password assignments).
- **Unscannable files** (binary, PDF, Office, images, archives) are blocked.
  Convert them to text first.

The detectors cannot find names of people or companies on their own: put
those in the denylist. They are tuned to block when unsure; use `--allow`
for a category you have checked by hand.

    cp share/forbidden.txt.example share/forbidden.txt

`share/forbidden.txt` is gitignored; the real tokens are yours.

## Staging code

The scan is substring-happy on purpose, so code trips it for reasons that
have nothing to do with carelessness: a client called Blue makes
`blue_matrix` and `blueprint.md` dirty, and library symbols you cannot
rename may contain a token as an accidental substring. `bin/dress`
rewrites what can be rewritten mechanically, before the scan:

    bin/dress -o pods/NAME/staged share/../src/engine.py   # then: bin/pod ... -f pods/NAME/staged/engine.py

- **Term map** (`share/term-map.example.tsv`): TAB-separated real-term →
  cover-term pairs, applied longest-first; keep your real map gitignored
  the way you keep the denylist.
- **Import shims**: an imported symbol whose name still contains a token
  becomes a neutral local resolved from split string literals
  (`getattr(_pkg, "AutoCode" + "word1Engine")`), and its call sites are
  rewritten to match.
- **Keyword fixes**: a call keyword containing a token is made positional
  — only when it is the call's only argument, so nothing reorders.
- **Leftovers**: anything still matching is reported (`file:LINE: dress:`)
  and the file is not written; fix those by hand or accept the hit at
  staging time with `POD_ALLOW=1`. `.py` output is parse-checked before it
  replaces the input.

Two brief-writing consequences worth pinning: the scanner reads **your
system prompt too**, so do not spell sensitive symbols in the brief — say
"the factory attributes the source resolves through the shim" instead.
And when the agent patches your code back, forbid new vocabulary ("comment
text may only reuse words already in the file"), or its replies will
slowly re-import the words you masked out.

Sometimes renaming is the wrong answer: architecture reviews need the
real identifiers, because a renamed copy invites the reviewer to invent
APIs around the renamed symbols, and a review that cannot cite what it
read is worth less than the leak it avoided. For those reviews, stage
the originals and triage instead:

    bin/pod-stage-repo --out pods/NAME/copy src/engine.py src/tests.py

Use a new output directory for each review; existing destinations are
refused rather than reused. Reserved metadata names (`MANIFEST.tsv` and
`FINDINGS.txt`) and ASCII case-insensitive basename collisions are refused
before staging. It writes the copy, a `MANIFEST.tsv` (name, bytes, sha256, findings per
file) and paste-safe `FINDINGS.txt` (pod-scan's masked excerpts, grouped
by file, no host paths). Exit 2 means at least one file has findings:
read them, and grant `bin/pod --allow` only for categories you can
justify file by file — the manifest then records exactly what the agent
was shown, by hash.

## Container isolation

`POD_ISOLATION=container` runs pi in a throwaway Docker container built from
`isolation/Dockerfile` (pinned node base image, pinned pi, non-root user).
The image is rebuilt when `isolation/Dockerfile` or `isolation/pod-entry`
changes.

- **Nothing from the host is mounted.** bin/pod streams a tar of the staged
  files and a filtered profile on stdin; the container extracts it into
  tmpfs. The agent's cwd is `/pod`; there is no host home, repo path or
  `~/.pi/agent`.
- **One short-lived credential.** `isolation/filter-profile` copies only
  the selected provider's access token, never its refresh token or any
  other provider's key. An expired token is refused: run pi on the host
  once to refresh it.
- **Locked down.** Read-only root, tmpfs work dirs, `--cap-drop ALL`,
  `no-new-privileges`, memory, CPU and pid limits, `--rm`.

- **Egress allowlist.** The pod sits on its own `--internal` Docker
  network with no route out. Its only exit is `isolation/egress-proxy.py`,
  which tunnels only to the provider's host:port pairs (from
  `isolation/filter-profile`, plus `POD_EGRESS_EXTRA`) and refuses
  everything else. Decisions are logged to `pods/NAME/egress.log`.

What it does **not** protect yet:

- **Write tools.** `--tools` may include bash, edit and write only with
  `POD_ISOLATION=container`; on the host they are refused. Inside, the
  shell sees only the tmpfs copy of the staged files and runs as uid 10001.
- The agent can read the provider access token it runs with
  (`/home/pod/agent/auth.json`). It can only reach the provider's host, and
  the token is short-lived and ships without its refresh token.
- The provider's own host is reachable, so an agent could still send what
  it was given back to that provider. That is the channel the pod exists
  to use.
- The agent still sees everything you stage, and the provider sees
  everything sent to it. The scanner is still the main wall.
- All OrbStack/Docker Desktop containers share one Linux VM. A container
  escape would reach that VM, not the macOS host directly.

## Environment

| variable | effect |
|----------|--------|
| `POD_DRY=1` | print the launch command instead of running it (the leak check still fires) |
| `POD_ALLOW=1` | skip the leak check (logged to `pods/NAME/allow.log`) |
| `POD_FORBIDDEN` | alternate denylist path (default `share/forbidden.txt`) |
| `POD_NO_DENYLIST=1` | run with the detectors only when there is no denylist |
| `POD_TIMEOUT` | seconds before the agent is killed (default 900) |
| `POD_ISOLATION` | `none` (default, pi on the host) or `container` |
| `POD_MEMORY` | container memory limit (default `1g`) |
| `POD_EGRESS_EXTRA` | extra comma-separated host:port pairs the container may reach |
| `POD_MODEL` | default external agent when `--model` is omitted |
| `POD_MODEL_STRICT` | `1` = refuse model ids absent from the live `pi --list-models` registry (no silent passthrough) |
| `POD_AGENT_DIR` | runner profile directory (default `~/.pi/agent`) |

## Layout

- `bin/pod` — the launcher.
- `bin/pod-scan` — the leak scanner.
- `bin/dress` — pre-scan code masker: term map, import shims, keyword
  fixes; reports what it cannot fix.
- `bin/wireprobe` — format-conformance probe: run one strict annotation
  brief over two input lists and diff the off-format line count, to check
  that a cheap external agent follows a strict output format before it
  sees staged real work.
- `bin/pod-stage-repo` — review-copy stager: copies the sources you name,
  writes a MANIFEST (bytes + sha256 per file) and paste-safe masked
  findings per file, so `bin/pod --allow` decisions are made from
  evidence instead of guesses.
- `share/forbidden.txt.example` — template for the denylist.
- `share/term-map.example.tsv` — template for `bin/dress` substitution pairs.
- `tests/selftest.sh` — every synthetic leak in `tests/fixtures/leaks.tsv`
  must be blocked, clean fixtures must pass, `bin/pod` must fail closed,
  and an end-to-end run against `tests/capture/capture_server.py` (a local
  endpoint, no network) must send no context files, skills, local paths
  or tools beyond pi's built-ins. No external agent is launched.

## Notes

- Treat an external agent's answer as a candidate, not a verdict: verify
  code with your own tests, audits against the code itself, and cited
  claims against the sources.
- Briefs work best when they repeat: keep one consistent brief style per
  external account, so one client's tasks never read as another client's.
- The runner shells out to a local `pi` agent CLI in headless mode
  (`pi -p --no-session -nc -ns -np --no-mcp -na ...`); pin the output shape in your brief.
