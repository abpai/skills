#!/usr/bin/env bash
set -euo pipefail

# Git hooks export repository-local GIT_* variables. They must not redirect the
# fixture repositories or the runner subprocesses back to the caller's repo.
# shellcheck disable=SC2046 # one variable name per word
unset $(git rev-parse --local-env-vars)
# Fixtures must not depend on the caller's global or system Git config (for
# example commit signing).
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

if [[ "${ANTIGRAVITY_RUNNER_GIT_ENV_PROBE:-}" == "1" ]]; then
  [[ -z "${GIT_DIR+x}" && -z "${GIT_INDEX_FILE+x}" && -z "${GIT_WORK_TREE+x}" ]]
  exit
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
ANTIGRAVITY_RUN="$ROOT_DIR/antigravity/skills/antigravity/scripts/antigravity-run.sh"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/antigravity-runner.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() { echo "[FAIL] $*" >&2; exit 1; }
pass() { echo "[OK] $*"; }
assert_contains() { grep -F -- "$2" "$1" >/dev/null || fail "expected $1 to contain: $2"; }
assert_not_contains() { if grep -F -- "$2" "$1" >/dev/null; then fail "expected $1 not to contain: $2"; fi; }

extract_run_dir() {
  local path="$1" run_dir
  run_dir="$(grep -o 'run_dir=[^ ]*' "$path" | tail -1 | cut -d= -f2-)"
  run_dir="${run_dir#\'}"; run_dir="${run_dir%\'}"
  [[ -n "$run_dir" ]] || fail "could not extract run_dir from $path"
  printf '%s\n' "$run_dir"
}

setup_workspace() {
  local workspace="$1"
  mkdir -p "$workspace"
  git -C "$workspace" init -q
  git -C "$workspace" config user.email test@example.com
  git -C "$workspace" config user.name "Antigravity Test"
  printf 'base\n' > "$workspace/tracked.txt"
  git -C "$workspace" add tracked.txt
  git -C "$workspace" commit -qm fixture
}

test_entrypoint_ignores_inherited_git_context() {
  local parent="$TMP_DIR/inherited-git-parent"
  mkdir -p "$parent"
  git -C "$parent" init -q
  git -C "$parent" config core.bare false

  GIT_DIR="$parent/.git" \
    GIT_INDEX_FILE="$parent/.git/index" \
    GIT_WORK_TREE="$parent" \
    ANTIGRAVITY_RUNNER_GIT_ENV_PROBE=1 \
    "$0"

  [[ "$(git -C "$parent" config --bool core.bare)" == "false" ]] ||
    fail "runner test entrypoint changed the inherited repository's core.bare setting"
  pass "Runner test entrypoint clears inherited Git context"
}

FAKEBIN="$TMP_DIR/fakebin"
mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/agy" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Mimics agy 1.5.19 headless shapes: tab-separated `agy models`, no init model
# without --model, result.denied_actions, print_timeout, and an unknown
# --conversation that starts a new conversation with only a stderr warning.
if [[ "${1:-}" == "--version" ]]; then
  echo "agy fake 1.5.19"
  exit 0
fi
if [[ "${1:-}" == "models" ]]; then
  if [[ "${FAKE_AGY_MODELS_FAIL:-}" == "1" ]]; then
    printf 'gemini-4-neon-high\tstale output\n'
    exit 9
  fi
  printf 'gemini-4-neon-low\tGemini 4 Neon (Low)\n'
  printf 'gemini-4-neon-medium\tGemini 4 Neon (Medium)\n'
  printf 'gemini-4-neon-high\tGemini 4 Neon (High)\n'
  printf 'gemini-4-neon-xhigh\tGemini 4 Neon (XHigh)\n'
  printf 'gemini-pro-orchestrator-neon\tOrchestrator (Neon)\n'
  exit 0
fi
if [[ "${1:-}" == "agents" ]]; then
  printf 'reviewer\n'
  exit 0
fi

conversation="agy-conversation-123"
model=""
effort=""
previous=""
prompt=""
print_value=""
for arg in "$@"; do
  case "$previous" in
    --conversation) conversation="$arg" ;;
    --model) model="$arg" ;;
    --effort) effort="$arg" ;;
    -p|--print|--prompt) print_value="$arg" ;;
  esac
  previous="$arg"
  prompt="$arg"
done
[[ "$print_value" == "$prompt" ]] || { echo "-p did not receive the final prompt" >&2; exit 64; }
[[ -z "${FAKE_AGY_ARGV_FILE:-}" ]] || printf '%s\n' "$*" > "$FAKE_AGY_ARGV_FILE"
[[ -z "${FAKE_AGY_PROMPT_FILE:-}" ]] || printf '%s' "$prompt" > "$FAKE_AGY_PROMPT_FILE"
[[ -z "${FAKE_AGY_CWD_FILE:-}" ]] || pwd > "$FAKE_AGY_CWD_FILE"
if [[ "${FAKE_AGY_UNKNOWN_CONVERSATION:-}" == "1" ]]; then
  echo "warning: conversation \"$conversation\" not found" >&2
  conversation="agy-conversation-new-999"
fi

if [[ "${FAKE_AGY_HANG:-}" == "1" ]]; then
  trap '' TERM
  while :; do sleep 1; done
