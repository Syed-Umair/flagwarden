# flagsmith-pilot

A Claude Code plugin for managing [Flagsmith](https://flagsmith.com) feature flags from your terminal. Claude does the investigation, and you approve every change.

Built for **Toggle Wars: The Flagsmith Experimentation Hackathon** (WeMakeDevs, Nov 2026). Track: AI Agents and Feature Flags / Flagsmith Agent Skills.

## What it does

| Command | Skill | What Claude does alone | What needs your approval |
|---|---|---|---|
| `/flagsmith-pilot:flags [env]` | — | Lists flags and their state, spots stale ones | nothing (read-only) |
| `/flagsmith-pilot:rollout <flag> <env>` | `flagsmith-rollout` | Records the rollback point, plans the stages 5→25→50→100%, checks health | each stage, and any rollback |
| `/flagsmith-pilot:kill <symptom>` | `flagsmith-kill-switch` | Greps code and flags to find the likely culprit | turning the flag off |
| `/flagsmith-pilot:cleanup [env]` | `flagsmith-flag-cleanup` | Finds stale flags, removes them from the code, opens a PR | deleting each flag in Flagsmith |

## Safety by design

Every write in `scripts/fs` is a **dry run** unless `FS_CONFIRM=yes` is set. The skills tell Claude to set it only after you say yes in the conversation. Production environments get one change per approval.

## Token efficient

`scripts/fs` returns one short line per flag instead of raw API JSON, so a full rollout run stays small.

## Install

```bash
# in Claude Code
/plugin marketplace add <owner>/flagsmith-pilot
/plugin install flagsmith-pilot@flagsmith-pilot
```

Set credentials (an Organisation API key from Flagsmith → Organisation Settings → API Keys):

```bash
export FLAGSMITH_API_KEY=...
export FLAGSMITH_PROJECT=12345        # find it with: scripts/fs projects
# self-hosted:
export FLAGSMITH_API_URL=http://localhost:8000/api/v1
```

Requires `bash`, `curl`, `jq`.

## The `fs` helper

```
fs projects | envs
fs flags [env]
fs get <flag> <env>
fs set <flag> <env> on|off [value]     (guarded)
fs rollout <flag> <env> <pct>          (guarded) uses a PERCENTAGE_SPLIT segment "rollout-<flag>"
fs stale <env> [days]
fs delete <flag>                       (guarded)
```

## License

MIT
