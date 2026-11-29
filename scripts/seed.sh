#!/usr/bin/env bash
# seed.sh — create demo data on a local Flagsmith and print the env vars to export.
# Idempotent: re-running reuses the user/org/project, and the API key in SEED_API_KEY or
# FLAGSMITH_API_KEY if it still works (otherwise it mints one).
#
#   scripts/seed.sh [base_url]        # default http://localhost:8000
#   SEED_RESET=1 scripts/seed.sh      # back to the clean demo state after a run-through
#
# Creates: admin user, org "Local Org", project "Demo", envs development+production,
# flags new_checkout, dark_mode, legacy_banner (ON everywhere, backdated so it shows
# as stale when the DB is reachable), pricing_page_headline (multivariate: bold/plain),
# and an admin Organisation (Master) API key.
# Env: SEED_EMAIL (admin@example.com), SEED_PASSWORD (FlagsmithLocal123!) — local dev only.
set -euo pipefail
BASE="${1:-${FLAGSMITH_BASE:-http://localhost:8000}}"; BASE="${BASE%/}"; B="$BASE/api/v1"
EMAIL="${SEED_EMAIL:-admin@example.com}"; PW="${SEED_PASSWORD:-FlagsmithLocal123!}"
J='Content-Type: application/json'

die() { echo "seed: $*" >&2; exit 1; }
call() { # method path [json]  (uses $AUTH)
  local out code
  out=$(curl -sS -X "$1" -w '\n%{http_code}' -H "$AUTH" -H "$J" ${3:+--data "$3"} "$B$2")
  code="${out##*$'\n'}"; out="${out%$'\n'*}"
  [[ "$code" -lt 400 ]] || die "HTTP $code $1 $2: ${out:0:300}"
  printf '%s\n' "$out"
}

curl -sf "$BASE/health/liveness/" >/dev/null || die "Flagsmith not reachable at $BASE (run scripts/selfhost.sh start)"

# user + session token
curl -s -X POST "$B/auth/users/" -H "$J" -d "$(jq -nc --arg e "$EMAIL" --arg p "$PW" \
  '{email:$e,password:$p,re_password:$p,first_name:"Local",last_name:"Admin"}')" >/dev/null || true
TOKEN=$(curl -s -X POST "$B/auth/login/" -H "$J" -d "$(jq -nc --arg e "$EMAIL" --arg p "$PW" '{email:$e,password:$p}')" | jq -r '.key // empty')
[[ -n "$TOKEN" ]] || die "login failed for $EMAIL"
AUTH="Authorization: Token $TOKEN"

ORG=$(call GET /organisations/ | jq -r '.results[] | select(.name=="Local Org") | .id' | head -1)
[[ -n "$ORG" ]] || ORG=$(call POST /organisations/ '{"name":"Local Org"}' | jq -r .id)
PROJ=$(call GET "/projects/?organisation=$ORG" | jq -r '.[] | select(.name=="Demo") | .id' | head -1)
[[ -n "$PROJ" ]] || PROJ=$(call POST /projects/ "{\"name\":\"Demo\",\"organisation\":$ORG}" | jq -r .id)

envkey() { call GET "/environments/?project=$PROJ" | jq -r --arg n "$1" '.results[] | select(.name==$n) | .api_key' | head -1; }
for e in development production; do
  [[ -n "$(envkey "$e")" ]] || call POST /environments/ "{\"name\":\"$e\",\"project\":$PROJ}" >/dev/null
done
DEV=$(envkey development); PROD=$(envkey production)

# Reuse a working key (SEED_API_KEY or FLAGSMITH_API_KEY) instead of minting one per run.
KEY="${SEED_API_KEY:-${FLAGSMITH_API_KEY:-}}"
if [[ -z "$KEY" ]] || ! curl -sf -o /dev/null -H "Authorization: Api-Key $KEY" "$B/organisations/"; then
  KEY=$(call POST "/organisations/$ORG/master-api-keys/" '{"name":"flagsmith-pilot","is_admin":true}' | jq -r .key)
fi
AUTH="Authorization: Api-Key $KEY"

# SEED_RESET=1: return to the clean demo state (drop extra flags, rollout segments,
# experiments and metrics; reset the demo flags below).
DEMO='new_checkout|dark_mode|legacy_banner|pricing_page_headline'
if [[ "${SEED_RESET:-}" == 1 ]]; then
  for k in "$DEV" "$PROD"; do
    for x in $(call GET "/environments/$k/experiments/?page_size=100" | jq -r '.results[]?.id'); do call DELETE "/environments/$k/experiments/$x/" >/dev/null; done
    for x in $(call GET "/environments/$k/experiment-metrics/?page_size=100" | jq -r '.results[]?.id'); do call DELETE "/environments/$k/experiment-metrics/$x/" >/dev/null; done
  done
  for x in $(call GET "/projects/$PROJ/segments/?page_size=100" | jq -r '.results[].id'); do call DELETE "/projects/$PROJ/segments/$x/" >/dev/null; done
  for x in $(call GET "/projects/$PROJ/features/?page_size=100" | jq -r --arg d "^($DEMO)\$" '.results[] | select(.name|test($d)|not) | .id'); do
    call DELETE "/projects/$PROJ/features/$x/" >/dev/null
  done