fi
if [[ -n "${FAKE_AGY_MUTATE_FILE:-}" ]]; then
  printf 'changed by Antigravity\n' > "$FAKE_AGY_MUTATE_FILE"
fi
if [[ -n "${FAKE_AGY_MUTATE_SOURCE_FILE:-}" ]]; then
  printf 'source changed during review\n' > "$FAKE_AGY_MUTATE_SOURCE_FILE"
fi
if [[ "${FAKE_AGY_MUTATE_CWD:-}" == "1" ]]; then
  printf 'changed inside isolated review\n' > tracked.txt
fi

printf '{"event":"init","conversation_id":"%s","init":{"cwd":"%s"' "$conversation" "$PWD"
[[ -z "$model" ]] || printf ',"model":"%s"' "$model"
printf '}}\n'
if [[ "${FAKE_AGY_HANG_AFTER_INIT:-}" == "1" ]]; then
  trap '' TERM
  while :; do sleep 1; done
fi
printf '{"event":"step_update","step_update":{"conversation_id":"%s","step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"fake progress"}}\n' "$conversation"
if [[ "${FAKE_AGY_STREAM_PERMISSION_DENIAL:-}" == "1" ]]; then
  printf '{"event":"step_update","step_update":{"conversation_id":"%s","step_index":2,"state":"DONE","step_type":"tool","tool_name":"run_command","tool_info":{"error":{"type":"TOOL_ERROR","message":"permission denied for command(test)"}}}}\n' "$conversation"
fi
if [[ "${FAKE_AGY_PERMISSION_DENIAL:-}" == "1" ]]; then
  echo "permission required but unavailable in headless mode" >&2
fi
if [[ "${FAKE_AGY_PRINT_TIMEOUT:-}" == "1" ]]; then
  echo 'AGY_ERROR: {"code":"print_timeout","message":"print timeout exceeded"}' >&2
  printf '{"event":"result","result":{"conversation_id":"%s","status":"ERROR","response":"","finished_reason":"print_timeout","duration_seconds":1,"num_turns":1}}\n' "$conversation"
  exit 3
fi
if [[ -n "${FAKE_AGY_DENIED_ACTION:-}" ]]; then
  # One denial ends the turn: exit 0, SUCCESS, empty response, denied_actions.
  printf '{"event":"step_update","step_update":{"conversation_id":"%s","step_index":2,"state":"DONE","step_type":"tool","tool_info":{"error":{"message":"permission check failed for %s: user denied permission (headless)"}}}}\n' "$conversation" "$FAKE_AGY_DENIED_ACTION"
  echo "jetski: no output produced — a tool required the \"$FAKE_AGY_DENIED_ACTION\" permission that headless mode cannot prompt for, so it was auto-denied." >&2
  printf '{"event":"result","result":{"conversation_id":"%s","status":"SUCCESS","response":"","denied_actions":[{"action":"%s","display_name":"%s"}],"duration_seconds":1,"num_turns":1}}\n' "$conversation" "$FAKE_AGY_DENIED_ACTION" "${FAKE_AGY_DENIED_DISPLAY:-Edit}"
  exit 0
fi
status="${FAKE_AGY_RESULT_STATUS:-SUCCESS}"
error=""
[[ "$status" == "SUCCESS" ]] || error=",\"error\":\"fake failure\""
[[ "${FAKE_AGY_EMPTY_DENIED_ACTIONS:-}" != "1" ]] || error="$error,\"denied_actions\":[]"
printf '{"event":"result","result":{"conversation_id":"%s","status":"%s","response":"fake antigravity final\\n"%s,"duration_seconds":1,"num_turns":1}}\n' "$conversation" "$status" "$error"
EOF
chmod +x "$FAKEBIN/agy"

