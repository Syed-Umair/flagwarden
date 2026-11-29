---
description: Show the Flagwarden audit log of Flagsmith write commands
argument-hint: "[lines, default 20]"
allowed-tools: Bash(tail:*)
---
Run `tail -n <N> .flagwarden/audit.log` where N is "$ARGUMENTS" or 20 if empty. Columns: UTC time, status (ask = human prompted, pass = safe env, deny = blocked, ran = executed), env, scope, command. Show it as a table; if the file is missing, say no Flagsmith writes have been recorded in this directory.
