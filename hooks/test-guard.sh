#!/usr/bin/env bash
# Tests for guard-prod.sh: feeds hook JSON on stdin, asserts the decision.
# Usage: hooks/test-guard.sh
set -u
here="$(cd "$(dirname "$0")" && pwd)"
guard="$here/guard-prod.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0 fail=0

# run <mode> <command> [VAR=val ...] -> prints decision (ask|deny|none)
run() {
  local mode="$1" c="$2"; shift 2
  local json; json="$(jq -cn --arg c "$c" --arg d "$tmp" \
    '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$d,tool_input:{command:$c}}')"
  local out
  out="$(env -u FLAGSMITH_ENVIRONMENT -u FLAGWARDEN_SAFE_ENVS -u FLAGWARDEN_PROD_POLICY -u FS_CONFIRM "$@" "$guard" "$mode" <<<"$json")"
  if [[ -z $out ]]; then echo none; else jq -r '.hookSpecificOutput.permissionDecision' <<<"$out"; fi
}

expect() { # want mode command [env...]
  local want="$1"; shift
  local got; got="$(run "$@")"
  if [[ $got == "$want" ]]; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL: want=$want got=$got :: $2"; fi
}

# Read-only commands pass silently
expect none pre 'flagsmith flag list --json --jq ".[]|.name"'
expect none pre 'flagsmith flag get checkout-v2 -e Production'
expect none pre 'flagsmith segment list'
expect none pre 'flagsmith evaluate checkout-v2 --identity u1 --jq .enabled'
expect none pre 'flagsmith api api/v1/environments/Production/experiments/7/results/'
expect none pre 'flagsmith config --jq .environment.value'
expect none pre 'git grep -n checkout_v2 && ls'
expect none pre 'echo "flagsmith flag update is a command"'

# Mutating commands against production ask
expect ask pre 'flagsmith flag disable checkout-v2 -e Production --yes'
expect ask pre 'flagsmith flag update checkout-v2 --environment=prod_key --enable --yes'
expect ask pre 'FLAGSMITH_ENVIRONMENT=live-eu flagsmith flag enable x --yes'
expect ask pre 'export FLAGSMITH_ENVIRONMENT=Production; flagsmith flag enable x --yes'
expect ask pre 'cd app && npx @flagsmith/cli flag update x --segment rollout-x --enable -e Production --yes'
expect ask pre 'flagsmith flag update x --enable --yes' FLAGSMITH_ENVIRONMENT=Production
expect ask pre 'bash -c "flagsmith flag disable x -e Production --yes"'
expect ask pre 'flagsmith flag list --jq ".[]|.name" | head; flagsmith flag disable x -e Production --yes'
# flagsmith.json fallback
echo '{"environment":"Production"}' >"$tmp/flagsmith.json"
expect ask pre 'flagsmith flag enable x --yes'
rm "$tmp/flagsmith.json"

# Project-wide changes always ask, even with a safe env
expect ask pre 'flagsmith segment update rollout-x --rules @r.json -e Development --yes' FLAGWARDEN_SAFE_ENVS=Development
expect ask pre 'flagsmith segment create rollout-x --rules @r.json --yes'
expect ask pre 'flagsmith feature delete old-flag --yes'
expect ask pre 'flagsmith feature create exp --value control --enabled --yes'
expect ask pre 'flagsmith feature variant add exp --value b --key b --yes'
expect ask pre 'flagsmith env delete Staging'
expect ask pre 'flagsmith -p 12 --jq .id feature delete x --yes'

# api: method or body decides
expect ask pre 'flagsmith api api/v1/environments/Production/experiments/7/start/ -X POST'
expect ask pre 'flagsmith api api/v1/environments/Production/experiment-metrics/ --input m.json'
expect ask pre 'flagsmith api api/v1/projects/12/features/9/ -X delete'
expect none pre 'flagsmith api api/v1/projects/12/features/ -X GET'
expect none pre 'flagsmith api api/v1/environments/Production/experiments/7/results/refresh/ -X POST'
expect ask pre 'flagsmith api api/v1/environments/Production/experiments/7/complete/ -X POST -f rollout_decision=control'
expect none pre 'flagsmith api api/v1/environments/Dev/experiments/7/start/ -X POST' FLAGWARDEN_SAFE_ENVS=Dev

# Non-prod env: ask unless on the safe list
expect ask pre 'flagsmith flag enable x -e Staging --yes'
expect ask pre 'flagsmith flag enable x --yes'
expect none pre 'flagsmith flag enable x -e Staging --yes' FLAGWARDEN_SAFE_ENVS=Development,Staging
mkdir -p "$tmp/.flagwarden"; echo Dev2 >"$tmp/.flagwarden/safe-envs"
expect none pre 'flagsmith flag enable x -e Dev2 --yes'
# prod pattern beats the safe list
expect ask pre 'flagsmith flag enable x -e Production --yes' FLAGWARDEN_SAFE_ENVS=Production
expect ask pre 'flagsmith flag enable x -e $PROD_ENV_KEY --yes'

# deny policy
expect deny pre 'flagsmith flag disable x -e Production --yes' FLAGWARDEN_PROD_POLICY=deny
expect ask pre 'flagsmith flag disable x -e Staging --yes' FLAGWARDEN_PROD_POLICY=deny