test_success_artifacts_and_resume() {
  local workspace="$TMP_DIR/success-workspace"
  local prompt="$TMP_DIR/prompt.txt"
  local prompt_capture="$TMP_DIR/prompt-capture.txt"
  local argv_capture="$TMP_DIR/argv.txt"
  local pointer="$TMP_DIR/run-dir.txt"
  local output="$TMP_DIR/success-output.txt"
  local continue_output="$TMP_DIR/continue-output.txt"
  setup_workspace "$workspace"
  printf 'bounded secret prompt\n' > "$prompt"

  FAKE_AGY_PROMPT_FILE="$prompt_capture" FAKE_AGY_ARGV_FILE="$argv_capture" \
    FAKE_AGY_MUTATE_FILE="$workspace/tracked.txt" ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run \
      --workspace "$workspace" \
      --run-root "$TMP_DIR/runs" \
      --run-dir-file "$pointer" \
      --prompt-file "$prompt" \
      --model gemini-4-neon-high \
      --effort high \
      --allow-all \
      --sandbox \
      --heartbeat 1 \
      --timeout 10 \
      > "$output" 2>&1

  local run_dir
  run_dir="$(extract_run_dir "$output")"
  [[ "$(cat "$pointer")" == "$run_dir" ]] || fail "run-dir pointer mismatch"
  assert_contains "$run_dir/status.json" '"state": "finished"'
  assert_contains "$run_dir/status.json" '"conversation_id": "agy-conversation-123"'
  assert_contains "$run_dir/status.json" '"model": "gemini-4-neon-high"'
  assert_contains "$run_dir/status.json" '"result_status": "SUCCESS"'
  assert_contains "$run_dir/final.md" 'fake antigravity final'
  assert_contains "$run_dir/workspace.diff" 'changed by Antigravity'
  assert_contains "$run_dir/command.txt" '--dangerously-skip-permissions'
  assert_contains "$run_dir/command.txt" '--sandbox'
  assert_not_contains "$run_dir/command.txt" 'bounded secret prompt'
  # The CLI's configured agent mode applies; the runner adds no mode override.
  assert_not_contains "$run_dir/command.txt" '--mode '
  assert_not_contains "$run_dir/command.txt" 'agentMode'
  cmp "$prompt" "$prompt_capture" >/dev/null || fail "prompt transport changed content"
  assert_not_contains "$output" '"event":"init"'
  bash "$run_dir/monitor.sh" > "$TMP_DIR/monitor.txt"
  assert_contains "$TMP_DIR/monitor.txt" 'monitor=done state=finished'

  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$run_dir/continue.sh" \
    --prompt 'continue exact conversation' \
    --dry-run \
    > "$continue_output" 2>&1
  local continue_dir
  continue_dir="$(extract_run_dir "$continue_output")"
  assert_contains "$continue_dir/command.txt" '--conversation agy-conversation-123'
  assert_contains "$continue_dir/command.txt" '--model gemini-4-neon-high'
  assert_contains "$continue_dir/command.txt" '--dangerously-skip-permissions'
  pass "Antigravity runner writes artifacts and resumes exact routing and authority"
}

test_review_isolation() {
  local workspace="$TMP_DIR/review-workspace-source"
  local output="$TMP_DIR/review-output.txt"
  local cwd_capture="$TMP_DIR/review-cwd.txt"
  setup_workspace "$workspace"
  printf 'source change\n' > "$workspace/tracked.txt"
  printf 'untracked review context\n' > "$workspace/context.txt"

  FAKE_AGY_CWD_FILE="$cwd_capture" FAKE_AGY_MUTATE_CWD=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" review \
      --workspace "$workspace" \
      --run-root "$TMP_DIR/review-runs" \
      --prompt 'findings first' \
      --heartbeat 1 \
      --timeout 10 \
      > "$output" 2>&1

  local run_dir review_cwd
  run_dir="$(extract_run_dir "$output")"
  review_cwd="$(cat "$cwd_capture")"
  local expected_review_cwd
  expected_review_cwd="$(cd "$run_dir/review-workspace" && pwd -P)"
  [[ "$review_cwd" == "$expected_review_cwd" ]] || fail "review did not run in isolated clone (expected $expected_review_cwd, got $review_cwd)"
  [[ "$(cat "$workspace/tracked.txt")" == 'source change' ]] || fail "source workspace was mutated"
  [[ -f "$review_cwd/context.txt" ]] || fail "untracked review context missing from clone"
  assert_contains "$run_dir/status.json" '"review_isolated": true'
  assert_contains "$run_dir/status.json" '"state": "finished"'
  cmp "$run_dir/source-status-before.txt" "$run_dir/source-status-after.txt" >/dev/null || fail "source status drifted during review"

  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$run_dir/continue.sh" \
    --prompt 'continue review' --dry-run > "$TMP_DIR/review-continue.txt" 2>&1
  local continue_dir
  continue_dir="$(extract_run_dir "$TMP_DIR/review-continue.txt")"
  assert_contains "$continue_dir/status.json" '"review_isolated": true'
  pass "Review mode isolates writes and preserves tracked and untracked context"
}

test_permission_denial_fails_closed() {
  local workspace="$TMP_DIR/denial-workspace"
  local output="$TMP_DIR/denial-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_PERMISSION_DENIAL=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/denial-runs" \
      --prompt 'run a denied command' --heartbeat 1 --timeout 10 > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "permission denial should exit 1, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"state": "failed"'
  assert_contains "$run_dir/status.json" '"denial_count": 1'
  pass "Headless permission denials fail closed even after a SUCCESS result"
}

test_non_success_result_fails_closed() {
  local workspace="$TMP_DIR/error-workspace"
  local output="$TMP_DIR/error-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_RESULT_STATUS=ERROR ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/error-runs" \
      --prompt 'fail the task' --heartbeat 1 --timeout 10 > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "ERROR result should exit 1, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"result_status": "ERROR"'
  assert_contains "$run_dir/status.json" '"result_error": "fake failure"'
  pass "Non-success Antigravity results fail closed"
}

test_stall_terminates_process_group() {
  local workspace="$TMP_DIR/stall-workspace"
  local output="$TMP_DIR/stall-output.txt"
  setup_workspace "$workspace"
  set +e
  ANTIGRAVITY_TERM_GRACE_SECONDS=1 FAKE_AGY_HANG=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/stall-runs" \
      --prompt 'hang' --heartbeat 1 --stall-timeout 1 --timeout 10 > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "124" ]] || fail "stalled run should exit 124, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"state": "stalled"'
  pass "Silent Antigravity runs terminate at the inactivity boundary"
}

