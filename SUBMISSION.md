# Flagwarden: submission

**Project name:** Flagwarden

**Tagline:** Claude does the feature-flag work. You approve every production change.

**Tracks:** 02 AI Agents and Feature Flags (primary) · 04 Flagsmith Agent Skills

**Repo:** https://github.com/Syed-Umair/flagwarden

**Demo video:** <add link>

---

## The problem

Feature flags are supposed to make releases safe, but the work around them is slow, manual and easy to get wrong:

- **Rollouts** mean clicking through percentages in a dashboard and keeping an eye on errors yourself.
- **Incidents** start with someone searching the code at 2am to work out which flag broke things.
- **Flag debt** builds up because removing a flag means editing code and Flagsmith together.
- **A/B tests** need a flag, variants, a metric, code changes and a decision at the end, spread across different tools.

Coding agents could do most of this, but nobody wants an agent that can flip production flags on its own.

## What we built

Flagwarden is a **Claude Code plugin** that makes Claude a careful flag operator for Flagsmith. It packages four Agent Skills, six slash commands and a safety hook:

| | Claude does this on its own | A human approves |
|---|---|---|
| **Gradual rollout** | records the rollback point, plans the stages, measures the actual split with `flagsmith evaluate`, runs a health check | each stage; rollback is one command |
| **Kill switch** | searches the code and the flags, shortlists the likely culprits | turning the flag off |
| **Flag cleanup** | finds flags serving the same state everywhere, hardcodes the served code path, opens a PR | deleting the flag, only after the merge |
| **Experiment** | writes the hypothesis, sets up the multivariate flag, metric and code wrapping, reads and summarises results | starting the experiment, and choosing and rolling out the winner |

Unleash, GrowthBook and Confidence all have official Claude Code plugins. Flagsmith has an MCP server but no plugin, and the community skills we found are generic API wrappers. Flagwarden is the full flag lifecycle, packaged for Claude Code.

## How Flagsmith is used (it is central to the project)

- **Built on the official `@flagsmith/cli` v2.** Every step is a real Flagsmith operation: `flag update --segment`, `segment create/update` with PERCENTAGE_SPLIT rules, `feature variant add`, `evaluate --identity`, and `flagsmith api` for the Experimentation endpoints (metrics, experiments, start, results, complete).
- **Rollouts** use a percentage-split segment override that is ramped stage by stage. Each split is checked with real evaluations; at 50%, 49 of 100 test identities matched.
- **Experiments** use Flagsmith Experimentation on a multivariate flag. The winner is rolled out through the `complete` endpoint, and the flag is then handed to the cleanup skill.
- **Tested end to end against a self-hosted Flagsmith** (v2.295.2, built from source). Every skill was run step by step with the flag state checked after each write (`docs/e2e-report.md`). A one-command setup and seed script ship in the repo so anyone can try it.

## Human in the loop, enforced

The track asks what the agent does on its own and where it asks a human. Our answer: **everything read-only is automatic, and every write asks.** We enforce it with a hook rather than relying on the prompt alone:

1. **A `PreToolUse` hook** inspects every Bash command. Any mutating `flagsmith` command, raw `curl`/`wget` write to the Flagsmith API, or disguised form of these gets `permissionDecision: "ask"`, so Claude Code stops and shows the human the exact change. Read-only commands pass silently. Environments listed in `FLAGWARDEN_SAFE_ENVS` can skip the prompt, and `FLAGWARDEN_PROD_POLICY=deny` blocks production writes completely.
2. **Tested against attempts to get round it:** an independent review tried 13 bypasses (quoting tricks, wrappers like `env`/`timeout`/`eval`, `--yes=1`, aliases, raw curl). All are now caught, with 85 guard tests. It reads command text, so it's a guardrail rather than a sandbox; we say so in the README.
3. **An audit log:** every attempted, approved or blocked write goes to `.flagwarden/audit.log` with keys redacted. `/flagwarden:audit` shows it.

## Token efficiency (Track 04)

- **SKILL.md sizes:** rollout 929, kill switch 789, cleanup 915, experiment 1,243 tokens (measured with `@anthropic-ai/tokenizer`). Only the descriptions, about 500 tokens for the whole plugin, are always loaded.
- **CLI output** is cut down with `--jq` to one short line per item. Measured across scripted runs of all five flows (`tests/token-bench.sh`), the agent read **962 tokens, against 23,645 for `--json` output (96% less) and 216,018 for the raw REST API (99.6% less)**. Checking a rollout split over 100 identities costs 2 tokens. Full table: `docs/token-report.md`.

## What saves real time

| Job | By hand | With Flagwarden |
|---|---|---|
| 4-stage rollout with checks | dashboard clicks plus watching errors at each stage | one command, then 4 "yes" answers |
| Finding the flag behind an incident | search the code, cross-check the dashboard | one command; a shortlist of candidates in seconds |
| Retiring a flag | code edit, PR, dashboard delete | one command; code change on a branch, flag deleted after merge |

## Tech

Claude Code plugin (skills, commands, hooks) · `@flagsmith/cli` v2 · Flagsmith Admin and Experimentation APIs · bash and jq · self-hosted Flagsmith (Django, Postgres).

## Challenges we hit (all documented in `docs/cli-verified.md`)

- **Exit codes:** the npm `flagsmith` wrapper always exits 0, so the skills treat any `Error:` line as a failure.
- **Self-hosted keys:** on self-hosted instances the CLI reads a host-scoped key variable (`FLAGSMITH_API_KEY_<host>_<port>`).
- **Segment server error:** a PERCENTAGE_SPLIT segment without a `property` returns a 500, so we use `$.identity.key`.
- **Experiment results:** these need an analytics warehouse, which a local self-hosted instance doesn't have. The skill detects empty results and hands the decision to the human rather than guessing a winner. The winner rule has not yet been run on real results data.
- **Not yet run inside a live Claude Code session end to end:** we followed each SKILL.md step by step against live Flagsmith and replayed every command through the hook, and the plugin installs and validates with `claude plugin validate`.

## What's next

- Contribute the four skills to Flagsmith's official skills repo.
- Bundle the Flagsmith MCP server as an alternative to the CLI.
- Health checks wired to real error-rate sources (Sentry, Datadog) for automatic rollback proposals.
- A GitHub Action that runs the cleanup skill weekly and opens flag-debt PRs.
