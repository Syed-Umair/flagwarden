#!/usr/bin/env bash
# Flagwarden guard: Claude Code hook for the Bash tool.
#   pre  (PreToolUse):  a mutating `flagsmith` command gets permissionDecision "ask"
#                       (or "deny" with FLAGWARDEN_PROD_POLICY=deny on prod) unless it
#                       targets an environment on the safe list. Read-only commands pass.
#                       Also covers curl/wget non-GET calls to a Flagsmith API URL,
#                       `FS_CONFIRM=yes scripts/fs set|rollout|delete`, and alias/variable
#                       indirection to the flagsmith binary (fails closed).
#   post (PostToolUse): records that an approved mutating command ran.
# Every mutating command is appended to .flagwarden/audit.log in the session cwd.
#
# Config (env vars):
#   FLAGWARDEN_PROD_PATTERN  ERE, case-insensitive, matched against the env name/key
#                            (default: prod|live)
#   FLAGWARDEN_SAFE_ENVS     comma-separated env names/keys that may be written without
#                            a prompt (e.g. "Development,Staging"); also read from
#                            .flagwarden/safe-envs (one per line). Never applies to
#                            project-wide changes or to prod-pattern matches.
#   FLAGWARDEN_PROD_POLICY   ask (default) | deny
set -u
set -f
mode="${1:-pre}"
input="$(cat)"