test_unknown_model_is_rejected_before_spawn() {
  local workspace="$TMP_DIR/model-workspace"
  local output="$TMP_DIR/model-output.txt"
  setup_workspace "$workspace"
  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run \
    --workspace "$workspace" --run-root "$TMP_DIR/model-runs" --prompt hi \
    --model gemini-made-up > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "2" ]] || fail "unknown model should exit 2, got $code"
  assert_contains "$output" 'unknown --model gemini-made-up'
  pass "Unknown model slugs are rejected before launch"
}

test_direct_conversation_is_preserved() {
  local workspace="$TMP_DIR/direct-conversation-workspace"
  local output="$TMP_DIR/direct-conversation-output.txt"
  setup_workspace "$workspace"
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run \
    --workspace "$workspace" --run-root "$TMP_DIR/direct-conversation-runs" \
    --prompt continue --conversation direct-conversation-456 > "$output" 2>&1
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/command.txt" '--conversation direct-conversation-456'
  assert_contains "$run_dir/status.json" '"conversation_id": "direct-conversation-456"'
  pass "Direct run --conversation preserves the exact conversation"
}

test_preflight_failures_publish_terminal_status() {
  local workspace="$TMP_DIR/preflight-workspace"
  local output="$TMP_DIR/preflight-output.txt"
  local pointer="$TMP_DIR/preflight.pointer"
  setup_workspace "$workspace"
  set +e
  ANTIGRAVITY_BIN="$TMP_DIR/missing-agy" "$ANTIGRAVITY_RUN" run \
    --workspace "$workspace" --run-root "$TMP_DIR/preflight-runs" \
    --run-dir-file "$pointer" --prompt hi > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "127" ]] || fail "missing CLI should exit 127, got $code"
  local run_dir
  run_dir="$(cat "$pointer")"
  assert_contains "$run_dir/status.json" '"state": "failed"'
  [[ -x "$run_dir/monitor.sh" ]] || fail "preflight failure did not publish monitor"
  set +e
  "$run_dir/monitor.sh" > "$TMP_DIR/preflight-monitor.txt" 2>&1
  local monitor_code=$?
  set -e
  [[ "$monitor_code" == "127" ]] || fail "preflight monitor should exit 127, got $monitor_code"

  set +e
  FAKE_AGY_MODELS_FAIL=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run \
    --workspace "$workspace" --run-root "$TMP_DIR/model-probe-runs" \
    --prompt hi --model gemini-4-neon-high > "$TMP_DIR/model-probe-output.txt" 2>&1
  local model_code=$?
  set -e
  [[ "$model_code" == "2" ]] || fail "failed model probe should exit 2, got $model_code"
  local model_run_dir
  model_run_dir="$(extract_run_dir "$TMP_DIR/model-probe-output.txt")"
  assert_contains "$model_run_dir/status.json" '"state": "failed"'
  pass "Preflight failures publish terminal status and finite monitors"
}

test_stream_denial_fails_closed() {
  local workspace="$TMP_DIR/stream-denial-workspace"
  local output="$TMP_DIR/stream-denial-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_STREAM_PERMISSION_DENIAL=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/stream-denial-runs" \
      --prompt denied > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "stream denial should exit 1, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"denial_count": 1'
  pass "Permission denials in stream tool errors fail closed"
}

test_hard_timeout() {
  local workspace="$TMP_DIR/hard-timeout-workspace"
  local output="$TMP_DIR/hard-timeout-output.txt"
  setup_workspace "$workspace"
  set +e
  ANTIGRAVITY_TERM_GRACE_SECONDS=1 FAKE_AGY_HANG=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/hard-timeout-runs" \
      --prompt hang --heartbeat 1 --stall-timeout 0 --timeout 1 > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "124" ]] || fail "hard timeout should exit 124, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"state": "timed-out"'
  pass "Overall deadlines terminate active Antigravity runs"
}

test_review_source_drift_fails_closed() {
  local workspace="$TMP_DIR/source-drift-workspace"
  local output="$TMP_DIR/source-drift-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_MUTATE_SOURCE_FILE="$workspace/tracked.txt" ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" review --workspace "$workspace" --run-root "$TMP_DIR/source-drift-runs" \
      --prompt review > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "source drift should exit 1, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" 'source workspace changed during review'
  pass "Review mode fails when the source workspace changes"
}

test_signal_preserves_conversation_for_continue() {
  local workspace="$TMP_DIR/signal-workspace"
  local output="$TMP_DIR/signal-output.txt"
  local pointer="$TMP_DIR/signal.pointer"
  setup_workspace "$workspace"
  ANTIGRAVITY_TERM_GRACE_SECONDS=1 FAKE_AGY_HANG_AFTER_INIT=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/signal-runs" \
      --run-dir-file "$pointer" --prompt interrupt --heartbeat 1 --timeout 30 > "$output" 2>&1 &
  local wrapper_pid=$!
  local attempt run_dir=""
  for ((attempt=0; attempt<50; attempt++)); do
    [[ -f "$pointer" ]] && run_dir="$(cat "$pointer")"
    if [[ -n "$run_dir" && -s "$run_dir/events.jsonl" ]]; then break; fi
    sleep 0.1
  done
  [[ -n "$run_dir" && -s "$run_dir/events.jsonl" ]] || fail "signal fixture never emitted init event"
  kill -TERM "$wrapper_pid"
  set +e
  wait "$wrapper_pid"
  local code=$?
  set -e
  [[ "$code" == "143" ]] || fail "interrupted wrapper should exit 143, got $code"
  assert_contains "$run_dir/status.json" '"state": "interrupted"'
  assert_contains "$run_dir/status.json" '"conversation_id": "agy-conversation-123"'
  assert_contains "$run_dir/run.env" 'CONVERSATION_ID=agy-conversation-123'
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$run_dir/continue.sh" --prompt continue --dry-run > "$TMP_DIR/signal-continue.txt" 2>&1
  local continue_dir
  continue_dir="$(extract_run_dir "$TMP_DIR/signal-continue.txt")"
  assert_contains "$continue_dir/command.txt" '--conversation agy-conversation-123'
  pass "Signals preserve emitted conversation IDs for exact continuation"
}

