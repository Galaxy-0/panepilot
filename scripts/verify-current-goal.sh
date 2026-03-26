#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
cd "$REPO_ROOT"

bash -n bin/panepilot scripts/assistant.sh scripts/keepalive.sh scripts/lib/common.sh

help_output=$(./bin/panepilot help)
printf '%s\n' "$help_output" | rg -q -- '--config'

test -f tasks/current-goal.md
test -f tasks/current-criteria.md

test -f examples/workspaces/builder.env
test -f examples/workspaces/reviewer.env

config_output=$(./bin/panepilot --config "$REPO_ROOT/examples/workspaces/builder.env" config)
printf '%s\n' "$config_output" | rg -q "^config_file=$REPO_ROOT/examples/workspaces/builder.env$"
printf '%s\n' "$config_output" | rg -q '^session=panepilot-builder$'
printf '%s\n' "$config_output" | rg -q '^team_name=core$'
printf '%s\n' "$config_output" | rg -q '^workspace_role=builder$'

reviewer_output=$(./bin/panepilot --config "$REPO_ROOT/examples/workspaces/reviewer.env" config)
printf '%s\n' "$reviewer_output" | rg -q "^config_file=$REPO_ROOT/examples/workspaces/reviewer.env$"
printf '%s\n' "$reviewer_output" | rg -q '^session=panepilot-reviewer$'
printf '%s\n' "$reviewer_output" | rg -q '^workspace_role=reviewer$'

readme_section=$(rg -n "multi-workspace|--config|workspace config" README.md)
printf '%s\n' "$readme_section" | rg -q -- '--config'

printf 'PanePilot current goal verifier passed.\n'
