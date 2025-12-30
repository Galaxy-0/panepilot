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

- **assistant.sh**: Main control script that manages a tmux session named `research-assistant`. Launches `claude` command in tmux with working directory `~/Project/GalaxyAI/TODO`.

- **keepalive.sh**: Health check script (run hourly via cron). Restarts the session if it dies and runs `/compact` every 6 hours to manage context size.

- **nightly.sh**: Scheduled task script (run at 22:00 via cron). Reads tasks from `~/Project/GalaxyAI/TODO/Daily/tonight-tasks.md` or uses default AI research task, sends to assistant.

## Key Implementation Details

- Session name: `research-assistant`
- Logs written to: `~/logs/assistant.log`, `~/logs/keepalive.log`, `~/logs/nightly.log`
- Last compact timestamp stored in: `/tmp/assistant-last-compact`
- Compact interval: 6 hours

## Directory Structure Notes

- `config/launchd/`: Placeholder for macOS launchd plist files (alternative to cron)
- `hooks/`, `skills/`, `templates/`: Empty placeholder directories for future expansion