# Without --yes the CLI only previews (refuses with "pass --yes"): no prompt
expect none pre 'flagsmith flag disable x -e Production'
expect none pre 'flagsmith feature delete x'
expect none pre 'flagsmith segment delete rollout-x'
# these execute without --yes (verified): must still ask
expect ask pre 'flagsmith segment create rollout-x --rules @r.json'
expect ask pre 'flagsmith segment update rollout-x --rules @r.json'
expect ask pre 'flagsmith feature create x --value control'
expect ask pre 'flagsmith feature variant add x --key b --value b'
expect ask pre 'flagsmith feature update x --archive'
expect ask pre 'flagsmith flag update x --enable -e Production --yes=true'

# Bypass attempts (reviewer pass): all must ask
expect ask pre 'flagsmith flag enable x -e Production --yes=1'
expect ask pre 'flagsmith flag enable x -e Production --yes=t'
expect ask pre 'fl""agsmith flag enable x -e Production --yes'
expect ask pre 'f\lagsmith flag enable x -e Production --yes'
expect ask pre 'env -i flagsmith flag enable x -e Production --yes'
expect ask pre 'nice -n 5 flagsmith flag enable x -e Production --yes'
expect ask pre 'timeout 10 flagsmith flag enable x -e Production --yes'
expect ask pre 'xargs flagsmith flag enable -e Production --yes <<< x'
expect ask pre 'eval "flagsmith flag enable x -e Production --yes"'
expect ask pre 'if true; then flagsmith flag enable x -e Production --yes; fi'
expect ask pre '{ flagsmith flag enable x -e Production --yes; }'
expect ask pre 'true & flagsmith flag enable x -e Production --yes'
expect ask pre 'pnpm dlx @flagsmith/cli flag enable x -e Production --yes'
expect ask pre 'bunx @flagsmith/cli flag enable x -e Production --yes'
expect ask pre 'alias f=flagsmith; f flag disable x -e Production --yes'
expect ask pre 'F=flagsmith; $F flag disable x -e Production --yes'
expect ask pre 'script -qc "flagsmith flag disable x -e Production" /dev/null'
# raw Admin API via curl/wget
expect ask pre 'curl -X DELETE -H "Authorization: Api-Key k" http://localhost:8000/api/v1/projects/1/features/2/'
expect ask pre 'curl -sXPATCH http://localhost:8000/api/v1/environments/abc/featurestates/3/ -d {}'
expect ask pre 'curl -sd {} https://api.flagsmith.com/api/v1/features/featurestates/'
expect ask pre 'curl --request=put "$FLAGSMITH_API_URL/api/v1/projects/1/segments/2/" --json @s.json'
expect ask pre 'wget --method=DELETE https://api.flagsmith.com/api/v1/projects/1/'
expect none pre 'curl -X PATCH http://localhost:8000/api/v1/environments/Dev/featurestates/3/ -d {}' FLAGWARDEN_SAFE_ENVS=Dev
expect none pre 'curl -s -H "Authorization: Api-Key k" http://localhost:8000/api/v1/projects/'
expect none pre 'curl -sX GET http://localhost:8000/api/v1/projects/'
expect none pre 'curl -X POST https://example.com/upload -d x'
# scripts/fs: writes only run with FS_CONFIRM=yes
expect ask pre 'FS_CONFIRM=yes scripts/fs set x Production off'
expect ask pre 'export FS_CONFIRM=yes; ./scripts/fs delete x'
expect ask pre 'FS_CONFIRM=yes scripts/fs rollout x Development 10' FLAGWARDEN_SAFE_ENVS=Development
expect none pre 'FS_CONFIRM=yes scripts/fs set x Dev on' FLAGWARDEN_SAFE_ENVS=Dev
expect none pre 'scripts/fs set x Production off'
expect none pre 'FS_CONFIRM=yes scripts/fs get x Production'
expect none pre 'FLAGSMITH_API_URL=https://flagsmith.example.com flagsmith flag list'
expect none pre 'npm i -g @flagsmith/cli'

# post mode never emits a decision
expect none post 'flagsmith flag disable x -e Production --yes'

# Reason text and audit log
reason="$(jq -cn --arg c 'flagsmith flag disable checkout-v2 -e Production --yes' --arg d "$tmp" \
  '{tool_input:{command:$c},cwd:$d}' | "$guard" pre | jq -r .hookSpecificOutput.permissionDecisionReason)"
if [[ $reason == *PRODUCTION*"flag disable"*Production* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: reason: $reason"; fi

FLAGSMITH_API_KEY_LINE='FLAGSMITH_API_KEY=secret123 flagsmith flag enable x -e Production --yes'
jq -cn --arg c "$FLAGSMITH_API_KEY_LINE" --arg d "$tmp" '{tool_input:{command:$c},cwd:$d}' | "$guard" pre >/dev/null
log="$tmp/.flagwarden/audit.log"
if grep -q $'\task\tenv=Production\tscope=env\tflagsmith flag disable checkout-v2' "$log" \
  && grep -q $'\tran\t' "$log" && ! grep -q secret123 "$log" && grep -q 'FLAGSMITH_API_KEY=\*\*\*' "$log" \
  && ! grep -q $'\tflagsmith flag list --json' "$log"; then pass=$((pass + 1))
else fail=$((fail + 1)); echo "FAIL: audit log"; cat "$log"; fi

echo "guard tests: $pass passed, $fail failed"
[[ $fail == 0 ]]
