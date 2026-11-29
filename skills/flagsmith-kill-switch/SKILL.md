---
name: flagsmith-kill-switch
description: Incident response with the official flagsmith CLI - find the Flagsmith flag behind a failing feature, turn it off (default and segment overrides) after one human approval, verify via evaluation, and record the way back. Use when something is broken in production and a feature flag may be the cause.
---

# Kill switch

`E` = environment name (e.g. `production`, so the guard hook spots prod). Pass `-e E` on every call. Work fast: read-only steps need no approval. A line starting `Error:` is a failure even if the exit code is 0.

## 0. Check (one command)
`flagsmith env list --jq '.[]|"\(.name) \(.api_key)"'`
If it fails, ask the human to run `flagsmith init` or set `FLAGSMITH_API_KEY` + `FLAGSMITH_PROJECT` (self-hosted: `FLAGSMITH_API_URL` + `FLAGSMITH_API_KEY_<host>_<port>`).

## 1. On your own (read-only, run in parallel)
- Code: grep the failing path for flag checks, e.g. `git grep -nE "hasFeature|isFeatureEnabled|getValue|get_flag|is_feature_enabled|useFlags" -- <dir>`.
- Flags that are live in E: `flagsmith flag list -e E --jq '.[]|select(.enabled or .segment_overrides>0)|"\(.feature) on=\(.enabled) ovr=\(.segment_overrides)"'`
- Recent changes: `flagsmith api api/v1/projects/$FLAGSMITH_PROJECT/audit/ --jq '.results[:10][]|"\(.created_date) \(.log)"'` (may be empty: plan-gated)
- For each candidate F, list its enabled overrides. Disabling the default does not turn these off: `flagsmith flag list --feature F -e E --jq '.[]|select(.enabled)|.segment.name'`
- Present at most 3 candidates, most likely first. For each: name, why it matches, current state, overrides.

## 2. One approval
Ask: "Disable `F` in `E` (and overrides S1, S2)? Restore command: ...". If yes:
```sh
flagsmith flag disable F -e E --yes --jq .enabled
flagsmith flag disable F --segment S1 -e E --yes --jq .enabled   # once per enabled override
```
On 409 `change_requests_enabled`: tell the human to approve the change request in the Flagsmith UI now, and keep checking step 3.

## 3. Verify
`flagsmith eval F -e E --jq .enabled` must print `false`. Also run it with `--identity <affected user>` if you know one, and with `--identity probe --trait k=v` matching each disabled override. If it still prints true, SDK caching may be the cause: recheck after a minute, then look for identity overrides with `flagsmith flag list --feature F --identities -e E`.

## Restore (only when the human asks)
`flagsmith flag enable F -e E --yes --jq .enabled`, plus `--segment S` for each override you disabled.

## Finish
3 lines: `Disabled F in E at <UTC time>` / `Was: on, overrides S1,S2` / `Restore: <command>`. Then offer a 5-line incident note: time, symptom, flag, action, follow-up.
