---
name: flagsmith-flag-cleanup
description: Find stale Flagsmith flags (fully on or off and untouched for N days), remove them from the code, and delete them from Flagsmith after approval. Use for flag debt or cleanup requests.
---

# Flag debt cleanup

Tool: `${CLAUDE_PLUGIN_ROOT}/scripts/fs`.

## Agent does alone
1. `fs stale <prod-env> 30` — candidates.
2. For each, check every other env with `fs get <flag> <env>`; only keep flags in the same state everywhere.
3. Grep the code for each flag name. Keep a table: flag | state | code refs (count).
4. On a new branch, replace each flag check with the winning branch (ON -> keep the enabled path; off -> keep the disabled path) and delete dead code. Run tests.

## Ask the human
5. Show the table and the diff summary. Ask which flags to remove.
6. Code first: commit and open a PR (do not merge).
7. Only after the PR is merged or the user says so: `FS_CONFIRM=yes fs delete <flag>`, one flag per approval.

## Rules
- Never delete a flag that still has code references or segment overrides.
- Keep the report to the table plus one line per action.
