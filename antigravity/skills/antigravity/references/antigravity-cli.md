# Antigravity CLI runner reference

This reference tracks the contract used by `scripts/antigravity-run.sh`, last
verified live against agy 1.5.19. agy updates itself; re-verify the live CLI
before changing flags or parsers, and after any upgrade.

## Supported command shape

```bash
agy --output-format stream-json --print-timeout 45m -p "prompt"
```

Keep the prompt immediately after `-p`. The installed CLI treats `-p` as a
value-taking flag, so inserting another option between `-p` and the prompt can
turn that option into the prompt and prevent later flags from taking effect.

Antigravity exposes no prompt-file or stdin flag in headless mode. The runner
keeps prompt text out of `command.txt`, but the required `-p` argument can be
visible to other local users with process-inspection privileges while the CLI
runs. Do not place raw secrets in delegated prompts.

Supported routing and continuation flags:

- `--model <slug>`: a slug from `agy models` (tab-separated `slug<TAB>label`)
  or its base name without the effort suffix. Neon (agy 1.5.13+) lists
  `gemini-4-neon-low|medium|high|xhigh` and `gemini-pro-orchestrator-neon`;
  `gemini-4-neon` is accepted alone or with `--effort`. A suffixed slug plus a
  different `--effort` (for example `gemini-4-neon-low --effort high`) is a CLI
  error.
- `--effort low|medium|high|xhigh|max`: reasoning effort. Availability is per
  model (Neon has no `max`); the CLI rejects bad combinations with exit 1 and
  result status `ERROR`.
- `--agent <name>`: exact agent from `agy agents`.
- `--conversation <id>`: resume an exact conversation; works from a different
  cwd. An unknown ID only warns on stderr (`warning: conversation "..." not
  found`), starts a new conversation, and exits 0 with `SUCCESS`.
- `--mode accept-edits|auto|plan`: agent mode for this run.
- `--settings '<json>'`: per-run settings overlay, never saved.
- `--sandbox`: enable terminal sandbox restrictions.
- `--dangerously-skip-permissions`: approve all tool calls for this run.

`--print-timeout` defaults to 0 (unlimited); the runner always passes its own
`--timeout`. The prompt is passed as the final argument after `-p`. Headless
mode uses cached credentials. It exits instead of opening an interactive login
when no terminal is available.

## Stream contract

`stream-json` emits NDJSON:

- `init`: contains `conversation_id`, `cwd`, tools, and any explicitly
  requested model or agent. It has no `model` field when `--model` is omitted.
  `init.permission_mode` reports `request-review` even when Auto is in effect,
  so do not read the permission posture from it.
- `step_update`: contains agent response deltas, tool calls, subagent data, and
  token usage.
- `result`: contains the terminal `status`, `response`, `error`,
  `finished_reason`, `denied_actions`, duration, turn count, and usage.

Terminal statuses are `SUCCESS`, `ERROR`, `CANCELED`, `INTERRUPTED`, `INVALID`,
`WAITING`, and `RUNNING`. Only `SUCCESS` is accepted as a finished run.

The runner stores the raw stream in `events.jsonl` and extracts the final
`result.response` into `final.md`. It takes the conversation ID from `init` or
`result`; on resume, a different returned ID fails the run and the requested ID
stays in `status.json` and `run.env`. `finished_reason: "print_timeout"` (exit
3, status `ERROR`, `AGY_ERROR: {...}` on stderr) becomes state `timed-out`,
exit 124. When `--model` is omitted, report the model as configured default
rather than inventing a slug. On a resumed conversation, `num_turns` and
`duration_seconds` are cumulative for the conversation, not this run.

## Permissions

The default agent mode is **Auto**, headless `-p` included. Auto edits files
anywhere, including outside the workspace, and runs shell commands without
asking. The runner passes no mode override, so the user's configured mode
applies. Settings live in `~/.gemini/antigravity-cli/settings.json`;
`permissions.allow|ask|deny` hold `action(target)` rules (deny, then ask, then
allow).

Per-run lockdown, passed through after `--` (not carried by `continue.sh`):

| agy flags | Writes in workspace | Writes outside | Commands |
| --- | --- | --- | --- |
| none (Auto) | allowed | allowed | allowed |
| `--settings '{"agentMode":""}'` | denied | denied | allow-listed only |
| same plus `--mode accept-edits` | allowed | denied | allow-listed only |
| `--dangerously-skip-permissions` | allowed | allowed | allowed |

Ask-first can still read a named file, but the model tends to try a shell
command to list or search. `--sandbox` does not auto-allow commands in
ask-first mode.

A headless denial ends the whole turn: exit 0, `result.status` `SUCCESS`, empty
`result.response`, and `result.denied_actions` such as
`[{"action":"write_file","display_name":"Edit"}]`. stderr gets a
`jetski: no output produced ...` line, and the denied step's
`tool_info.error.message` starts `permission check failed for ...`. The runner
treats a non-empty `denied_actions` as failure and names the actions in
`result_error`. When the field is absent or empty it falls back to scanning
tool errors and stderr for permission denials.

Review mode runs in a disposable local clone. The clone includes:

- a local clone of the repository's top level: `HEAD` plus every local branch
  and its objects, unpushed ones included, with `origin` still fetching from
  the source repository but its push URL disabled;
- tracked working-tree changes, from a `git diff` that ignores the user's
  `diff.noprefix`, `diff.external`, and textconv settings;
- non-ignored untracked files, minus untracked nested repositories and
  worktrees, which are skipped with an `event=review-skip` line.

Ignored files are deliberately excluded. Setup failures (no Git worktree, no
commits, a failed clone, diff, apply, or copy) end the run before launch with
exit 2 and a `result_error`. The source repository's `HEAD`,
tracked diff, and untracked files are fingerprinted before and after the
review; any change fails the run and is appended to `result_error` even when
another failure already fired. This is detection, not containment: in Auto or
with `--dangerously-skip-permissions` the agent can write outside the clone,
and refs, config, hooks, and ignored files are not checked. Refs stay out of
the fingerprint on purpose: worktrees share refs, so unrelated work would
false-fail the review.

## Artifact contract

- `status.json`, `status.env`: terminal state, health, exit code, conversation,
  routing, workspace, and artifact paths.
- `events.jsonl`, `stdout.log`: the same hard-linked raw NDJSON stream.
- `stderr.log`: CLI diagnostics and permission notices.
- `runner.log`: wrapper lifecycle transitions only.
- `final.md`: the terminal response; empty on failure before a response, on a
  denial, and on a resume that landed in a new conversation.
- `prompt.txt`, `command.txt`, `preflight.log`, `run.env`: reproducibility and
  continuation inputs without credential values.
- `monitor.sh`, `continue.sh`: exact attachment and continuation helpers.
- `workspace-baseline.txt`, `workspace-status.txt`, `workspace.diff`,
  `changed-files.txt`: active-workspace evidence relative to `HEAD` at run
  start, so they include earlier uncommitted work, not only this run's.
- `source-status-before.txt`, `source-status-after.txt`: source-repository
  status, written in every mode.

The monitor has its own finite deadline and fails if the wrapper disappears
without writing a terminal status. Continuation creates a new artifact directory
and never appends to the previous run.

## Official documentation

- Product: https://antigravity.google/product/antigravity-cli
- Headless mode: https://antigravity.google/docs/cli/headless
- Permissions: https://antigravity.google/docs/cli/permissions
- Installation and auth: https://antigravity.google/docs/cli/install
- CLI reference: https://antigravity.google/docs/cli/reference
