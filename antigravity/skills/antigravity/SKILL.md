---
name: antigravity
disable-model-invocation: true
description: >
  Run Google Antigravity CLI as a headless worker for bounded implementation,
  investigation, planning, or repository review, with Gemini model routing,
  durable liveness artifacts, and exact conversation continuation.
license: MIT
metadata:
  author: Andy Pai
  version: "1.1.0"
---

# Antigravity

Use Antigravity CLI as a headless worker through `scripts/antigravity-run.sh`.
Give it a bounded task, scope, non-goals, proof command, and stop condition. The
parent owns the resulting diff, validation, commit, push, PR, and merge choices.

## Authority and external sharing

Loading this skill or naming Antigravity, Gemini, or `$antigravity` does not
authorize execution. Launch only when the user explicitly asks to run,
delegate, review, or continue work with Antigravity or Gemini through this CLI.

Antigravity sends prompts and workspace context to Google. agy also attaches
content from outside the workspace on every run, which no prompt can prevent:
observed so far are the global rules in `~/.gemini/GEMINI.md`, skill listings
(including personal skills under `~/.agents/skills`), and a user-information
block with the OS and home paths. Before launching, verify that the user
approved the destination, workspace/data scope, purpose, and exclusions. A
standing approval that already covers the task is enough. Carry that scope into
the prompt and stop instead of widening it. Do not claim a repository review if
transfer is blocked or the run did not inspect repository content.

## Run

`<skill-dir>` is the directory holding this `SKILL.md`:

```bash
<skill-dir>/scripts/antigravity-run.sh run \
  --workspace /absolute/path/to/repo \
  --prompt-file /absolute/path/to/task.md
```

`--prompt TEXT` works in place of `--prompt-file` here, in review, and in
`continue.sh`; review takes the same options as run. Other options:
`--timeout SECONDS` (overall deadline, default 2700),
`--stall-timeout SECONDS` (inactivity limit, default 300), and `--dry-run`
(write artifacts without launching agy).

Omit `--model` and `--effort` to use Antigravity's configured defaults. Pass a
model only when the user names one for the run, resolved against `agy models`
(tab-separated `slug<TAB>label`). The runner accepts a listed slug or its base
name (the slug minus a trailing `-low|-medium|-high|-xhigh|-max`) and rejects
anything else before launch. `--effort` takes `low|medium|high|xhigh|max`; the
CLI itself rejects a level the model lacks or a slug/effort conflict.

When the user says "Neon", pass `--model gemini-4-neon`, plus `--effort` only
if they named a level (Neon has no `max`). Neon needs agy 1.5.13 or later.
`gemini-pro-orchestrator-neon` is a separate model; use it only when named.

### Permissions

Antigravity's default agent mode is **Auto**, headless `-p` included, and the
runner passes no mode override. Auto can edit files anywhere, including
outside the workspace, and run shell commands without asking. agy updates
itself, so re-verify this behavior after an upgrade before relying on it.

For a one-off lockdown, pass agy flags after `--`:

- `-- --settings '{"agentMode":""}'`: ask-first. Headless mode cannot ask, so
  every write and every command outside the user's `permissions.allow` rules is
  denied. Reading named files still works.
- `-- --settings '{"agentMode":""}' --mode accept-edits`: in-workspace edits
  allowed; outside-workspace writes and non-allow-listed commands denied.

`continue.sh` does not carry passthrough args; repeat them on each
continuation. `--sandbox` does not auto-allow commands in ask-first mode.

Use `--allow-all` only when the user explicitly authorizes every tool call. It
maps to `--dangerously-skip-permissions`, which also skips Auto's own review of
risky commands.

Before launch, tell the user the objective, the model/effort (or configured
defaults), and the permission posture: Auto edits files anywhere and runs
commands without asking; `--allow-all` additionally skips Auto's review of
risky commands; a lockdown limits it as listed above. Afterwards, report the
`--model` and `--effort` that were passed. The stream does not name the
configured default model, and with a base name and no `--effort` agy picks the
tier without saying which.

## Review

For findings-first review:

```bash
<skill-dir>/scripts/antigravity-run.sh review \
  --workspace /absolute/path/to/repo \
  --prompt-file /absolute/path/to/review-task.md
```

