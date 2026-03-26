# Roadmap

PanePilot is not another coding agent. It is the workspace operations and
supervision layer around the terminal-native coding agents you already use.

This roadmap is organized as three stages:

1. Workspace Ops
2. Goal-Driven Supervision
3. Team Control Plane

Each stage defines the intent, the operator-facing CLI surfaces, the core
primitives/data structures, and representative user stories.

## Principles

- Local-first: state stays on your machine, near the workspaces.
- Shell-first: CLI surfaces remain scriptable and cron-friendly.
- Human-supervised: the human is the operator; PanePilot makes behavior visible and recoverable.
- Runtime-agnostic: Codex, Claude, OpenClaw, and any agent CLI are supported via profiles.

## Explicitly Not The Goal

- replacing tmux
- becoming a hosted orchestration platform
- pretending every agent runtime behaves the same
- building fully autonomous multi-agent swarms as the first move

## Current Status (What Exists Today)

PanePilot is already beyond personal scripts and into early usable product territory.

Implemented today (high level):

- persistent tmux-backed agent workspaces
- task injection (`send`, `send-file`)
- runtime-aware health checks and ready detection
- conditional recovery (`restart-if-unhealthy`) and `keepalive` loop
- goal/criteria brief rendering (`brief`, `send-brief`)
- verifier command support (`verify`)
- pane capture/log inspection (`capture`, `logs`)
- multi-workspace metadata stored in tmux options (team/role/work_dir/config_file)

Current weaknesses:

- multi-workspace discovery and selection are still manual (`--config` is necessary but not sufficient)
- "health" is pane-centric, not workflow-centric (no blocked/awaiting_review/progress state)
- verification has no durable history or aggregated view across workspaces

## Suggested Local State Layout

The control plane should stay local-first and shell-friendly. A practical
direction is to keep tmux session options as runtime-local identity and add a
small amount of structured state under `PANEPILOT_LOG_DIR`.

Suggested layout:

- `state/workspaces/<name>.json`
  Cached `WorkspaceSpec` + `WorkspaceState` for operator-facing inspection.
- `state/verification/<name>.json`
  Last known verifier result, retry state, and summary output.
- `state/tasks/<task_id>.json`
  Inspectable handoff/task objects for team workflows.
- `events/events.jsonl`
  Append-only structured events across workspaces.

This layout is intentionally lightweight: no hosted service, no heavy daemon,
and no loss of shell scriptability.

## Stage 1: Workspace Ops

### Intent

Make PanePilot the most reliable way to run and operate one or many long-lived
terminal-agent workspaces on a real machine.

This stage is about operations-grade workspace management:
start/stop/inspect/recover, across multiple repos and multiple workspaces,
without manual env juggling.

### Representative CLI Surfaces

Existing and should remain stable:

- `start`, `stop`, `restart`, `restart-if-unhealthy`, `attach`
- `status`, `health`, `doctor`
- `list`
- `send`, `send-file`
- `capture`, `logs`
- `wait-ready`
- `config`

Planned (multi-workspace operator surfaces):

- `workspace list`
- `workspace inspect <name>`
- `workspace select <name>` and `workspace current`
- `doctor --all` (validate all known workspaces/configs)
- `status --json`, `list --json` (automation/harness integration)

### Core Primitives / Data Structures

These are primarily conceptual at first, but should map to durable local state.

- `RuntimeProfile`
  A set of runtime-specific knobs (process regex, ready regex, error regex, env sourcing).
- `WorkspaceSpec`
  A named workspace definition: `name`, `config_file`, `session`, `work_dir`,
  `agent_cmd`, runtime profile knobs, `team`, `role`, etc.
- `WorkspaceIdentity`
  Minimal identity stored in tmux session options (already partially implemented).
- `WorkspaceRegistry`
  A discoverable catalog of `WorkspaceSpec` on the local machine (directory convention).
- `WorkspaceState` (cached)
  Operator-facing state derived from tmux and local files:
  `lifecycle_state`, `health_state`, `last_seen_at`, `current_command`, etc.

### Representative User Stories

- As a user, I can start a Codex workspace once, detach, and come back hours later without losing the session.
- As a user, I can run multiple workspaces across repos and roles without exporting env vars manually each time.
- As a user, I can run `list` and see which workspaces are healthy, starting, dead, or misconfigured.
- As a user, I can script/cron `doctor --all` and get actionable failures for broken configs.
- As a tool author, I can consume `status --json` to integrate PanePilot into a larger harness.

### Exit Criteria

