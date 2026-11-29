---
description: List Flagsmith flags (optionally with their state in an environment)
argument-hint: "[environment]"
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/fs:*)
---
Run `${CLAUDE_PLUGIN_ROOT}/scripts/fs flags $ARGUMENTS` and show the result as a compact table. Flag anything that looks stale (old and fully on/off). If env vars are missing, explain how to set `FLAGSMITH_API_KEY` and `FLAGSMITH_PROJECT`.
