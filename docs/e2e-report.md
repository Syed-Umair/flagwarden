# End-to-end test report (2026-11-29)

**Setup.** Local self-hosted Flagsmith (source mode, `experimentation_enabled: true`), project 1,
envs `development` and `production`, native `flagsmith` v2.0.0 binary (cli-verified quirk 3), and an admin
Organisation API key in `FLAGSMITH_API_KEY_localhost_8000`.

**Demo app.** `demo-app` is a scratch Node app with `src/{theme,checkout,banner,pricing}.js` reading
`dark_mode`, `new_checkout`, `legacy_banner` and `pricing_page_headline`, plus `node --test` tests and a fake
production error log for the incident. It is not part of this repo.

**Method.** A nested `claude -p` is not authenticated here, so I acted as the agent. For each skill I
followed `SKILL.md` step by step and ran exactly the commands it prescribes, with real names filled in.
Approval points were treated as "approved" and are logged below. After fixing bugs, I reset everything
(`SEED_RESET=1 scripts/seed.sh`) and re-ran all five flows with the final skill text. The final run is
what is reported here.

## Results

| Area | Result | Approval points hit |
|---|---|---|
| `/flags` | PASS | none (read-only) |
| flagsmith-rollout | PASS | plan + 5%, 25%, 50%, 100%, rollback |
| flagsmith-kill-switch | PASS | one approval (default + 1 override), restore |
| flagsmith-flag-cleanup | PASS (PR step simulated) | open PR, retire (archive + delete) |
| flagsmith-experiment | PASS up to the analytics (results null locally, handled) | A flag, B metric + experiment, C start, D complete |
| guard hook | PASS: 51/51 `test-guard.sh`, 46/46 real-command cases | n/a | (later raised to 85/85 after the independent review added bypass regressions)
| plugin manifests | PASS: `claude plugin validate .` reports no warnings | n/a |
| `scripts/test-fs.sh` | PASS 22/22 | n/a |

### /flags
`flagsmith flag list --no-input [-e production] --jq ...` printed one line per flag. `-e` accepts the
environment name. Change: the output now includes the override count, so the "cleanup candidate" hint is
based on data. The old "mark flags that look stale" had nothing to go on.

### Rollout (`new_checkout`, production)
I ran `env list`, then `flag get` (the rollback point) and the segment reuse check. Then I created the `rollout-new_checkout`
segment at 5% and enabled the override, and went on with `segment update` to 25 and then 50, `flag enable`,
deleting the override and the segment, and `flag disable` for the rollback. After each step I checked through the REST API
that the segment's `PERCENTAGE_SPLIT` value was 5/25/50 and the override was `enabled:true`.
The probes found **9, 35, 55, 100 and 0 out of 100** (an earlier run found 4, 32, 54, 100 and 0). I also ran
`eval --json` for user-1, user-2, user-3, alice and bob at 50%: 3 got `TARGETING_MATCH`, 2 got `DEFAULT`.
The mid-rollout rollback (`flag disable --segment`) took the probes to 0/100.

### Kill switch (`dark_mode`, production)
Setup (not part of the skill): I enabled dark_mode in prod and added an enabled `beta-users` override, to match
the stack trace in `logs/production-errors.log` (`theme.js:8`). Then I followed the skill. `git grep` found `theme.js:5`,
the live-flags list showed `dark_mode on=true ovr=1`, and the overrides list showed `beta-users`. After the one approval
I disabled the default and the override. `eval` printed false with no identity, false for `user-42`, and false for
`--trait plan=beta`, so the override was off too. The restore commands brought both back (true/true).

### Cleanup (`legacy_banner`)
The candidate pipeline listed legacy_banner (on everywhere) and new_checkout and pricing_page_headline (off,
so they need a question to the human). The age filter (90 days) kept only legacy_banner. `git grep` found 3 refs. I kept the ON path in
`banner.js`, updated the test (4/4 pass), created branch `flagwarden/cleanup-2026-11-29` and committed.
`gh pr create` printed `no git remotes found`, which was expected, so I **simulated** the merge with a local merge into main, and
`git grep -c legacy_banner main` came back empty. Then `feature update --archive` and `feature delete`, after which `feature get`
printed `not found`. I also checked the unarchive rollback before the delete.

### Experiment (`checkout_cta`, production)
- **Real:** `feature create --enabled --jq .id` (FID), `variant add --weight 50`, the code change on a branch
  with both branches tested, creating the metric (POST), creating the experiment (`status: created`), and
  `start` (`running`). The split was really served: 54 control and 46 treatment over 100 identities.
  `results/refresh` was accepted (a second call within 5 minutes returns 429, as the skill warns).
  `complete` with `rollout_decision=variant` + `rollout_variant` worked, and after it 100/100 identities got `treatment`.
