# Single-Codex Benchmark

This document defines how to evaluate whether PanePilot materially improves the
operation of a single Codex workspace.

The goal is not to measure model intelligence. The goal is to measure whether
the PanePilot architecture lets the same Codex runtime produce verified results
with less operator babysitting, better recovery, and more stable long-running
execution.

## Benchmark Question

For the same Codex version, running on the same repository and tasks:

- does PanePilot reduce operator effort?
- does PanePilot preserve or improve verified completion?
- does PanePilot improve recovery behavior when the session drifts or fails?

If the answer is yes on those dimensions, the architecture is working for the
single-Codex case.

## Primary Metric

### Operator Minutes Per Verified Completion

Short name: `OMVC`

Definition:

```text
OMVC = total operator intervention minutes / number of verifier-passing tasks
```

This is the primary benchmark metric because it measures the thing PanePilot is
supposed to improve: how much human operation is required to keep a long-lived
Codex workspace productive.

Count as operator intervention:

- manually attaching to inspect or steer the workspace
- manually restarting or recovering the session
- manually sending a corrective prompt
- manually re-briefing the workspace with goal/context
- manually fixing workspace configuration during the task run

Do not count:

- one-time setup done before the benchmark starts
- passive observation with no action
- final acceptance review that is outside the run itself

## Guardrail Metrics

The primary metric is not enough by itself. Lower operator effort is only good
if the workspace still completes real work.

### Verified Completion Rate

Short name: `VCR`

Definition:

```text
VCR = verifier-passing tasks / total tasks
```

Purpose:

- prevents a fake win where the operator does less because the task simply does
  not get finished

### Median Recovery Time

Short name: `MRT`

Definition:

```text
MRT = median time from unexpected unhealthy state to healthy/ready state
```

Purpose:

- measures whether PanePilot actually improves restart and recovery behavior

### Unplanned Unhealthy Minutes Ratio

Short name: `UUMR`

Definition:

```text
UUMR = unplanned unhealthy/dead/stopped minutes / total benchmark runtime minutes
```

Purpose:

- measures how much time the workspace spends outside a useful operational state

## Success Threshold

PanePilot counts as effective for the single-Codex case when all of the
following are true relative to the baseline:

- `OMVC` is reduced by at least `50%`
- `VCR` is not lower than baseline
- `MRT < 120 seconds`
- `UUMR < 5%`

This is intentionally strict. The point is to prove operational value, not just
incremental convenience.

## Experiment Design

Use a direct A/B comparison:

- `Baseline A`: raw `codex`, optionally inside plain tmux
- `Variant B`: `codex + PanePilot`

Hold these constant across both variants:

- same repository
- same branch or commit base
- same Codex version/runtime profile
- same task instructions
- same verifier
- same machine and network conditions as much as possible
- same timebox per task

Recommended starter protocol:

- `9` tasks total
- `3` implementation tasks
- `3` bug-fix tasks
- `3` review/refactor/documentation tasks
- `90` minute timebox per task

This is enough for a first benchmark without pretending to be statistically
perfect.

## Task Requirements

Every benchmark task must have:

- a clear prompt
- a concrete verifier or acceptance command
- a bounded scope
- a binary pass/fail outcome

Good task examples:

- implement a feature and pass a targeted test command
- fix a known bug and pass a regression test
- review or refactor a component and pass a lint, script, or checklist verifier

Bad task examples:

- "explore the codebase"
- "improve architecture"
- any task with no concrete acceptance check

## Failure Injection

A single-Codex benchmark should include controlled failures. Otherwise the
recovery layer is not really being tested.

Inject `2-3` failures per benchmark cycle:

- kill the Codex process
- interrupt the session and require re-attach/recovery
- force repeated verifier failure
- simulate delayed readiness or startup mismatch

Record for each injection:

- injection type
- start timestamp
- detection timestamp
- recovery timestamp
- whether human intervention was required
- whether the task still passed the verifier afterward

## Event Logging Schema

Use a simple event log per task run. JSON Lines is a good fit, but a structured
CSV also works.

Recommended fields:

| Field | Meaning |
| --- | --- |
| `task_id` | Unique task identifier |
| `variant` | `baseline` or `panepilot` |
| `repo` | Repository under test |
| `runtime` | Codex runtime/version label |
| `event_type` | Event category |
| `timestamp` | UTC timestamp |
| `duration_seconds` | Optional duration for interventions |
| `reason` | Human-readable reason |
| `details` | Optional structured or freeform note |

Recommended `event_type` values:

- `task_start`
- `task_end`
- `manual_attach`
- `manual_restart`
- `manual_send`
- `manual_rebrief`
- `manual_fix_config`
- `failure_injected`
- `unhealthy_detected`
- `recovered`
- `verify_pass`
- `verify_fail`

## Manual Intervention Rules

Intervention time is the most important input to `OMVC`, so define it tightly.

For each manual intervention record:

- start time
- end time
- intervention type
- reason
- whether it was caused by session failure, loss of context, or task drift

Suggested reason taxonomy:

- `session_dead`
- `process_mismatch`
- `ready_timeout`
- `verification_stuck`
- `task_drift`
- `context_repair`
- `config_repair`
- `other`

## Scorecard Template

Use one scorecard row per task, then aggregate by variant.

| task_id | variant | verifier_pass | operator_minutes | recovery_events | median_recovery_seconds | unhealthy_minutes | total_runtime_minutes | notes |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| impl-01 | baseline | yes/no | 0 | 0 | 0 | 0 | 0 |  |
| impl-01 | panepilot | yes/no | 0 | 0 | 0 | 0 | 0 |  |

Aggregate summary:

| variant | tasks | verifier_passes | `VCR` | operator_minutes_total | `OMVC` | `MRT` | `UUMR` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| baseline | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| panepilot | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

## Recommended Pass/Fail Rule

Declare the benchmark successful only if:

1. `OMVC` improves by at least `50%`
2. `VCR` is not worse than baseline
3. `MRT` is below `120s`
4. `UUMR` is below `5%`

If `OMVC` improves but `VCR` falls, the architecture has not actually proven
itself.

## How This Maps To PanePilot Today

PanePilot already has several pieces needed for `Variant B`:

- `./bin/panepilot health`
- `./bin/panepilot doctor`
- `./bin/panepilot list`
- `./bin/panepilot verify`
- `./bin/panepilot restart-if-unhealthy`
- `./bin/panepilot logs keepalive`
- `./bin/panepilot logs verify`

That is enough for a `v0` benchmark, even before team-level control plane
features exist.

The next useful product step is to make benchmark data easier to collect by
adding:

- structured status output such as `status --json`
- structured verification result output
- append-only structured events
- better distinction between pane health and workflow state

## Recommended Benchmark Cadence

Use this benchmark in three moments:

- before major architecture changes
- after shipping new recovery/supervision primitives
- before claiming that PanePilot materially improves single-agent operation

This keeps the product honest. The benchmark should be able to reject a change,
not just justify it.
