---
name: flagsmith-rollout
description: Safely roll a Flagsmith feature flag out in stages (e.g. 5% -> 25% -> 50% -> 100%) with a health check and rollback at each step. Use when asked to release, ramp up, or gradually enable a flag.
---

# Gradual rollout with rollback

Tool: `${CLAUDE_PLUGIN_ROOT}/scripts/fs` (needs `FLAGSMITH_API_KEY`, `FLAGSMITH_PROJECT`). Output is one line per item; do not re-print it in full.

## Agent does alone
1. `fs get <flag> <env>` — record the starting state (this is the rollback point).
2. Propose a plan: stages (default 5, 25, 50, 100), the health signal to watch (error rate, logs, a metric the user names) and the abort rule.

## Ask the human before every write
3. Show the one-line dry run: `fs rollout <flag> <env> <pct>` (exits 3 with `DRY-RUN: ...`).
4. On approval run `FS_CONFIRM=yes fs rollout <flag> <env> <pct>`.
5. Check the health signal. If it is bad: roll back with `FS_CONFIRM=yes fs rollout <flag> <env> 0` (ask first unless the user pre-approved rollback), report, stop.
6. Repeat for the next stage. At 100%, offer `fs set <flag> <env> on` and suggest the cleanup skill once stable.

## Rules
- Production-like envs (`prod`, `production`, `live`): one stage per approval, never batch.
- Never set `FS_CONFIRM=yes` without an explicit "yes" from the human in this conversation.
- Finish with a 3-line summary: flag, final %, health result.