test_neon_base_model_and_extended_effort() {
  local workspace="$TMP_DIR/neon-workspace"
  local argv="$TMP_DIR/neon-argv.txt"
  setup_workspace "$workspace"
  FAKE_AGY_ARGV_FILE="$argv" ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run \
    --workspace "$workspace" --run-root "$TMP_DIR/neon-runs" --prompt hi \
    --model gemini-4-neon --effort xhigh > "$TMP_DIR/neon.txt" 2>&1
  assert_contains "$argv" '--model gemini-4-neon --effort xhigh'

  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/neon-runs" --prompt hi --effort max --dry-run > "$TMP_DIR/neon-max.txt" 2>&1
  assert_contains "$(extract_run_dir "$TMP_DIR/neon-max.txt")/command.txt" '--effort max'

  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/neon-runs" --prompt hi --model gemini-4-neon-max > "$TMP_DIR/neon-bad.txt" 2>&1
  local code=$?
  set -e
  [[ "$code" == "2" ]] || fail "unlisted gemini-4-neon-max should exit 2, got $code"
  pass "Neon base model names and xhigh/max effort pass preflight"
}

test_structured_denied_actions_fail_closed() {
  local workspace="$TMP_DIR/denied-actions-workspace"
  local output="$TMP_DIR/denied-actions-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_DENIED_ACTION=write_file FAKE_AGY_DENIED_DISPLAY=Edit ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/denied-actions-runs" \
      --prompt 'edit something' > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "denied_actions should exit 1, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"state": "failed"'
  assert_contains "$run_dir/status.json" '"result_status": "SUCCESS"'
  # The structured field wins: stderr and step heuristics are not double counted.
  assert_contains "$run_dir/status.json" '"denial_count": 1'
  assert_contains "$run_dir/status.json" 'write_file (Edit)'
  pass "result.denied_actions fails the run and names the denied action"
}

test_print_timeout_is_timed_out() {
  local workspace="$TMP_DIR/print-timeout-workspace"
  local output="$TMP_DIR/print-timeout-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_PRINT_TIMEOUT=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/print-timeout-runs" \
      --prompt slow > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "124" ]] || fail "print_timeout should exit 124, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"state": "timed-out"'
  pass "agy print_timeout maps to timed-out"
}

test_resume_into_new_conversation_fails() {
  local workspace="$TMP_DIR/stray-conversation-workspace"
  local output="$TMP_DIR/stray-conversation-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_UNKNOWN_CONVERSATION=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" resume \
    --workspace "$workspace" --run-root "$TMP_DIR/stray-conversation-runs" \
    --conversation missing-conversation --prompt continue > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "resume into a new conversation should exit 1, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"state": "failed"'
  assert_contains "$run_dir/status.json" '"conversation_id": "missing-conversation"'
  assert_contains "$run_dir/status.json" 'agy-conversation-new-999'
  assert_contains "$run_dir/run.env" 'CONVERSATION_ID=missing-conversation'
  assert_not_contains "$run_dir/run.env" 'CONVERSATION_ID=agy-conversation-new-999'
  [[ ! -s "$run_dir/final.md" ]] || fail "stray conversation response must not stay in final.md"
  assert_contains "$output" 'stderr| warning: conversation "missing-conversation" not found'
  pass "Resume that lands in a different conversation fails and keeps the requested id"
}

test_monitor_detects_dead_wrapper_with_empty_fields() {
  local workspace="$TMP_DIR/monitor-dead-workspace"
  setup_workspace "$workspace"
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/monitor-dead-runs" --prompt hi --dry-run > "$TMP_DIR/monitor-dead.txt" 2>&1
  local run_dir dead_pid
  run_dir="$(extract_run_dir "$TMP_DIR/monitor-dead.txt")"
  sleep 0 & dead_pid=$!
  wait "$dead_pid"
  # A fresh run's status: no exit code, conversation, or model yet.
  python3 - "$run_dir/status.json" "$dead_pid" <<'PY'
import json, sys
path, pid = sys.argv[1], int(sys.argv[2])
data = json.load(open(path))
data.update(state="running", health="active", exit_code=None, conversation_id="", model="", wrapper_pid=pid)
open(path, "w").write(json.dumps(data))
PY
  set +e
  ANTIGRAVITY_MONITOR_POLL_SECONDS=0.1 ANTIGRAVITY_MONITOR_TIMEOUT_SECONDS=5 \
    "$run_dir/monitor.sh" > "$TMP_DIR/monitor-dead-out.txt" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "monitor of a dead wrapper should exit 1, got $code"
  assert_contains "$TMP_DIR/monitor-dead-out.txt" 'monitor=abandoned'
  pass "monitor.sh detects a dead wrapper while conversation and model are empty"
}

