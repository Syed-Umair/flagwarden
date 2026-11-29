---
name: flagsmith-experiment
description: Run a complete A/B experiment with Flagsmith Experimentation and the official flagsmith CLI - hypothesis, multivariate flag, code wrapped in the flag, metric, experiment, start, results, winner recommendation, completion with rollout of the winner, and cleanup handoff. A human approves every Flagsmith write. Use when asked to A/B test, experiment with, or measure the impact of a change.
---

# Experiment

`F` = flag, `K` = environment key from step 0. `X` stands for `api/v1/environments/K`: write it out in full in every command, because the guard hook reads the key from the path. Run each write (`--yes`, POST; `feature create`/`variant add` run even without `--yes`) only after the human approves its step. A line starting `Error:` is a failure even if the exit code is 0.

## 0. Check (one command)
`flagsmith env list --jq '.[]|"\(.name) \(.api_key)"'`
If it fails, ask the human to run `flagsmith init` or set `FLAGSMITH_API_KEY` + `FLAGSMITH_PROJECT`. A 403 from `X/experiments/` means Experimentation is off on this instance: stop and say so.

## 1. Hypothesis (on your own, then one confirmation)
Propose 4 lines:
- Hypothesis, e.g. "treatment instead of control raises the <event> rate".
- The conversion event.
- Direction: `up` or `down`.
- Traffic: default 100%, split 50/50.

## 2. Approval A: the flag
```sh
flagsmith feature create F --value control --enabled --description "<hypothesis>" --yes --jq .id   # FID
flagsmith feature variant add F --value treatment --key treatment --weight 50 --yes   # VID in "(..)"; --weight is required
```

## 3. Code (on your own, as a PR)
- Branch on `getValue("F") == "treatment"` (or your SDK's equivalent) and keep control as the fallback.
- Identify the user so their assignment is sticky.
- At the conversion point, send `<event>` with the event-tracking call of the project's Flagsmith SDK.
- Test both branches. Run `gh pr create`, but do not merge.

## 4. Approval B: metric + experiment (created, not started)
```sh
echo '{"name":"<event>","aggregation":"occurrence","direction":"up","definition":{"version":1,"event":"<event>"}}' \
 | flagsmith api X/experiment-metrics/ -X POST --input - --jq .id                        # MID
echo '{"feature":FID,"name":"F","hypothesis":"<h>","metrics":[{"metric":MID,"expected_direction":"increase"}],
 "experiment_rollout":{"enabled":false,"rollout_percentage":100,"feature_state_value":{"type":"string","value":"control"},
 "multivariate_feature_state_values":[{"multivariate_feature_option":VID,"percentage_allocation":50}]}}' \
 | flagsmith api X/experiments/ -X POST --input - --jq '{id,status}'                     # EID, created
```

## 5. Approval C: start, only after the PR is merged and deployed
`flagsmith api X/experiments/EID/start/ -X POST --jq .status` should print `running`. To pause at any time: `flagsmith api X/experiments/EID/pause/ -X POST --jq .status`.

## 6. Results (on your own; refresh at most once every 5 min)
```sh
flagsmith api X/experiments/EID/results/refresh/ -X POST
flagsmith api X/experiments/EID/results/ --jq '.results|{as_of,err:.last_error_at,srm:.payload.srm_p_value,m:[.payload.metrics[]?|{metric_id,inference}]}'
```
429 = refreshed too recently. `as_of` null, `m:[]` or null inference: too few identities yet, or no warehouse (`err` set; self-hosted needs ClickHouse/Snowflake). Tell the human; recommend no winner from it.

## 7. Recommend (one line, with numbers)
- Winner: `chance_to_win >= 0.95` and `ci_low > 0`. For `down`, mirror the test.
- `srm < 0.01` means the traffic split is broken: recommend a pause, not a winner.
- No winner by the planned end date: recommend control.

## 8. Approval D: complete
`flagsmith api X/experiments/EID/complete/ -X POST -f rollout_decision=variant -F rollout_variant=VID --jq '{status,rollout_decision}'`
The decision can also be `control` or `disable`; those take no `rollout_variant`.

## 9. Handoff
Hand F to the flagsmith-flag-cleanup skill: hardcode the winner, then retire the flag.

## Rules
- On 409 `change_requests_enabled`: ask the human to approve the change request in the Flagsmith UI.
- Never start before the code has shipped. Never complete without approval D.

## Finish with 3 lines
`Experiment EID on F: <status>` / `Result: <variant> lift <x>% (CI a..b, P(win) p)` / `Next: <decision or cleanup>`
