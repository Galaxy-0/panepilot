#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/common.sh"

PANEPILOT_SCRIPT="$SCRIPT_DIR/assistant.sh"
LOG_FILE=$(panepilot_log_path keepalive)
VERIFY_LOG_FILE=$(panepilot_log_path verify)
LAST_COMPACT_FILE="$PANEPILOT_LOG_DIR/last-compact"
LAST_VERIFY_RETRY_FILE="$PANEPILOT_LOG_DIR/last-verify-retry"

need_compact() {
  if [[ ! -f "$LAST_COMPACT_FILE" ]]; then
    return 0
  fi

  local last now diff
  last=$(<"$LAST_COMPACT_FILE")
  now=$(date +%s)
  diff=$((now - last))
  [[ "$diff" -gt "$PANEPILOT_COMPACT_INTERVAL_SECONDS" ]]
}

do_compact() {
  panepilot_log "$LOG_FILE" "sending compact command"
  panepilot_send_text "$PANEPILOT_SESSION" "$PANEPILOT_COMPACT_COMMAND"
  date +%s > "$LAST_COMPACT_FILE"
  sleep 10
}

need_verify_retry() {
  if [[ ! -f "$LAST_VERIFY_RETRY_FILE" ]]; then
    return 0
  fi

  local last now diff
  last=$(<"$LAST_VERIFY_RETRY_FILE")
  now=$(date +%s)
  diff=$((now - last))
  [[ "$diff" -gt "$PANEPILOT_VERIFY_RETRY_INTERVAL_SECONDS" ]]
}

record_verify_retry() {
  date +%s > "$LAST_VERIFY_RETRY_FILE"
}

log_verify_result() {
  local result="$1"
  local exit_code="$2"
  local output="${3:-}"

  panepilot_log "$VERIFY_LOG_FILE" "result=$result exit_code=$exit_code command=$PANEPILOT_VERIFY_CMD"
  if [[ -n "$output" ]]; then
    printf '%s\n' "$output" >> "$VERIFY_LOG_FILE"
  fi
}

verify_goal() {
  local output status

  if ! panepilot_has_verifier; then
    return 2
  fi

  if output=$(panepilot_run_verify 2>&1); then
    panepilot_log "$LOG_FILE" "verification passed"
    log_verify_result "pass" "0" "$output"
    return 0
  fi

  status=$?
  panepilot_log "$LOG_FILE" "verification failed (exit=$status)"
  log_verify_result "fail" "$status" "$output"
  return 1
}

main() {
  require_command tmux
  ensure_panepilot_dirs
  panepilot_log "$LOG_FILE" "keepalive check"

  local state
  state=$(panepilot_health_state)

  if panepilot_state_is_healthy "$state"; then
    panepilot_log "$LOG_FILE" "session is healthy (state=$state)"
    if panepilot_has_verifier; then
      if verify_goal; then
        if [[ "$PANEPILOT_STOP_ON_VERIFY" == "1" ]]; then
          panepilot_log "$LOG_FILE" "verification passed and stop_on_verify=1, stopping session"
          export PANEPILOT_ENTRYPOINT="$REPO_ROOT/bin/panepilot"
          "$PANEPILOT_SCRIPT" stop
        fi
        return 0
      fi

      if need_verify_retry; then
        panepilot_log "$LOG_FILE" "verification still failing, sending retry message"
        panepilot_send_text "$PANEPILOT_SESSION" "$PANEPILOT_VERIFY_RETRY_MESSAGE"
        record_verify_retry
      fi
    fi

    if need_compact; then
      do_compact
    fi
    return 0
  fi

  panepilot_log "$LOG_FILE" "session unhealthy (state=$state), restarting"
  export PANEPILOT_ENTRYPOINT="$REPO_ROOT/bin/panepilot"
  "$PANEPILOT_SCRIPT" start
  sleep 5
  "$PANEPILOT_SCRIPT" send "$PANEPILOT_RECOVERY_MESSAGE"
}

main
