# Goal-Driven Workspaces

PanePilot is not adopting Goal-Driven as a prompt gimmick. The useful part is
the operating model:

- a shared goal
- explicit success criteria
- persistent workers
- periodic verification and recovery

This maps cleanly to terminal-native agent workspaces.

## Translation Into PanePilot

Goal-Driven concept:

- `Goal`: the objective the system is trying to achieve
- `Criteria`: the conditions that prove the work is actually complete
- `Master`: the operator or supervisor loop checking progress
- `Subagent`: the worker continuing execution until the criteria are met

PanePilot equivalent:

- `Goal`: a shared objective file attached to one workspace or a team of workspaces
- `Criteria`: a verification file that defines what "done" means
- `Supervisor loop`: PanePilot commands, health checks, keepalive, and human review
- `Verifier`: an executable check that returns whether the goal is actually met
- `Worker`: a persistent terminal workspace running Codex, OpenClaw, Claude, or another agent CLI

## Why This Matters

Without a goal and criteria, a persistent workspace is just a durable shell.
That is useful, but it does not yet form a team operating surface.

Adding goal-driven structure gives PanePilot a stronger product direction:

- single workspace becomes a goal-carrying worker
- multiple workspaces can align on one team objective
- roles become meaningful because they work against explicit criteria
- recovery is not just "restart the pane"; it is "resume the mission"

## Current Support

PanePilot now supports lightweight goal-driven workspace briefs through config:

- `PANEPILOT_TEAM_NAME`
- `PANEPILOT_WORKSPACE_ROLE`
- `PANEPILOT_GOAL_FILE`
- `PANEPILOT_CRITERIA_FILE`
- `PANEPILOT_VERIFY_CMD`

And through CLI commands:

- `./bin/panepilot verify`
- `./bin/panepilot brief`
- `./bin/panepilot send-brief`

`brief` renders a structured mission brief for the current workspace.
`send-brief` injects that brief into the running session.
`verify` runs an explicit acceptance command inside the workspace directory.

`keepalive.sh` can now use that verifier as part of its control loop:

- unhealthy workspace: restart it
- healthy workspace + verifier failing: keep the session alive and periodically nudge it forward
- verifier passing: optionally stop the session when `PANEPILOT_STOP_ON_VERIFY=1`

## Example

```bash
cp config/panepilot.env.example config/panepilot.env
cp tasks/example-goal.md tasks/goal.md
cp tasks/example-criteria.md tasks/criteria.md
```

Then set:

```bash
PANEPILOT_TEAM_NAME="core"
PANEPILOT_WORKSPACE_ROLE="reviewer"
PANEPILOT_GOAL_FILE="$PWD/tasks/goal.md"
PANEPILOT_CRITERIA_FILE="$PWD/tasks/criteria.md"
PANEPILOT_VERIFY_CMD="./scripts/verify-goal.sh"
```

Inspect the brief:

```bash
./bin/panepilot brief
```

Inject it into the running workspace:

```bash
./bin/panepilot send-brief
```

Run the verifier directly:

```bash
./bin/panepilot verify
```

For this repo, `scripts/verify-example.sh` is a concrete example verifier.
Replace its checks with the acceptance logic for your own repository.

## Product Implication

This is not yet full team orchestration. It is the first stable artifact that
lets PanePilot move from "session management" to "goal-driven workspace
management" with a real acceptance loop.
