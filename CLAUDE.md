# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Claude Crew is a persistent Claude Code research assistant that runs in tmux, supporting both manual interaction and automated task injection via cron. It supports **multiple sessions** for different projects.

## Commands

```bash
# Basic usage (uses default session)
./scripts/assistant.sh start       # Start Claude Code in tmux
./scripts/assistant.sh stop        # Graceful stop (saves state)
./scripts/assistant.sh attach      # Enter interactive session
./scripts/assistant.sh status      # Check if running
./scripts/assistant.sh list        # List all sessions

# Multi-session support
./scripts/assistant.sh -s research start    # Start named session
./scripts/assistant.sh -s project-a attach  # Attach to named session

# Task injection
./scripts/assistant.sh send "msg"   # Send task without entering
./scripts/assistant.sh send-file f  # Send task from file
./scripts/assistant.sh send-wait 60 "msg"  # Send and wait for response

# State management
./scripts/assistant.sh backups     # View state backups
./scripts/assistant.sh restore <name>  # Restore from backup

# Alias (after setup): crew -s <name> start, crew attach, etc.
```

## Architecture

The system uses three shell scripts:

- **assistant.sh**: Main control script. Manages tmux sessions with format `claude-crew-<name>`. Supports multiple independent sessions.

- **keepalive.sh**: Health check script (run hourly via cron). Performs heartbeat detection, restarts if stuck, runs `/compact` every 6 hours.

- **nightly.sh**: Scheduled task script (run at 22:00 via cron). Reads tasks from `tasks/tonight.md` or uses default AI research task.

All scripts support `-s <session>` for multi-session operation.

## Directory Structure

```
claude-crew/
├── scripts/                  # Shell scripts
│   ├── assistant.sh          # Main control
│   ├── keepalive.sh          # Health check
│   └── tasks/
│       └── nightly.sh        # Scheduled tasks
├── config/
│   └── crew.conf             # Configuration file
├── knowledge/                # Persistent knowledge (VERSION CONTROLLED)
│   ├── discoveries/          # Research findings
│   ├── references/           # Links, docs
│   └── templates/            # Reusable templates
├── .crew/                    # Runtime state (gitignored)
│   └── sessions/<name>/      # Per-session state
│       ├── state.md          # Current state
│       └── history/          # State backups
├── logs/                     # Runtime logs (gitignored)
│   └── sessions/<name>/      # Per-session captures
├── .state/                   # Global runtime state (gitignored)
└── tasks/                    # Task input files
    └── tonight.md            # Nightly task file
```

## Data Separation (重要)

### Temporary State (临时状态)
Location: `.crew/sessions/<name>/state.md`
- Current task progress
- Session-specific context
- **NOT version-controlled** (gitignored)
- Lost if directory is cleaned

### Persistent Knowledge (持久记忆)
Location: `knowledge/`
- Important discoveries
- Research findings
- Reusable templates
- **VERSION-CONTROLLED** (not gitignored)
- Preserved permanently

**Rule**: If it's worth remembering long-term, put it in `knowledge/`. If it's just current task state, use `.crew/`.

## Persistence Protocol

你运行在一个持久化的 tmux 会话中。为了保持状态跨重启/compact 存活，请遵循：

### 状态文件
- `.crew/sessions/<name>/state.md` - 当前工作状态（你负责维护）
- `knowledge/` - 长期发现/重要知识（会被版本控制）

### 何时保存状态
在以下情况**立即**更新状态文件：
1. 开始一个新任务时
2. 完成一个任务时
3. 遇到需要后续处理的情况时
4. 收到 `/compact` 命令前（如果可能）
5. 收到 "RECOVERED" 确认请求时

### 状态文件格式
```markdown
# Current State
Updated: [timestamp]

## Active Task
[当前正在做什么]

## Plan
[任务计划/步骤]

## Current
[正在进行的具体工作]

## Context
[重要上下文信息]
```

### 恢复流程
当收到恢复请求时（通常包含 "请读取...state.md" 或类似内容）：
1. 读取指定的状态文件
2. 根据状态文件恢复工作上下文
3. 更新状态文件确认恢复
4. 回复 "RECOVERY_OK" 或 "已恢复" 确认

### 保存重要发现
当发现值得长期保存的信息时：
1. 创建 `knowledge/<category>/<topic>.md`
2. 添加清晰的标题和日期
3. 确保内容自包含（不依赖当前上下文）
