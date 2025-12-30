# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Claude Crew is a persistent Claude Code research assistant that runs in tmux, supporting both manual interaction and automated task injection via cron.

## Commands

```bash
# Main control script
./scripts/assistant.sh start       # Start Claude Code in tmux session
./scripts/assistant.sh stop        # Stop the session
./scripts/assistant.sh attach      # Enter interactive session
./scripts/assistant.sh status      # Check if running
./scripts/assistant.sh send "msg"  # Send task without entering session
./scripts/assistant.sh send-file f # Send task from file

# Alias (after setup): crew start, crew attach, crew send "..."
```

## Architecture

The system uses three shell scripts:

- **assistant.sh**: Main control script that manages a tmux session named `research-assistant`. Launches `claude` command in tmux with working directory `~/Project/GalaxyAI/claude-crew`.

- **keepalive.sh**: Health check script (run hourly via cron). Restarts the session if it dies and runs `/compact` every 6 hours to manage context size.

- **nightly.sh**: Scheduled task script (run at 22:00 via cron). Reads tasks from `tasks/tonight.md` or uses default AI research task, sends to assistant.

## Key Implementation Details

- Session name: `research-assistant`
- Working directory: `~/Project/GalaxyAI/claude-crew`
- Logs: `logs/assistant.log`, `logs/keepalive.log`, `logs/nightly.log`
- State files: `.state/last-compact`
- Task files: `tasks/tonight.md`
- Compact interval: 6 hours

## Directory Structure

```
claude-crew/
├── scripts/           # Shell scripts
│   ├── assistant.sh   # Main control
│   ├── keepalive.sh   # Health check
│   └── tasks/
│       └── nightly.sh # Scheduled tasks
├── logs/              # Runtime logs (gitignored)
├── .state/            # Runtime state (gitignored)
├── tasks/             # Task input files
└── config/launchd/    # macOS launchd plist (alternative to cron)
```

## Persistence Protocol (重要)

你运行在一个持久化的 tmux 会话中。为了保持状态跨重启/compact 存活，请遵循：

### 状态文件
- `.crew/state.md` - 当前工作状态（你负责维护）
- `.crew/memory.md` - 长期记忆/重要发现

### 何时保存状态
在以下情况**立即**更新 `.crew/state.md`：
1. 开始一个新任务时
2. 完成一个任务时
3. 遇到需要后续处理的情况时
4. 收到 `/compact` 命令前（如果可能）

### 状态文件格式
```markdown
# Current State
Updated: [timestamp]

## Active Task
[当前正在做什么]

## Progress
[已完成的步骤]

## Pending
[待处理的事项]

## Context
[重要上下文信息]
```

### 恢复流程
如果你收到消息说"刚才重启了"或发现自己没有之前的上下文：
1. 首先读取 `.crew/state.md`
2. 根据状态文件恢复工作
3. 告知用户恢复情况
