---
name: flagsmith-rollout
description: Roll a Flagsmith feature flag out gradually (e.g. 5% -> 25% -> 50% -> 100%) with the official flagsmith CLI - a percentage-split segment override, a measured split and health check per stage, one human approval per stage, and a one-command rollback. Use when asked to release, ramp up, canary or gradually enable a flag.
---

# Gradual rollout

`F` = flag, `E` = environment name (e.g. `production`, so the guard hook spots prod). Pass `-e E` on every call. Run each write only after the human approves its step; a `flag` write without `--yes` just previews (`2>&1 | head -1`), but `segment create/update` run at once. A line starting `Error:` is a failure even if the exit code is 0.

## 0. Check (one command)
`flagsmith env list --jq '.[]|"\(.name) \(.api_key)"'`
If it fails, ask the human to run `flagsmith init` or set `FLAGSMITH_API_KEY` + `FLAGSMITH_PROJECT` (self-hosted: `FLAGSMITH_API_URL` + `FLAGSMITH_API_KEY_<host>_<port>`).

## 1. On your own (read-only)
- `flagsmith flag get F -e E --jq '{enabled,value,segment_overrides}'` is the rollback point. If the flag is already enabled, there is nothing to roll out: say so and stop.
- `flagsmith segment list --jq '.[]|select(.name=="rollout-F")|.id'`: if it prints an id, `segment update` it instead of `create`.
- Propose in 3 lines: the stages (default 5,25,50,100), the health signal (error rate, logs, or a metric the user names), and the abort rule.

`R` = `'{"type":"ALL","rules":[{"type":"ANY","conditions":[{"operator":"PERCENTAGE_SPLIT","property":"$.identity.key","value":"PCT"}]}]}'`, PCT = stage %. Write it out in full each time (shell variables do not persist).

## 2. Approval 1: plan + first stage
```sh
flagsmith segment create rollout-F --rules R --yes --jq .id
flagsmith flag update F --segment rollout-F --enable -e E --yes --jq .enabled
```

## 3. Each later stage: one approval each
`flagsmith segment update rollout-F --rules R --yes --jq .id`
After every stage, measure the split with 100 throwaway identities; expect about PCT:
`for i in $(seq 100); do flagsmith eval F --identity probe-$i -e E --jq .enabled; done | grep -c true`
Check health and report one line, e.g. `25%: 24/100 probes on, errors 0.3%, ok`. If bad, roll back, report, stop.

## 4. At 100% (approval)
`flagsmith flag enable F -e E --yes --jq .enabled`, then `flagsmith flag delete F --segment rollout-F -e E --yes` and `flagsmith segment delete rollout-F --yes`. Suggest the flagsmith-flag-cleanup skill once stable.

## Rollback (ask first unless the human pre-approved it)
`flagsmith flag disable F --segment rollout-F -e E --yes --jq .enabled` (after step 4: `flagsmith flag disable F -e E --yes --jq .enabled`). The probe loop must then print 0.

## Rules
- In production, get one approval per stage. Never batch stages or skip the health check.
- On 409 `change_requests_enabled`: stop, ask the human to approve the change request in the Flagsmith UI, then re-run step 1.
- Segment rules are project-wide, but only E has the override.

## Finish with 3 lines
`F in E: <final>% (stages run)` / `Health: <signal> <result>` / `Rollback: <command>`