- **Impossible locally:** results and exposures. `results` returns `as_of:null, payload:null` with
  `last_error_at` set, because no ClickHouse or Snowflake is connected. With the fixed jq, the skill now prints
  `{"as_of":null,"err":"...","m":[],"srm":null}` and tells the human there is no data and no winner.
  The step-7 winner rule (`chance_to_win`, `ci_low`, `srm_p_value`) is **unverified**. The completion with a
  winner was a simulated human override.
- **Not real here:** `gh pr create` (no remote), and the event-tracking call in the demo app is a stand-in
  `analytics.track`. I did not check whether the Flagsmith Node SDK has an experimentation event API.

### Hook
- `hooks/test-guard.sh`: 51 passed (45 before, plus 6 new regression cases).
- I fed Claude Code-shaped PreToolUse/PostToolUse JSON (`session_id`, `transcript_path`, `cwd`,
  `permission_mode`, `hook_event_name`, `tool_name:"Bash"`, `tool_input{command,description,timeout}`,
  `tool_use_id`) for 46 real commands taken from the skills, including multi-line and piped `api` bodies and `$(seq)` loops.
  All 21 reads and flag previews passed silently, and all 25 writes got `ask`. Production writes named by env got
  the `PRODUCTION write` reason. Post mode never emitted output. `.flagwarden/audit.log` got 25 `ask` and 25 `ran`
  lines and no reads, and the inline `FLAGSMITH_API_KEY_localhost_8000=...` was logged as `***`.
- I checked `hooks.json` against the current hooks docs (code.claude.com/docs/en/hooks). The event names `PreToolUse`/`PostToolUse`,
  the exact-match `"Bash"` matcher, `type: command`, `timeout` in seconds, the `${CLAUDE_PLUGIN_ROOT}` placeholder, the top-level
  `description`, and output via `hookSpecificOutput.permissionDecision` + `permissionDecisionReason` all match.

## Bugs found and fixed

1. **Hook let project-wide writes through unguarded (security).** It treated `segment create/update`,
   `feature create` and `variant add` without `--yes` as harmless previews, but the CLI **executes**
   them without `--yes` (verified). Only `flag update|enable|disable|delete`, `feature delete` and `segment delete`
   refuse. `guard-prod.sh` now exempts only those, and regression tests were added.
2. **Rollout skill broke after stage 1.** It defined `R=...` in one Bash call and used `${R/PCT/25}`
   in later calls. Claude Code does not keep shell variables between calls, so `--rules` would be empty. R is now a
   written-out literal.
3. **The rollout skill claimed every write previews without `--yes`.** That is false for `segment create/update`, and the skill now says so.
4. **Re-running a rollout created a duplicate `rollout-F` segment.** Segment names are not unique, and the next
   `segment update` then fails as "ambiguous". The skill now looks the segment up first and reuses it.
5. **`feature variant add` without `--weight` returned HTTP 500** (experiment step 2). `--weight 50` was added.
6. **Experiment results jq crashed** (`Error: cannot iterate over: null`) whenever there was no data, which
   the skill's own rule counts as a failure. It is now null-safe and shows `last_error_at`, and the skill tells the
   human that a warehouse is needed.
7. **Cleanup had no age-based staleness.** Lifecycle is not age-based, so an optional "D days" filter on
   `created_date` was added through `flagsmith api`.
8. **The skills used env keys**, so the hook could not recognise production (it asked anyway, with a generic reason). The skills now
   prefer the env name (`-e production`), which the CLI accepts everywhere.
9. **Write outputs were noisy.** `--jq .id/.enabled` was added so writes print one value instead of a 6 to 9 line block.
10. **`scripts/seed.sh` minted a new API key on every run.** It now reuses `SEED_API_KEY`/`FLAGSMITH_API_KEY` if that key
    works, and `SEED_RESET=1` restores the clean demo state (it drops extra flags, segments, experiments and metrics,
    and resets states and variants).
11. **Manifests:** `claude plugin validate` warned about the missing marketplace description and plugin
    icon. I added both (`assets/icon.png`, 512x512) and declared `network.hosts`.
12. `docs/cli-verified.md`: corrected quirk 4, added quirks 9–12, and replaced the real env keys with placeholders.

## Remaining unverified
- Experiment analytics (results payload shape, winner rule, SRM), because no warehouse is available locally.
- `gh pr create` / `gh pr view` (no GitHub remote). The merge was simulated locally.
- 409 `change_requests_enabled` handling (needs change requests enabled; I did not set up an approver).
- The skills running inside a real Claude Code session (no authenticated `claude -p`), including the
  hook's interactive `ask` prompt UI. Hook output was checked against the documented schema only.
- The project audit endpoint returns `count:0` on this instance (plan-gated), so the kill switch's
  "recent changes" step was only exercised in its empty form.
- The macOS native binary and Docker selfhost mode.
