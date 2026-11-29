<p align="center"><img src="assets/cover.png" alt="Flagwarden — Claude does the feature-flag work. You approve every production change." width="100%"></p>

# Flagwarden

**A Claude Code plugin for [Flagsmith](https://flagsmith.com).** Claude handles the flag work: finding the flag behind an incident, ramping a rollout, cleaning up flag debt, running an A/B test. Every Flagsmith write it makes waits for a human to approve it, and a hook enforces that rather than leaving it to the prompt.

Unleash, GrowthBook and Confidence each have an official Claude Code plugin; Flagsmith has an MCP server but no plugin. Flagwarden fills that gap, built on the official [`@flagsmith/cli`](https://docs.flagsmith.com/integrating-with-flagsmith/CLI) v2.

> Built for **Toggle Wars: The Flagsmith Experimentation Hackathon** (WeMakeDevs, Nov 2026). Entered in Track 02 (AI Agents and Feature Flags) and Track 04 (Flagsmith Agent Skills).

## What it does

| Command | Skill | What Claude does on its own | What waits for your approval |
|---|---|---|---|
| `/flagwarden:flags [env]` | — | Lists flags and their state and points out stale ones | nothing (read-only) |
| `/flagwarden:rollout <flag> <env>` | `flagsmith-rollout` | Records the rollback point, plans the stages 5→25→50→100%, measures the real split, runs a health check | each stage, and any rollback |
| `/flagwarden:kill <symptom>` | `flagsmith-kill-switch` | Searches the code and the flags for the likely cause, shortlists candidates, verifies with `flagsmith evaluate` | turning the flag off |
| `/flagwarden:cleanup [flags]` | `flagsmith-flag-cleanup` | Finds flags that serve the same value everywhere, hardcodes that value on a branch and opens a PR | deleting the flag, only after the PR is merged |
| `/flagwarden:experiment <idea>` | `flagsmith-experiment` | Writes the hypothesis, sets up the multivariate flag, metric and code wrapping, reads results and summarises them for your decision | starting the experiment, and rolling out the winner |
| `/flagwarden:audit` | — | Shows every Flagsmith write that was attempted, approved or blocked | — |

## Safety, enforced rather than requested

A model can skip a step in its instructions, but it can't skip a hook. Flagwarden ships a `PreToolUse` hook (`hooks/guard-prod.sh`) that reads every Bash command before it runs:

- **Read-only `flagsmith` commands** go through without interruption.
- **Any write it recognises** gets a permission decision of `ask`, so Claude Code shows you the exact change and waits. That covers `flag update/enable/disable/delete`, segment, feature and variant changes, and `api -X POST/PUT/PATCH/DELETE`. It recognises the target environment from `-e`, `FLAGSMITH_ENVIRONMENT`, `flagsmith.json` or the API path.
- **Environments you list as safe** in `FLAGWARDEN_SAFE_ENVS` (e.g. development) skip the prompt. Project-wide changes always ask, because segment rules apply to every environment.
- **`FLAGWARDEN_PROD_POLICY=deny`** blocks writes to production completely.
- **Every event** is appended to `.flagwarden/audit.log` with API keys redacted.

It also catches wrapped and disguised forms (`env`, `timeout`, `eval`, `npx`, quoting tricks, `--yes=1`) and raw `curl`/`wget` writes to the Flagsmith API, and anything it can't resolve, such as aliases or variables used as the command, it asks about. It works by reading the command text, so it is a strong guardrail rather than a sandbox: writes made from Python, Node or an MCP server don't go through it.

## Small token footprint

Every CLI call uses `--jq` to return only the fields the agent needs, one short line per flag, never raw JSON. Across scripted runs of all five flows ([tests/token-bench.sh](tests/token-bench.sh)), the agent read **962 tokens of CLI output, 96% less than `--json` output and 99.6% less than the raw REST API**. The four skills together come to about 3.9k tokens, and each loads only when it's used. See [docs/token-report.md](docs/token-report.md).

## Install

```bash
# 1. The official Flagsmith CLI
npm i -g @flagsmith/cli

# 2. The plugin (in Claude Code)
/plugin marketplace add Syed-Umair/flagwarden
/plugin install flagwarden@flagwarden
```

Point it at Flagsmith:

```bash
export FLAGSMITH_API_KEY=...          # Organisation API key (Organisation Settings → API Keys)
export FLAGSMITH_PROJECT=12345
export FLAGWARDEN_SAFE_ENVS=development   # optional: no prompt for these environments
```

Self-hosted? Set `FLAGSMITH_API_URL=http://your-host:8000`. The CLI then reads the key from a variable named after the host, e.g. `FLAGSMITH_API_KEY_localhost_8000`; see [docs/cli-verified.md](docs/cli-verified.md).

## Try it in 5 minutes on self-hosted Flagsmith

```bash
scripts/selfhost.sh start        # Flagsmith API at http://localhost:8000
eval "$(scripts/seed.sh | grep ^export)"   # demo project, dev + prod envs, 4 flags
claude                            # then: /flagwarden:flags production
```

The seed creates `new_checkout` (to roll out), `dark_mode` (to kill), `legacy_banner` (stale, to clean up) and `pricing_page_headline` (multivariate, to experiment with).

## Tested

Every command in the skills was run against a self-hosted Flagsmith (v2.295.2) with `@flagsmith/cli` v2.0.0, following each SKILL.md step by step:

- [docs/cli-verified.md](docs/cli-verified.md): every CLI call, plus the quirks we found and worked around (npm wrapper exit codes, host-scoped keys, PERCENTAGE_SPLIT needing a property).
- [docs/e2e-report.md](docs/e2e-report.md): each skill run step by step, with the flag state checked after every write.
- Not tested locally: experiment results need Flagsmith's analytics warehouse, so the winner-selection step has not seen real data, and PR creation was simulated because the demo app has no remote.
- `hooks/test-guard.sh`: 85 hook tests (including bypass regressions), plus 46 real skill commands replayed through the hook. `scripts/test-fs.sh`: API smoke tests.

## Layout

```
.claude-plugin/   plugin.json, marketplace.json
skills/           flagsmith-rollout, flagsmith-kill-switch, flagsmith-flag-cleanup, flagsmith-experiment
commands/         /flagwarden:flags, rollout, kill, cleanup, experiment, audit
hooks/            hooks.json, guard-prod.sh, test-guard.sh
scripts/          selfhost.sh, seed.sh, test-fs.sh, fs (raw-API fallback)
tools/            token-count.sh
docs/             cli-verified.md, e2e-report.md, token-report.md
```

## License

MIT