test_model_preflight_treats_model_as_literal() {
  local workspace="$TMP_DIR/model-literal-workspace"
  setup_workspace "$workspace"
  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/model-literal-runs" --prompt hi --model -egemini-4-neon-high \
    > "$TMP_DIR/model-literal.txt" 2>&1
  local code=$?
  set -e
  [[ "$code" == "2" ]] || fail "option-like --model should be rejected with exit 2, got $code"
  pass "Model preflight matches the model name literally"
}

test_empty_denied_actions_falls_back_to_heuristics() {
  local workspace="$TMP_DIR/empty-denied-workspace"
  local output="$TMP_DIR/empty-denied-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_EMPTY_DENIED_ACTIONS=1 FAKE_AGY_PERMISSION_DENIAL=1 ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" run --workspace "$workspace" --run-root "$TMP_DIR/empty-denied-runs" \
      --prompt denied > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "empty denied_actions with a stderr denial should exit 1, got $code"
  assert_contains "$(extract_run_dir "$output")/status.json" '"denial_count": 1'
  pass "An empty denied_actions list falls back to the denial heuristics"
}

test_review_source_change_reported_with_other_failure() {
  local workspace="$TMP_DIR/source-drift-error-workspace"
  local output="$TMP_DIR/source-drift-error-output.txt"
  setup_workspace "$workspace"
  set +e
  FAKE_AGY_RESULT_STATUS=ERROR FAKE_AGY_MUTATE_SOURCE_FILE="$workspace/tracked.txt" ANTIGRAVITY_BIN="$FAKEBIN/agy" \
    "$ANTIGRAVITY_RUN" review --workspace "$workspace" --run-root "$TMP_DIR/source-drift-error-runs" \
      --prompt review > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "1" ]] || fail "failed review with source drift should exit 1, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" 'fake failure'
  assert_contains "$run_dir/status.json" 'source workspace changed during review'
  pass "Source changes are reported alongside earlier review failures"
}

test_review_clone_cannot_push_to_source() {
  local workspace="$TMP_DIR/review-push-workspace"
  local cwd_capture="$TMP_DIR/review-push-cwd.txt"
  setup_workspace "$workspace"
  FAKE_AGY_CWD_FILE="$cwd_capture" ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" review \
    --workspace "$workspace" --run-root "$TMP_DIR/review-push-runs" --prompt review \
    > "$TMP_DIR/review-push.txt" 2>&1
  local clone
  clone="$(cat "$cwd_capture")"
  [[ "$(git -C "$clone" remote get-url origin)" == "$(cd "$workspace" && pwd -P)" ]] || fail "review clone lost its fetch url"
  local ssh_marker="$TMP_DIR/review-push-ssh-invoked"
  if GIT_SSH_COMMAND="touch '$ssh_marker'; false" \
    git -C "$clone" push -q origin HEAD:refs/heads/pushed-from-review > /dev/null 2>&1; then
    fail "review clone could push to the source repository"
  fi
  [[ ! -e "$ssh_marker" ]] || fail "disabled push url still invoked ssh"
  if git -C "$workspace" rev-parse -q --verify refs/heads/pushed-from-review > /dev/null; then
    fail "source repository received a ref from the review clone"
  fi
  pass "Review clone keeps fetch from origin but cannot push to it"
}

test_run_dir_file_published_before_source_fingerprint() {
  local workspace="$TMP_DIR/pointer-early-workspace"
  local pointer="$TMP_DIR/pointer-early/run-dir.txt"
  local shim="$TMP_DIR/pointer-early-bin"
  local probe="$TMP_DIR/pointer-early-probe.txt"
  setup_workspace "$workspace"
  printf 'untracked\n' > "$workspace/untracked.txt"
  # Hashing untracked files is the slow part of the source fingerprint; record
  # whether the pointer already exists when it starts.
  mkdir -p "$shim"
  cat > "$shim/git" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *" hash-object "* ]]; then
  if [[ -e "$pointer" ]]; then echo yes >> "$probe"; else echo no >> "$probe"; fi
fi
exec $(command -v git) "\$@"
EOF
  chmod +x "$shim/git"
  PATH="$shim:$PATH" ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/pointer-early-runs" --run-dir-file "$pointer" --prompt hi \
    > "$TMP_DIR/pointer-early.txt" 2>&1
  [[ "$(head -1 "$probe")" == "yes" ]] || fail "run-dir file was published after the source fingerprint"
  pass "--run-dir-file is published before the source fingerprint"
}

