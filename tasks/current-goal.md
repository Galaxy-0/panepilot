Ship the first real multi-workspace milestone for PanePilot.

This milestone is complete when an operator can select a workspace config
explicitly from the main entrypoint, inspect which config is active, and manage
multiple persistent workspaces without manual environment-variable juggling.

The immediate product target is Phase 2, Milestone 1 from the roadmap:

- named configs or profile selection
- explicit `--config` support on the main entrypoint
- workspace-aware inspection surfaces that make the selected config visible

This work should stay grounded in terminal-native operations. It is not trying
to build a full orchestration layer yet.
