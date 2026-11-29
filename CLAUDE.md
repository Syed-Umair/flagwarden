# Flagwarden: context for Claude Code

Flagwarden is a Claude Code plugin for Flagsmith, submitted to WeMakeDevs **Toggle Wars** (deadline: end of day, 29 Nov 2026). Tracks: 02 AI Agents and Feature Flags (primary) and 04 Flagsmith Agent Skills. Repo: github.com/Syed-Umair/flagwarden.

The approach is that Claude does the flag work and a human approves every Flagsmith write. A PreToolUse hook enforces that approval.

## What's here
- `skills/`: four Agent Skills on the official `@flagsmith/cli` v2: rollout, kill-switch, flag-cleanup, experiment. Keep them tight, because token count is judged.
- `commands/`: `/flagwarden:flags|rollout|kill|cleanup|experiment|audit`.
- `hooks/guard-prod.sh`: asks before every recognised Flagsmith write, catches bypass attempts, writes `.flagwarden/audit.log`. Tests: `bash hooks/test-guard.sh` (85 must pass).
- `scripts/selfhost.sh` and `scripts/seed.sh`: local Flagsmith plus demo flags (`new_checkout`, `dark_mode`, `legacy_banner`, `pricing_page_headline`). `SEED_RESET=1 scripts/seed.sh` restores the clean demo state.
- `docs/cli-verified.md`: CLI quirks. Read it before changing any command. In short: the npm shim always exits 0, so check for `^Error:`; self-hosted needs `FLAGSMITH_API_KEY_<host>_<port>`; PERCENTAGE_SPLIT needs `property: "$.identity.key"`.
- `docs/e2e-report.md`, `docs/token-report.md`, `tests/token-bench.sh`: the test evidence. All docs claims must match these.
- `SUBMISSION.md`: form text. `DEMO.md`: video script.

## Status
- Tested: every skill run step by step against self-hosted Flagsmith 2.295.2; 85/85 hook tests; 22/22 API smoke tests; `claude plugin validate .` passes.
- Not tested yet: a run inside a live Claude Code session (do this now), the experiment winner rule on real results (needs Flagsmith Cloud), and a real GitHub PR in the cleanup flow.
- **Mod (live panel, status line, toasts): not built yet; build it in this session.** Spec:
  - **Side panel "Flagwarden":** current environment (production highlighted), each flag with on/off, value and rollout %, and the last 5 audit events. Refresh on a timer and after any Bash call containing `flagsmith`. If the CLI or env vars are missing, show a one-line setup hint.
  - **Status band:** `⚑ <env> · N flags · last: <latest audit event>`, with production shown as a warning.
  - **Toast:** when the hook asks about or denies a production write, and when a rollout stage completes.
  - **Instant `/flagwarden-panel` command** to toggle or refresh.
  - Data sources:
    - Flag list: `flagsmith flag list --jq '.[]|"\(.feature)\t\(.enabled)\t\(.value)"'`.
    - Rollout %: `flagsmith segment get rollout-<flag> --jq '.rules.rules[0].conditions[0].value'`.
    - Audit log: `.flagwarden/audit.log`, with lines `ISO-time<TAB>status<TAB>env=X<TAB>scope=Y<TAB>command`, where status is ask, deny, pass or ran. Keys are already redacted.
  - Keep the existing hooks unchanged. Any guard in the mod is an extra layer only.
  - Unit-test the parsing functions, add a README section and a DEMO.md scene note.

## Next steps in this session
1. `npm i -g @flagsmith/cli`, then `scripts/selfhost.sh start` (or use a Flagsmith Cloud project), then `eval "$(scripts/seed.sh | grep ^export)"`.
2. Load the plugin: `claude --plugin-dir .`. Run `/plugin` and check that the mod is listed as active.
3. Try every command for real. Confirm the permission prompt appears for writes and that the panel updates during `/flagwarden:rollout new_checkout production`.
4. Fix what breaks, re-run `bash hooks/test-guard.sh`, keep the docs honest, and commit.
5. Record the demo following DEMO.md, then submit with SUBMISSION.md.

## Rules
- Never commit API keys or environment keys; use placeholders in docs.
- Don't overclaim. Anything unverified must be labelled as unverified.
- Commit messages end with the Co-Authored-By line used in the history.
