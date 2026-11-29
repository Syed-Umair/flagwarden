---
name: flagsmith-kill-switch
description: Incident response — find the Flagsmith flag behind a failing feature and turn it off fast, with a recorded way back. Use when something is broken in production and a flag may be the cause.
---

# Kill switch

Tool: `${CLAUDE_PLUGIN_ROOT}/scripts/fs`.

## Agent does alone (fast, read-only)
1. Map the symptom to candidate flags: grep the codebase for the failing code path and the flag names it checks (`hasFeature`, `isFeatureEnabled`, `getValue`, `useFlags`).
2. `fs flags <env>` and `fs get <flag> <env>` for each candidate. Prefer flags changed most recently (`updated=`).
3. Present at most 3 candidates, most likely first, each with: why it matches, current state.

## Ask the human (one question)
4. "Turn off `<flag>` in `<env>`?" Show the dry run line from `fs set <flag> <env> off`.
5. On "yes": `FS_CONFIRM=yes fs set <flag> <env> off`.

## After
6. Tell the user how to restore: `fs set <flag> <env> on [previous value]`.
7. Draft a 5-line incident note: time, flag, previous state, action, follow-up.
