# Knowledge Directory

This directory stores **persistent knowledge** that should be version-controlled.

## Purpose

Unlike `.crew/` (temporary runtime state), files here are:
- Preserved across session restarts
- Version-controlled with git
- Shared across all sessions

## What Goes Here

- **Discoveries**: Important findings from research
- **Learnings**: Patterns, best practices discovered
- **References**: Useful links, documentation notes
- **Templates**: Reusable prompts, task templates

## What Does NOT Go Here

- Current task state (use `.crew/sessions/<name>/state.md`)
- Runtime data (use `.state/`)
- Session-specific notes (use `.crew/sessions/<name>/`)

## Suggested Structure

```
knowledge/
├── discoveries/      # Research findings
├── references/       # Links and documentation
├── templates/        # Reusable templates
└── README.md         # This file
```