# Cheap prefilter on the raw JSON with quotes/backslashes removed (fl""agsmith, f\lagsmith).
norm="${input//[\\\"\']/}"
case "$norm" in *flagsmith* | *FS_CONFIRM* | */api/v1/*) ;; *) exit 0 ;; esac

emit() { # decision reason
  if command -v jq >/dev/null 2>&1; then
    jq -cn --arg d "$1" --arg r "$2" \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
  else
    local r="${2//\\/\\\\}"; r="${r//\"/\\\"}"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}\n' "$1" "$r"
  fi
}

if ! command -v jq >/dev/null 2>&1; then
  # Cannot parse safely: fail closed for anything that mentions flagsmith.
  [[ $mode == pre ]] && emit ask "Flagwarden: jq not installed, cannot classify this flagsmith command; confirm it manually."
  exit 0
fi

cmd="$(jq -r '.tool_input.command // empty' <<<"$input")"
cwd="$(jq -r '.cwd // empty' <<<"$input")"; cwd="${cwd:-$PWD}"
[[ -n $cmd ]] || exit 0

prod_re="${FLAGWARDEN_PROD_PATTERN:-prod|live}"

# --- classify --------------------------------------------------------------
# Sets: verb (e.g. "flag update"), scope (env|project), envval
verb="" scope="" envval="" confirmed=0
exported_env="$(grep -oE 'export +FLAGSMITH_ENVIRONMENT=[^ ;&|]+' <<<"$cmd" | tail -1 | sed 's/.*=//; s/["'\'']//g')"
fs_confirm=0
[[ ${FS_CONFIRM:-} == yes ]] && fs_confirm=1
grep -qE '(^|[^A-Za-z0-9_])FS_CONFIRM=["'\'']?yes' <<<"$cmd" && fs_confirm=1
# Flagsmith Admin API URL for curl/wget: a flagsmith host, $FLAGSMITH_* var, or a known path
api_url_re='flagsmith|/api/v1/(environments|projects|features|segments|organisations|identities|traits|experiments|environment-feature-versions|multivariate)'

# Words allowed before the real command: env assignments, launchers, their options/numbers.
launcher() {
  case "$1" in
    "" | *=* | -* | [0-9]* | npx | npm | pnpm | yarn | bun | bunx | dlx | exec | sudo | doas | env | command | builtin | \
    time | nohup | nice | ionice | timeout | stdbuf | setsid | xargs | eval | watch | chronic | \
    bash | sh | zsh | dash | ksh | if | then | else | elif | do | while | until | ! ) return 0 ;;
  esac
  return 1
}

classify_segment() {
  local -a w; read -ra w <<<"$1"
  local i n=${#w[@]} start=-1 inline_env="" t tool="" pty=0
  for ((i = 0; i < n; i++)); do
    t="${w[i]//[\"\'\`\{\}\\]/}"; w[i]="$t"
    if [[ $start -lt 0 ]]; then
      # the tool must be in command position (after env assignments / launchers)
      case "$t" in
        FLAGSMITH_ENVIRONMENT=*) inline_env="${t#*=}" ;;
        flagsmith | */flagsmith | @flagsmith/cli | @flagsmith/cli@*) start=$i tool=cli ;;
        curl | */curl | wget | */wget) start=$i tool=http ;;
        fs | */fs) start=$i tool=fs ;;
        script | */script | unbuffer | expect) pty=1 ;;  # a pty could answer the CLI's prompt
        *) launcher "$t" || return 1 ;;
      esac
    fi
  done
  [[ $start -ge 0 ]] || return 1
  [[ $tool == http ]] && { classify_http "${w[@]:start}"; return; }
  [[ $tool == fs ]] && { classify_fs "${w[@]:start+1}"; return; }

  local -a pos=(); local e="" method="" body=0 persist=0 create=0 yes=0
  for ((i = start + 1; i < n; i++)); do
    t="${w[i]}"
    case "$t" in
      -e | --environment) e="${w[i+1]:-}"; ((i++)) ;;
      --environment=*) e="${t#*=}" ;;
      -X | --method) method="${w[i+1]:-}"; ((i++)) ;;
      --method=*) method="${t#*=}" ;;
      -X?*) method="${t#-X}" ;;
      -F | -f | --field | --raw-field | --input) body=1; ((i++)) ;;
      --field=* | --raw-field=* | --input=*) body=1 ;;
      --persist) persist=1 ;;
      --yes) yes=1 ;;
      --yes=*) [[ ${t#*=} =~ ^(false|FALSE|False|f|F|0)$ ]] || yes=1 ;;
      --create-environment* | --create-project*) create=1; [[ $t == *=* ]] || ((i++)) ;;
      -p | --project | --jq | --api-url | -c | --config-path | --organisation | --sdk-api-url | --sdk-api-url=* | -H | --header)
        [[ $t == *=* ]] || ((i++)) ;;
      -*) ;;
      *) pos+=("$t") ;;
    esac
  done
  e="${e:-${inline_env:-$exported_env}}"
  local a="${pos[0]:-}" b="${pos[1]:-}" c="${pos[2]:-}" s=""
  method="$(tr '[:lower:]' '[:upper:]' <<<"$method")"
  case "$a" in
    flag) [[ $b =~ ^(update|enable|disable|delete|reorder)$ ]] && s=env ;;
    segment) [[ $b =~ ^(create|update|delete)$ ]] && s=project ;;
    feature)
      if [[ $b == variant ]]; then [[ $c =~ ^(add|update|delete)$ ]] && { s=project; b="variant $c"; }
      else [[ $b =~ ^(create|update|delete)$ ]] && s=project; fi ;;
    environment | env)
      if [[ $b == key ]]; then [[ $c =~ ^(create|delete)$ ]] && { s=project; b="key $c"; }
      else [[ $b =~ ^(create|update|delete|clone)$ ]] && s=project; fi ;;
    project | organisation | org) [[ $b =~ ^(create|update|delete)$ ]] && s=project ;;
    evaluate | eval) [[ $persist == 1 ]] && { s=env; b="--persist"; } ;;
    init) [[ $create == 1 ]] && { s=project; b="--create"; } ;;
    api)
      # results/exposures refresh only recomputes stats: treated as read-only
      if [[ $b =~ /(results|exposures)/refresh/?$ ]]; then :
      elif [[ $method =~ ^(POST|PUT|PATCH|DELETE)$ ]] || { [[ -z $method ]] && [[ $body == 1 ]]; }; then
        if [[ $b =~ environments/([^/]+)/ ]]; then s=env; e="${BASH_REMATCH[1]}"; else s=project; fi
        b="${method:-POST} $b"
      fi ;;
  esac
  [[ -n $s ]] || return 1
  verb="$a $b"; scope="$s"; envval="$e"; confirmed=$yes
  [[ $pty == 1 ]] && confirmed=1
  return 0
}

classify_http() { # curl|wget args... : non-GET request to a Flagsmith API URL
  local t m="" body=0 url="" prev=""
  for t in "${@:2}"; do
    case "$prev" in
      -X | -[a-zA-Z]*X | --request | --method) m="$t" ;;
    esac
    case "$t" in
      -X?* | -[a-zA-Z]*X?*) [[ $t =~ ^-[a-zA-Z]*X(.+)$ ]] && m="${BASH_REMATCH[1]}" ;;
      -[a-zA-Z]*[dFT]) body=1 ;;
      --request=* | --method=*) m="${t#*=}" ;;
      -d | -d?* | --data* | -F | -F?* | --form* | -T | --upload-file* | --json* | --post-data* | --post-file* | --body-data* | --body-file*) body=1 ;;
      -G | --get) m=GET ;;
    esac
    grep -qiE "$api_url_re" <<<"$t" && [[ $t == *://* || $t == *'$'* || $t == */api/v1/* ]] && url="$t"
    prev="$t"
  done
  m="$(tr '[:lower:]' '[:upper:]' <<<"$m")"
  [[ -n $url ]] || return 1
  [[ $m =~ ^(GET|HEAD|OPTIONS)$ ]] && return 1
  [[ -n $m || $body == 1 ]] || return 1
  if [[ $url =~ /environments/([^/]+)/ ]]; then scope=env; envval="${BASH_REMATCH[1]}"; else scope=project; fi
  verb="${1##*/} ${m:-POST} $url"; confirmed=1
  return 0
}

classify_fs() { # scripts/fs args...: writes only run with FS_CONFIRM=yes
  case "${1:-}" in
    set) scope=env; envval="${3:-}" ;;
    rollout | delete) scope=project ;;
    *) return 1 ;;
  esac
  verb="fs $1"; confirmed=$fs_confirm
  [[ $fs_confirm == 1 ]] || { verb=""; return 1; }
  return 0
}

