#!/usr/bin/env bash
# Token footprint of every skills/*/SKILL.md.
#   desc  = frontmatter description (always in context once the plugin is installed)
#   file  = whole SKILL.md (loaded when the skill triggers)
# Columns: chars/4 approximation, plus a real tokenizer count when available
# (@anthropic-ai/tokenizer via node, else tiktoken cl100k_base via python).
# Usage: tools/token-count.sh [repo-root]
set -euo pipefail
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/flagwarden-tokenizer"

counter=""
if node -e "require('@anthropic-ai/tokenizer')" 2>/dev/null; then counter=node
elif [[ -d $cache/node_modules/@anthropic-ai/tokenizer ]] || \
     { mkdir -p "$cache" && timeout 60 npm i --silent --prefix "$cache" @anthropic-ai/tokenizer >/dev/null 2>&1; }; then
  export NODE_PATH="$cache/node_modules${NODE_PATH:+:$NODE_PATH}"; counter=node
elif python3 -c "import tiktoken; tiktoken.get_encoding('cl100k_base')" 2>/dev/null; then counter=python
fi

count() { # file -> tokens or "-"
  case "$counter" in
    node) node -e "const {countTokens}=require('@anthropic-ai/tokenizer');process.stdout.write(String(countTokens(require('fs').readFileSync(0,'utf8'))))" <"$1" ;;
    python) python3 -c "import sys,tiktoken;print(len(tiktoken.get_encoding('cl100k_base').encode(sys.stdin.read())),end='')" <"$1" ;;
    *) printf -- - ;;
  esac
}

label="${counter:-none}"; [[ $label == node ]] && label="anthropic-tokenizer"; [[ $label == python ]] && label="tiktoken-cl100k"
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
printf '%-26s %6s %6s %8s %19s %8s\n' skill words chars "~tok/4" "$label" "desc~tok"
tf=0; tt=0
for f in "$root"/skills/*/SKILL.md; do
  name="$(basename "$(dirname "$f")")"
  chars=$(wc -c <"$f"); words=$(wc -w <"$f")
  sed -n 's/^description: //p' "$f" | head -1 >"$tmp"
  desc=$(( $(wc -c <"$tmp") / 4 ))
  tok=$(count "$f")
  printf '%-26s %6d %6d %8d %19s %8d\n' "$name" "$words" "$chars" $((chars / 4)) "$tok" "$desc"
  tf=$((tf + chars / 4)); [[ $tok == - ]] || tt=$((tt + tok))
done
printf '%-26s %6s %6s %8d %19s\n' TOTAL "" "" "$tf" "$([[ $counter ]] && echo $tt || echo -)"
[[ -n $counter ]] || echo "(no tokenizer available: chars/4 is an approximation)"
