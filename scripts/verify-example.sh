#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
cd "$REPO_ROOT"

bash -n bin/panepilot scripts/assistant.sh scripts/keepalive.sh scripts/tasks/nightly.sh scripts/lib/common.sh
./bin/panepilot help | rg -q 'verify'
./bin/panepilot help | rg -q 'send-brief'
test -f docs/goal-driven.md
test -f tasks/example-goal.md
test -f tasks/example-criteria.md

printf 'PanePilot example verifier passed.\n'
