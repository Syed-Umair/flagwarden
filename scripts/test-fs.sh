#!/usr/bin/env bash
# test-fs.sh — smoke-test scripts/fs against a live Flagsmith (e.g. scripts/selfhost.sh + seed.sh).
# Needs FLAGSMITH_API_URL, FLAGSMITH_API_KEY, FLAGSMITH_PROJECT; envs "development" and
# "production" must exist. Creates and deletes a throwaway flag (fs_smoke_<pid>) and its
# rollout segment; demo flags are only read.
#   scripts/test-fs.sh
set -uo pipefail
FS="$(cd "$(dirname "$0")" && pwd)/fs"
: "${FLAGSMITH_API_KEY:?}" "${FLAGSMITH_PROJECT:?}"
API="${FLAGSMITH_API_URL:-http://localhost:8000}"; API="${API%/}"; [[ "$API" == */api/v1 ]] || API="$API/api/v1"
H="Authorization: Api-Key $FLAGSMITH_API_KEY"
FLAG="fs_smoke_$$"; ENV=development
pass=0; fail=0

# check <name> <expected-rc> <grep-regex> -- cmd...
check() {
  local name="$1" want="$2" re="$3"; shift 4
  local out rc; out=$("$@" 2>&1); rc=$?
  if [[ "$rc" == "$want" ]] && grep -Eq -- "$re" <<<"$out"; then
    pass=$((pass+1)); printf 'ok   %s\n' "$name"
  else
    fail=$((fail+1)); printf 'FAIL %s (rc=%s want %s)\n%s\n' "$name" "$rc" "$want" "$(sed 's/^/     | /' <<<"$out" | head -8)"
  fi
}

curl -sf -o /dev/null -H "$H" "$API/projects/" || { echo "cannot reach $API with this key"; exit 1; }
curl -sf -o /dev/null -X POST -H "$H" -H 'Content-Type: application/json' \
  -d "{\"name\":\"$FLAG\",\"project\":$FLAGSMITH_PROJECT}" "$API/projects/$FLAGSMITH_PROJECT/features/" \
  || { echo "could not create $FLAG"; exit 1; }

unset FS_CONFIRM
check "projects"            0 $'^[0-9]+\t'                 -- "$FS" projects
check "envs"                0 $'^development\t'            -- "$FS" envs
check "flags"               0 "^$FLAG"$'\t'"created="       -- "$FS" flags
check "flags <env>"         0 "^$FLAG"$'\toff'              -- "$FS" flags "$ENV"
check "get"                 0 $'^off\tvalue=\tupdated='     -- "$FS" get "$FLAG" "$ENV"
check "get missing"         2 "not found"                   -- "$FS" get no_such_flag_xyz "$ENV"
check "set dry-run"         3 "^DRY-RUN: $FLAG in $ENV: off -> on" -- "$FS" set "$FLAG" "$ENV" on
check "set dry-run no-op"   0 $'\toff\t|\toff$'             -- "$FS" flags "$ENV"
check "set on+value"        0 "^OK ON value=hello world$"   -- env FS_CONFIRM=yes "$FS" set "$FLAG" "$ENV" on "hello world"
check "get after set"       0 $'^ON\tvalue=hello world'     -- "$FS" get "$FLAG" "$ENV"
check "set off"             0 "^OK off value=hello world$"  -- env FS_CONFIRM=yes "$FS" set "$FLAG" "$ENV" off
check "rollout dry-run"     3 "^DRY-RUN: .*10% via segment rollout-$FLAG" -- "$FS" rollout "$FLAG" "$ENV" 10
check "rollout bad pct"     2 "percent 0-100"               -- "$FS" rollout "$FLAG" "$ENV" 150
check "rollout create"      0 "^OK created rollout-$FLAG, override ON in $ENV now 10%" -- env FS_CONFIRM=yes "$FS" rollout "$FLAG" "$ENV" 10
check "rollout update"      0 "^OK rollout-$FLAG now 50%"   -- env FS_CONFIRM=yes "$FS" rollout "$FLAG" "$ENV" 50
check "rollout 2nd env"     0 "override ON in production now 50%" -- env FS_CONFIRM=yes "$FS" rollout "$FLAG" production 50
check "get shows override"  0 "override segment=rollout-$FLAG priority=[0-9]+ ON" -- "$FS" get "$FLAG" "$ENV"
check "stale (0 days)"      0 ""                            -- "$FS" stale "$ENV" 0
check "stale bad env"       2 "no env"                      -- "$FS" stale nope
check "delete dry-run"      3 "^DRY-RUN: DELETE flag $FLAG" -- "$FS" delete "$FLAG"
check "delete"              0 "^OK deleted $FLAG$"          -- env FS_CONFIRM=yes "$FS" delete "$FLAG"
check "gone"                2 "not found"                   -- "$FS" get "$FLAG" "$ENV"

# cleanup the rollout segment
sid=$(curl -s -H "$H" "$API/projects/$FLAGSMITH_PROJECT/segments/?q=rollout-$FLAG" | jq -r '.results[0].id // empty')
[[ -n "$sid" ]] && curl -s -o /dev/null -X DELETE -H "$H" "$API/projects/$FLAGSMITH_PROJECT/segments/$sid/"

echo "pass=$pass fail=$fail"
[[ "$fail" == 0 ]]
