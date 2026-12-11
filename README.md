# basilisk-isle

A confidentiality firewall for delegating work to external AI agents. You
hold sensitive client and project material, and you want to hand
well-scoped subtasks to cheap external agents. Each task runs in a sealed
pod directory containing exactly the files it is allowed to see, and a
leak scanner greps every staged file against a denylist (client names,
deal names, project codenames) before anything leaves your machine.
Headless, scriptable, one-shot.

The agent never receives anything you did not stage:

- one sealed directory per task, containing only the files you stage into
  it, recreated fresh on every run;
- the agent's working directory pinned to that directory, tools
  allow-listed or write-denied, no session memory between runs;
- a leak scanner that greps every staged file against the denylist before
  the agent is launched;
- staged copies are renamed to neutral basenames; filenames count too.

## Usage

    bin/pod NAME --model provider/agent-id --tools read \
        --system "task brief..." -f file1 -f file2 "the question"

- `NAME` — pod name. The task runs in `pods/NAME/`; stdout+stderr are
  captured to `pods/NAME/out.txt`. The whole `pods/` tree is generated
  output and gitignored.
- `--model` — external agent to run; falls back to `$POD_MODEL`, and one
  of the two is required.
- `--tools` — comma-separated tool allow-list, e.g. `read`. Without it
  the runner only denies bash/edit/write, so the agent can browse but
  cannot touch your disk.
- `--system` — the task brief, sent as the system prompt. Default: work
  only from the provided files, never speculate about the client or
  other projects.
- `-f` — stage a file into the pod (repeatable); copies are renamed to
  their basenames.
- The final argument is the question.

## The leak check

Before anything leaves your machine, the runner greps the staged copies
against a denylist of fixed-string tokens (`share/forbidden.txt`: client
names, deal names, project codenames; one pattern per line, matched
case-insensitively). Any hit aborts the pod with exit 2 and prints the
offending lines. Sanitize or rename before staging; filenames count too.

    cp share/forbidden.txt.example share/forbidden.txt

`share/forbidden.txt` is gitignored — the real tokens are yours.

## Environment

| variable | effect |
|----------|--------|
| `POD_DRY=1` | print the launch command instead of running it (the leak check still fires) |
| `POD_ALLOW=1` | skip the leak check (logged) |
| `POD_FORBIDDEN` | alternate denylist path (default `share/forbidden.txt`) |
| `POD_MODEL` | default external agent when `--model` is omitted |
| `POD_AGENT_DIR` | runner profile directory (default `~/.pi/agent`) |

## Layout

- `bin/pod` — the launcher.
- `bin/wireprobe` — format-conformance probe: run one strict annotation
  brief over two input lists and diff the off-format line count, to check
  that a cheap external agent follows a strict output format before it
  sees staged real work.
- `share/forbidden.txt.example` — template for the denylist.
- `tests/selftest.sh` — the leak check must block a dirty fixture and
  pass a clean one (dry runs, no agent launches).

## Notes

- Treat an external agent's answer as a candidate, not a verdict: verify
  code with your own tests, audits against the code itself, and cited
  claims against the sources.
- Briefs work best when they repeat: keep one consistent brief style per
  external account, so one client's tasks never read as another client's.
- The runner shells out to a local `pi` agent CLI in headless mode
  (`pi -p --no-session ...`); pin the output shape in your brief.