- Users trust `health`, `doctor`, and `keepalive` as a reliable operational loop.
- Multi-workspace usage no longer requires manual env juggling.
- `list` behaves like a dashboard, not a raw tmux dump.

## Stage 2: Goal-Driven Supervision

### Intent

Move from "workspaces that stay up" to "workspaces that stay on-mission".

The key idea is the acceptance loop:

- define a goal
- define explicit success criteria
- verify completion with an executable check
- when verification fails, keep the workspace alive and nudge it forward
- when the session restarts, resume the mission rather than merely restarting the process

### Representative CLI Surfaces

Existing and should be strengthened:

- `brief` (render a mission brief)
- `send-brief` (inject mission brief into the workspace)
- `verify` (run acceptance command)
- `keepalive` (use health + verify + nudge loop)

Planned (Codex/harness-oriented supervision):

- `checkpoint` (capture pane tail + mission brief + last known status into a recovery artifact)
- `recover` (replay brief + checkpoint after a restart)
- `compact-now` (explicit operator-triggered compaction, not only interval-based)
- `verify --all` and `send-brief --team <team>` (supervise a group, not just one workspace)

### Core Primitives / Data Structures

- `Goal` and `Criteria`
  Plaintext files, referenced by path and rendered into briefs.
- `Verifier`
  An executable command run in the workspace directory.
- `VerifierResult`
  Structured result: `pass/fail/not_configured`, exit code, timestamp, short output.
- `VerificationHistory`
  Durable local record (not just stdout) used for dashboards and retry/backoff decisions.
- `WorkflowState`
  Higher-level state beyond pane health:
  `working`, `blocked`, `awaiting_review`, `done`.
- `Checkpoint`
  A structured snapshot used for recovery (tail output, current task, last verify result).

### Representative User Stories

- As an operator, I can define goal+criteria and have the workspace periodically verify progress.
- As an operator, I can see "verification failing repeatedly" and know the workspace is not done even if it's healthy.
- As an operator, after a crash/restart I can recover the mission context automatically (brief + checkpoint), not restart from scratch.
- As a team, we can share the same goal/criteria across multiple role-bearing workspaces.

### Exit Criteria

- Operators can answer "are we done?" with a verifier, not vibes.
- Recovery reliably resumes mission context (brief + last work), not just process uptime.
- Dashboards show both health state and verification/workflow state.

## Stage 3: Team Control Plane

### Intent

Turn multiple persistent workspaces into a human-supervised "agent team":
clear roles, inspectable handoffs, and team-level visibility.

This is not a hosted orchestrator. It is the minimum local control plane needed
to supervise several terminal workspaces as one system.

### Representative CLI Surfaces

Planned team-oriented surfaces:

- `team status` (overview: roles, states, verify summary, recent events)
- `events tail` (structured recent events across workspaces)
- `task create`, `task list`, `task show <id>`, `task accept <id>`, `task done <id>`
- `handoff <task_id> --to <workspace>` (explicit transfer, not ad hoc copy/paste)
- `verify --team <team>` and `send-brief --team <team>`

### Core Primitives / Data Structures

- `Team`
  A named group of workspaces with shared goal/criteria references.
- `Role`
  Role metadata per workspace: `builder`, `reviewer`, `researcher`, `release`, etc.
- `Task`
  An inspectable unit of work with lifecycle: `assigned`, `working`, `blocked`, `done`.
- `Event`
  A structured append-only log (for auditability and dashboards):
  `started`, `restarted`, `message_sent`, `verify_pass`, `verify_fail`, `task_assigned`, `task_done`, `blocked`.
- `Topology`
  Mapping of roles to workspaces for a team (who does what).

### Representative User Stories

- As an operator, I can see the whole team state at a glance: what each workspace is doing and whether verification is passing.
- As a builder workspace, I can hand off a concrete task to a reviewer workspace and track that it was accepted and completed.
- As a reviewer workspace, I can request changes back to the builder via an explicit task, not a one-off prompt.
- As a team, we can run `verify --team` and get one summary view of overall completion.

### Exit Criteria

- Multi-workspace operation feels like supervising a team, not juggling panes.
- Handoffs are explicit and inspectable.
- Team dashboards show recent events, ownership, and verification status.

## Near-Term Execution Order (Next Releases)

1. Finish Stage 1 multi-workspace substrate: discovery/registry, selection, dashboard, JSON output.
2. Strengthen Stage 2 supervision: durable verification history, checkpoint/recover, workflow states.
3. Begin Stage 3 control plane: tasks + events + team status (human-supervised, minimal coordination surface).