fi

fid() { call GET "/projects/$PROJ/features/?search=$1" | jq -r --arg n "$1" '.results[] | select(.name==$n) | .id' | head -1; }
mkfeat() { [[ -n "$(fid "$1")" ]] || call POST "/projects/$PROJ/features/" "$2" >/dev/null; fid "$1"; }
fsid() { call GET "/environments/$1/featurestates/?feature=$2" | jq -r '[.results[] | select(.feature_segment==null and .identity==null)][0].id'; }
setfs() { call PATCH "/environments/$1/featurestates/$(fsid "$1" "$2")/" "$3" >/dev/null; }

F_CHECKOUT=$(mkfeat new_checkout '{"name":"new_checkout","description":"New checkout flow"}')
F_DARK=$(mkfeat dark_mode '{"name":"dark_mode","description":"Dark theme"}')
F_LEGACY=$(mkfeat legacy_banner '{"name":"legacy_banner","description":"Old promo banner, fully rolled out","default_enabled":true}')
F_HEAD=$(mkfeat pricing_page_headline '{"name":"pricing_page_headline","description":"Pricing headline copy test","initial_value":"Simple pricing"}')

for k in "$DEV" "$PROD"; do
  setfs "$k" "$F_CHECKOUT" '{"enabled":false}'
  setfs "$k" "$F_LEGACY" '{"enabled":true}'
  setfs "$k" "$F_HEAD" '{"enabled":false,"feature_state_value":"Simple pricing"}'
done
setfs "$DEV" "$F_DARK" '{"enabled":true}'; setfs "$PROD" "$F_DARK" '{"enabled":false}'
if [[ "${SEED_RESET:-}" == 1 ]]; then
  for x in $(call GET "/projects/$PROJ/features/$F_HEAD/mv-options/" | jq -r '(.results // .)[].id'); do
    call DELETE "/projects/$PROJ/features/$F_HEAD/mv-options/$x/" >/dev/null
  done
fi
if [[ "$(call GET "/projects/$PROJ/features/$F_HEAD/mv-options/" | jq '(.results // .) | length')" == 0 ]]; then
  call POST "/projects/$PROJ/features/$F_HEAD/mv-options/" "{\"feature\":$F_HEAD,\"key\":\"bold\",\"type\":\"unicode\",\"string_value\":\"Pricing that scales\",\"default_percentage_allocation\":30}" >/dev/null
  call POST "/projects/$PROJ/features/$F_HEAD/mv-options/" "{\"feature\":$F_HEAD,\"key\":\"plain\",\"type\":\"unicode\",\"string_value\":\"Plans and pricing\",\"default_percentage_allocation\":20}" >/dev/null
fi

# Backdate legacy_banner so `fs stale` / lifecycle shows it (needs direct DB access; source mode).
DB_URL="${DATABASE_URL:-postgresql://flagsmith:flagsmith@localhost:5432/flagsmith}"
if command -v psql >/dev/null && psql "$DB_URL" -qtAc \
  "UPDATE features_featurestate SET updated_at=now()-interval '120 days', created_at=now()-interval '120 days' WHERE feature_id=$F_LEGACY;
   UPDATE features_feature SET created_date=now()-interval '120 days' WHERE id=$F_LEGACY;" >/dev/null 2>&1; then
  stale_note="legacy_banner backdated 120d"
else
  stale_note="legacy_banner not backdated (no DB access)"
fi

host=$(sed -E 's#^https?://##; s#/.*##; s#-#--#g; s#[.:]#_#g' <<<"$BASE")
cat <<EOF
# seeded: org=$ORG project=$PROJ dev=$DEV prod=$PROD; $stale_note
# login (UI/API): $EMAIL / $PW
# --- official CLI (@flagsmith/cli v2): key var is host-scoped for self-hosted
export FLAGSMITH_API_URL=$BASE
export FLAGSMITH_API_KEY_$host=$KEY
export FLAGSMITH_PROJECT=$PROJ
export FLAGSMITH_ENVIRONMENT=$DEV
export FLAGSMITH_NO_INPUT=1
# --- scripts/fs fallback (same URL/project; plain key var, header "Api-Key")
export FLAGSMITH_API_KEY=$KEY
EOF