test_rejected_run_clears_reused_pointer() {
  local workspace="$TMP_DIR/pointer-reuse-workspace"
  local pointer="$TMP_DIR/pointer-reuse/run-dir.txt"
  setup_workspace "$workspace"
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/pointer-reuse-runs" --run-dir-file "$pointer" --prompt hi \
    > "$TMP_DIR/pointer-reuse-1.txt" 2>&1
  [[ -s "$pointer" ]] || fail "first run did not publish the pointer"
  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/pointer-reuse-runs" --run-dir-file "$pointer" --prompt hi --effort ultra \
    > "$TMP_DIR/pointer-reuse-2.txt" 2>&1
  local code=$?
  set -e
  [[ "$code" == "2" ]] || fail "invalid --effort should exit 2, got $code"
  [[ ! -e "$pointer" ]] || fail "rejected run left the previous run in the pointer"
  pass "A rejected run removes a reused --run-dir-file"
}

test_prompt_file_accepts_pipes() {
  local workspace="$TMP_DIR/prompt-pipe-workspace"
  local capture="$TMP_DIR/prompt-pipe-capture.txt"
  setup_workspace "$workspace"
  FAKE_AGY_PROMPT_FILE="$capture" ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run \
    --workspace "$workspace" --run-root "$TMP_DIR/prompt-pipe-runs" \
    --prompt-file <(printf 'prompt from a pipe\n') > "$TMP_DIR/prompt-pipe.txt" 2>&1 ||
    fail "--prompt-file from process substitution failed: $(tail -3 "$TMP_DIR/prompt-pipe.txt")"
  assert_contains "$capture" 'prompt from a pipe'
  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/prompt-pipe-runs" --prompt-file "$workspace" > "$TMP_DIR/prompt-dir.txt" 2>&1
  local code=$?
  set -e
  [[ "$code" == "2" ]] || fail "directory --prompt-file should exit 2, got $code"
  pass "--prompt-file accepts pipes and rejects directories"
}

test_review_rejects_run_dir_inside_repository() {
  local workspace="$TMP_DIR/review-inside-workspace"
  local output="$TMP_DIR/review-inside.txt"
  setup_workspace "$workspace"
  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" review --workspace "$workspace" \
    --run-root "$workspace/.antigravity-runs" --prompt review > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "2" ]] || fail "review with a run root inside the repository should exit 2, got $code"
  assert_contains "$output" 'inside the reviewed repository'
  [[ ! -e "$workspace/.antigravity-runs" ]] || fail "rejected review created its run root inside the repository"
  pass "Review rejects a run directory inside the reviewed repository"
}

test_monitor_rereads_status_when_wrapper_exits() {
  local workspace="$TMP_DIR/monitor-race-workspace"
  local shim="$TMP_DIR/monitor-race-bin"
  setup_workspace "$workspace"
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/monitor-race-runs" --prompt hi > "$TMP_DIR/monitor-race.txt" 2>&1
  local run_dir dead_pid
  run_dir="$(extract_run_dir "$TMP_DIR/monitor-race.txt")"
  cp "$run_dir/status.json" "$TMP_DIR/monitor-race-terminal.json"
  sleep 0 & dead_pid=$!
  wait "$dead_pid"
  python3 - "$run_dir/status.json" "$dead_pid" <<'PY'
import json, sys
path, pid = sys.argv[1], int(sys.argv[2])
data = json.load(open(path))
data.update(state="running", health="active", exit_code=None, wrapper_pid=pid)
open(path, "w").write(json.dumps(data))
PY
  # The wrapper writes its terminal status and exits right after the monitor's
  # first status read: a python3 shim swaps in the terminal status once.
  mkdir -p "$shim"
  cat > "$shim/python3" <<EOF
#!/usr/bin/env bash
$(command -v python3) "\$@"; rc=\$?
if [[ ! -e "$TMP_DIR/monitor-race-swapped" ]]; then
  cp "$TMP_DIR/monitor-race-terminal.json" "$run_dir/status.json"
  : > "$TMP_DIR/monitor-race-swapped"
fi
exit \$rc
EOF
  chmod +x "$shim/python3"
  set +e
  PATH="$shim:$PATH" ANTIGRAVITY_MONITOR_POLL_SECONDS=0.1 ANTIGRAVITY_MONITOR_TIMEOUT_SECONDS=5 \
    "$run_dir/monitor.sh" > "$TMP_DIR/monitor-race-out.txt" 2>&1
  local code=$?
  set -e
  [[ "$code" == "0" ]] || fail "monitor should report the terminal status, got exit $code: $(cat "$TMP_DIR/monitor-race-out.txt")"
  assert_contains "$TMP_DIR/monitor-race-out.txt" 'monitor=done state=finished'
  pass "monitor.sh re-reads status before calling a dead wrapper abandoned"
}

test_run_dir_file_waits_for_status() {
  local workspace="$TMP_DIR/pointer-workspace"
  local pointer="$TMP_DIR/pointer-dir/run-dir.txt"
  setup_workspace "$workspace"
  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/pointer-runs" --run-dir-file "$pointer" \
    --prompt-file "$TMP_DIR/no-such-prompt.md" > "$TMP_DIR/pointer.txt" 2>&1
  local code=$?
  set -e
  [[ "$code" != "0" ]] || fail "unreadable --prompt-file should fail"
  [[ ! -e "$pointer" ]] || fail "run-dir file was published for a run without status.json"
  pass "--run-dir-file is not published before the run has status and helpers"
}

