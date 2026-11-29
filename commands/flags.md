---
description: List Flagsmith flags and their state in an environment
argument-hint: "[environment]"
allowed-tools: Bash(flagsmith flag list:*), Bash(flagsmith env list:*)
---
Environment: "$ARGUMENTS" (if empty, use the configured one). Run `flagsmith flag list --no-input [-e <environment>] --jq '.[]|"\(.feature) \(.enabled) \(.value) \(.segment_overrides+.identity_overrides)"'` and show a compact table (name | on/off | value | overrides). Flags with 0 overrides are cleanup candidates if every environment serves the same state: suggest /flagwarden:cleanup. If it fails, tell the user to run `flagsmith init` or set `FLAGSMITH_API_KEY` and `FLAGSMITH_PROJECT`.
