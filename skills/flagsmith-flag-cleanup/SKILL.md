---
name: flagsmith-flag-cleanup
description: Retire finished Flagsmith feature flags end to end with the official flagsmith CLI - find flags that serve the same state in every environment with no overrides, hardcode the served code path in a pull request, and archive/delete the flag only after the PR is merged and a human approves. Use for flag debt, stale flags or "remove flag X" requests.
---

# Flag cleanup

Run each Flagsmith write only after the human approves its step (`feature update` runs even without `--yes`). A line starting `Error:` is a failure even if the exit code is 0.

## 0. Check (one command)
`flagsmith env list --jq '.[]|"\(.name) \(.api_key)"'`. Keep the keys (K1..Kn) for the next step.
If it fails, ask the human to run `flagsmith init` or set `FLAGSMITH_API_KEY` + `FLAGSMITH_PROJECT` (self-hosted: `FLAGSMITH_API_URL` + `FLAGSMITH_API_KEY_<host>_<port>`).

## 1. Candidates (on your own)
List flags with the same state and value in all n environments and no segment or identity overrides:
```sh
for k in K1 K2; do flagsmith flag list -e $k --jq '.[]|select(.segment_overrides+.identity_overrides==0)|"\(.feature) \(.enabled) \(.value) \(.lifecycle_stage)"'; done | sort | uniq -c | awk -v n=<n> '$1==n{$1="";print}'
```
If the user named flags, keep only those. For a minimum age of D days (lifecycle is not age-based): `flagsmith api "api/v1/projects/$FLAGSMITH_PROJECT/features/?page_size=100" --jq '.results[]|select(.created_date<(now-D*86400|todate))|.name'`. Drop lifecycle `permanent`. A flag that is off everywhere may be unreleased work: ask about it.

## 2. Code change (on your own, on a branch)
- Run `git grep -n "F"`, and also search the snake_case and camelCase forms.
- Replace each check with the branch that is actually served: ON keeps the enabled path, OFF keeps the fallback, and a value becomes a literal. Delete the dead code and unused imports. Run the tests.
- Build a table: `flag | served state | refs removed | files`.

## 3. Approval 1: open the PR
Show the table and the diff stat, and let the human pick the flags. Then run `git switch -c flagwarden/cleanup-<date>`, commit, and run `gh pr create`. Do not merge.

## 4. Approval 2: retire in Flagsmith, one flag at a time, only after merge
First confirm three things: `gh pr view <n> --json state --jq .state` prints `MERGED`, `git fetch && git grep -c "F" origin/main` finds nothing, and the human says the change is deployed.
1. `flagsmith feature update F --archive --yes --jq .id` (reversible; SDKs still get F).
2. After a quiet period, or now if the human says so: `flagsmith feature delete F --yes`. This removes F from every environment and cannot be undone.

## Rollback
Before the delete: `flagsmith feature update F --unarchive --yes`, then revert the PR. After the delete: `flagsmith feature create F --value <v> [--enabled] --yes`, then revert the PR.

## Rules
- Never delete a flag that still has code references, has overrides, or differs between environments.
- On 409 `change_requests_enabled`: ask the human to approve the change request in the Flagsmith UI.

## Finish with 3 lines
`Removed from code: <flags> (PR <url>)` / `Flagsmith: archived <..>, deleted <..>` / `Skipped: <flag: reason>`