test_review_subdirectory_workspace() {
  local workspace="$TMP_DIR/review-subdir-workspace"
  local cwd_capture="$TMP_DIR/review-subdir-cwd.txt"
  setup_workspace "$workspace"
  mkdir -p "$workspace/sub"
  printf 'nested\n' > "$workspace/sub/file.txt"
  git -C "$workspace" add sub/file.txt
  git -C "$workspace" commit -qm sub
  FAKE_AGY_CWD_FILE="$cwd_capture" ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" review \
    --workspace "$workspace/sub" --run-root "$TMP_DIR/review-subdir-runs" --prompt review \
    > "$TMP_DIR/review-subdir.txt" 2>&1
  local run_dir
  run_dir="$(extract_run_dir "$TMP_DIR/review-subdir.txt")"
  assert_contains "$run_dir/status.json" '"state": "finished"'
  [[ -f "$(cat "$cwd_capture")/tracked.txt" ]] || fail "review did not run at the repository top level"
  pass "Review of a subdirectory reviews the whole repository"
}

test_review_ignores_user_diff_config() {
  local workspace="$TMP_DIR/review-diffcfg-workspace"
  local cwd_capture="$TMP_DIR/review-diffcfg-cwd.txt"
  setup_workspace "$workspace"
  git -C "$workspace" config diff.noprefix true
  git -C "$workspace" config diff.external false
  printf 'uncommitted\n' > "$workspace/tracked.txt"
  FAKE_AGY_CWD_FILE="$cwd_capture" ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" review \
    --workspace "$workspace" --run-root "$TMP_DIR/review-diffcfg-runs" --prompt review \
    > "$TMP_DIR/review-diffcfg.txt" 2>&1
  [[ "$(cat "$(cat "$cwd_capture")/tracked.txt")" == 'uncommitted' ]] || fail "review clone missing tracked change"
  pass "Review patching ignores user diff.noprefix and diff.external"
}

test_review_skips_nested_repositories() {
  local workspace="$TMP_DIR/review-nested-workspace"
  local output="$TMP_DIR/review-nested.txt"
  setup_workspace "$workspace"
  setup_workspace "$workspace/nested-repo"
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" review --workspace "$workspace" \
    --run-root "$TMP_DIR/review-nested-runs" --prompt review > "$output" 2>&1
  assert_contains "$(extract_run_dir "$output")/status.json" '"state": "finished"'
  assert_contains "$output" 'nested-repo'
  pass "Review skips untracked nested repositories and says so"
}

test_review_unborn_head_fails_clearly() {
  local workspace="$TMP_DIR/review-unborn-workspace"
  local output="$TMP_DIR/review-unborn.txt"
  mkdir -p "$workspace"
  git -C "$workspace" init -q
  set +e
  ANTIGRAVITY_BIN="$FAKEBIN/agy" "$ANTIGRAVITY_RUN" review --workspace "$workspace" \
    --run-root "$TMP_DIR/review-unborn-runs" --prompt review > "$output" 2>&1
  local code=$?
  set -e
  [[ "$code" == "2" ]] || fail "review of an unborn HEAD should exit 2, got $code"
  local run_dir
  run_dir="$(extract_run_dir "$output")"
  assert_contains "$run_dir/status.json" '"state": "failed"'
  assert_contains "$run_dir/status.json" 'no commits'
  pass "Review of a repository with no commits fails with a clear result_error"
}

test_relative_agy_bin() {
  local workspace="$TMP_DIR/relative-bin-workspace"
  setup_workspace "$workspace"
  (cd "$TMP_DIR" && ANTIGRAVITY_BIN=fakebin/agy "$ANTIGRAVITY_RUN" run --workspace "$workspace" \
    --run-root "$TMP_DIR/relative-bin-runs" --prompt hi > "$TMP_DIR/relative-bin.txt" 2>&1) ||
    fail "relative ANTIGRAVITY_BIN run failed: $(tail -5 "$TMP_DIR/relative-bin.txt")"
  pass "A relative ANTIGRAVITY_BIN is resolved before launch"
}

test_entrypoint_ignores_inherited_git_context
test_run_dir_file_published_before_source_fingerprint
test_rejected_run_clears_reused_pointer
test_prompt_file_accepts_pipes
test_review_rejects_run_dir_inside_repository
test_review_clone_cannot_push_to_source
test_monitor_rereads_status_when_wrapper_exits
test_run_dir_file_waits_for_status
test_review_subdirectory_workspace
test_review_ignores_user_diff_config
test_review_skips_nested_repositories
test_review_unborn_head_fails_clearly
test_relative_agy_bin
test_monitor_detects_dead_wrapper_with_empty_fields
test_model_preflight_treats_model_as_literal
test_empty_denied_actions_falls_back_to_heuristics
test_review_source_change_reported_with_other_failure
test_neon_base_model_and_extended_effort
test_structured_denied_actions_fail_closed
test_print_timeout_is_timed_out
test_resume_into_new_conversation_fails
test_success_artifacts_and_resume
test_review_isolation
test_permission_denial_fails_closed
test_non_success_result_fails_closed
test_stall_terminates_process_group
test_unknown_model_is_rejected_before_spawn
test_direct_conversation_is_preserved
test_preflight_failures_publish_terminal_status
test_stream_denial_fails_closed
test_hard_timeout
test_review_source_drift_fails_closed
test_signal_preserves_conversation_for_continue

echo "All Antigravity runner tests passed."