Review covers the whole repository, from its top level, even when
`--workspace` is a subdirectory. It runs agy in a disposable local clone
holding `HEAD`, tracked changes, and non-ignored untracked files. Ignored files
and untracked nested repositories or worktrees are left out (the runner prints
each skipped directory). The clone also carries every local branch and its
objects, unpushed ones included, and the agent can read them. Its `origin`
still fetches from the source repository, but pushing to it is disabled. A
repository with no commits cannot be reviewed, and the run root must be outside
the reviewed repository.

The runner fingerprints the source repository's `HEAD`, tracked diff, and
untracked files before and after and fails the run if they changed. That is
detection, not write containment: in Auto or with `--allow-all` the agent can
still write outside the clone, and refs, config, hooks, and ignored files are
not checked. For an enforced read-only review, add the ask-first lockdown; the
agent then reads named files but tends to try a shell command to list or
search, and that one denial ends the run, so name the files or put the diff in
the prompt.

- Do not put the source repository path in the prompt; it points the agent at
  the live tree instead of the clone.
- Do not edit the source repository while a review runs; change detection will
  fail the run.
- File links in `final.md` point into the clone.

The clone is not external-transfer approval either: repository content still
goes to Google when the agent reads it.

## Liveness and artifacts

`status.json` is the source of truth. Meaningful progress is Antigravity stream
growth or Git-visible content changes in the active run workspace. The runner
terminates its owned process group at the inactivity or overall deadline and
never replays a prompt.

Every run writes `status.json`, `status.env`, `events.jsonl`, `stdout.log`,
`stderr.log`, `runner.log`, `final.md`, `prompt.txt`, `command.txt`,
`preflight.log`, `run.env`, `monitor.sh`, `continue.sh`, workspace baseline,
status, changed files, diff, and source-repository status before and after.

Run directories live under `~/.gemini/antigravity-cli/headless-runs` (or
`--run-root`, or `ANTIGRAVITY_RUNS_DIR`). Nothing deletes them, review clones
included, so remove old ones when you are done with them.

### Background handoff

Start the runner in the background with `--run-dir-file PATH`, keeping `PATH`
outside the workspace: the runner also appends to `PATH.history`. The file
appears once the run has `status.json`, `monitor.sh`, and `continue.sh`; wait
for it, then call `<run-dir>/monitor.sh`. A reused `PATH` is removed at start,
so if the runner exits without writing it, it rejected the arguments; read its
output. The monitor prints nothing until the run is terminal, then one summary
line, and exits with the run's exit code. Reviews have taken 3 to 10 minutes,
so give that call a timeout longer than your tool's default or run it in the
background too. The monitor gives up after 3600 seconds
(`ANTIGRAVITY_MONITOR_TIMEOUT_SECONDS`) and fails if the wrapper dies without a
terminal status. Never rediscover a global latest directory. Raw NDJSON stays
in the artifacts instead of flooding the parent console.

## Continue

```bash
<run-dir>/continue.sh --prompt "Continue the same Antigravity conversation."
```

`continue.sh` takes the runner's options, including `--run-dir-file`. It
resumes the exact `conversation_id` and preserves workspace, model, effort,
agent, `--allow-all`, sandbox, and timeout defaults in a fresh run directory
(not passthrough args). It fails instead of guessing when the prior run has no
conversation ID.

agy silently starts a new conversation when the requested one is not found. The
prompt still runs there, and may edit files, before the runner fails the run,
leaves `final.md` empty, and keeps the requested ID in `status.json` and
`run.env` so nothing resumes the stray conversation. Inspect `workspace.diff`
and `events.jsonl` before re-sending the prompt.

## Failures

The runner performs one preflight and records the installed CLI version and
model-list result without storing credentials. A missing CLI, unavailable
keyring, unauthenticated session, invalid model, denied tool call, timeout, or
non-success result remains non-successful in `status.json`.

A headless permission denial ends the whole turn with exit 0, status
`SUCCESS`, and an empty response. The runner reads `result.denied_actions`,
marks the run failed, and names the denied actions in `result_error`. An agy
`print_timeout` becomes state `timed-out` with exit 124.

Read `references/antigravity-cli.md` for the supported headless flags, event
shape, permission behavior, and artifact details. Treat the worker's final text
as input, not proof; inspect its artifacts and rerun repository gates yourself.