segments="$(sed -E 's/[;&|()`]|\$\(/\n/g' <<<"$cmd")"
while IFS= read -r seg; do
  classify_segment "$seg" && break
done <<<"$segments"

# Indirection we cannot follow (alias f=flagsmith, F=flagsmith; $F ...): fail closed.
if [[ -z $verb ]] && grep -qE '(alias +|^|[ ;&|(])[A-Za-z_][A-Za-z0-9_]*=["'\'']?([^ ;&|"'\'']*/)?(flagsmith|@flagsmith/cli)([ ;&|"'\'']|@|$)' <<<"$cmd"; then
  verb="indirect flagsmith invocation" scope=project confirmed=1
fi

[[ -n $verb ]] || exit 0   # read-only: pass silently

# Without --yes and without a TTY only these CLI writes refuse and print
# "Error: pass --yes to confirm ..." (verified in docs/cli-verified.md): a free preview.
# segment create/update, feature create/update and variant add run WITHOUT --yes.
if [[ $confirmed == 0 && $verb =~ ^(flag (update|enable|disable|delete)|segment delete|feature delete)$ ]]; then
  exit 0
fi

# Fall back to the session's configured environment.
if [[ $scope == env && -z $envval ]]; then
  envval="${FLAGSMITH_ENVIRONMENT:-}"
  [[ -z $envval && -f $cwd/flagsmith.json ]] && envval="$(jq -r '.environment // empty' "$cwd/flagsmith.json" 2>/dev/null)"
fi

# --- audit -----------------------------------------------------------------
log() { # status
  local dir="$cwd/.flagwarden" clean
  mkdir -p "$dir" 2>/dev/null || return 0
  clean="$(tr '\n' ' ' <<<"$cmd" | sed -E 's/(FLAGSMITH_API_KEY[A-Za-z0-9_]*=)[^ ]+/\1***/g; s/(Authorization: *[A-Za-z-]+ +)[^"'\'' ]+/\1***/g; s/ +$//')"
  printf '%s\t%s\tenv=%s\tscope=%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "${envval:--}" "$scope" "$clean" >>"$dir/audit.log" 2>/dev/null
  return 0
}

if [[ $mode == post ]]; then log ran; exit 0; fi

# --- decide ----------------------------------------------------------------
is_prod=0
[[ -n $envval ]] && grep -qiE "$prod_re" <<<"$envval" && is_prod=1

is_safe=0
if [[ $scope == env && -n $envval && $is_prod == 0 ]]; then
  safe="${FLAGWARDEN_SAFE_ENVS:-}"
  [[ -f $cwd/.flagwarden/safe-envs ]] && safe="$safe,$(tr '\n' ',' <"$cwd/.flagwarden/safe-envs")"
  IFS=',' read -ra list <<<"$safe"
  for s in "${list[@]}"; do
    s="$(tr -d '[:space:]' <<<"$s")"
    [[ -n $s && $s == "$envval" ]] && is_safe=1
  done
fi

if [[ $is_safe == 1 ]]; then log pass; exit 0; fi

if [[ $is_prod == 1 ]]; then
  reason="Flagwarden: PRODUCTION write ($verb, env=$envval). Approve only if you asked for this exact change."
  if [[ ${FLAGWARDEN_PROD_POLICY:-ask} == deny ]]; then
    log deny; emit deny "$reason Blocked by FLAGWARDEN_PROD_POLICY=deny; run it yourself."; exit 0
  fi
elif [[ $scope == project ]]; then
  reason="Flagwarden: project-wide write ($verb) affects every environment, including production."
elif [[ -z $envval ]]; then
  reason="Flagwarden: flagsmith write ($verb) with no environment resolved; it may hit production."
else
  reason="Flagwarden: flagsmith write ($verb) to env=$envval, which is not in FLAGWARDEN_SAFE_ENVS; treat as production."
fi
log ask
emit ask "$reason"
exit 0
