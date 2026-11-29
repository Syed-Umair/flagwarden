#!/usr/bin/env bash
# selfhost.sh — run a local Flagsmith API for trying this plugin.
#
#   scripts/selfhost.sh start     # start (installs on first run), API on http://localhost:8000
#   scripts/selfhost.sh stop | status | logs
#   scripts/seed.sh               # then create demo org/project/envs/flags + API key
#
# Two modes (FLAGSMITH_SELFHOST_MODE=docker|source, default: docker if the
# daemon is up and can pull images, otherwise source):
#   docker  postgres + flagsmith/flagsmith image (needs Docker Hub access)
#   source  git clone of Flagsmith api/ at $FLAGSMITH_REF, uv venv, local
#           PostgreSQL (16), gunicorn. This is the mode verified in CI-less
#           sandboxes where Docker Hub is blocked.
#
# Env: FLAGSMITH_PORT (8000), FLAGSMITH_REF (v2.295.2), FLAGSMITH_HOME
# (~/.flagsmith-selfhost), EXPERIMENTATION_ENABLED (true).
# Local dev only: fixed secret key and DB password. Do not expose to a network.
set -euo pipefail

PORT="${FLAGSMITH_PORT:-8000}"
REF="${FLAGSMITH_REF:-v2.295.2}"
HOME_DIR="${FLAGSMITH_HOME:-$HOME/.flagsmith-selfhost}"
SRC="$HOME_DIR/flagsmith"; VENV="$HOME_DIR/venv"; LOG="$HOME_DIR/api.log"; PIDF="$HOME_DIR/api.pid"
DB_URL="postgresql://flagsmith:flagsmith@localhost:5432/flagsmith"
mkdir -p "$HOME_DIR"

api_env() {
  export DATABASE_URL="$DB_URL" DJANGO_SETTINGS_MODULE=app.settings.production \
    DJANGO_SECRET_KEY=local-dev-secret-not-for-prod DJANGO_ALLOWED_HOSTS='*' \
    TASK_RUN_METHOD=SYNCHRONOUSLY PGGSSENCMODE=disable \
    EXPERIMENTATION_ENABLED="${EXPERIMENTATION_ENABLED:-true}"
  unset ANALYTICS_DATABASE_URL
}

wait_up() {
  for _ in $(seq 1 60); do
    curl -sf "http://localhost:$PORT/health/liveness/" >/dev/null 2>&1 && { echo "Flagsmith up: http://localhost:$PORT (API: http://localhost:$PORT/api/v1)"; return 0; }
    sleep 2
  done
  echo "Flagsmith did not come up; see: $0 logs" >&2; return 1
}

pick_mode() {
  [[ -n "${FLAGSMITH_SELFHOST_MODE:-}" ]] && { echo "$FLAGSMITH_SELFHOST_MODE"; return; }
  if docker info >/dev/null 2>&1 && docker pull -q flagsmith/flagsmith:latest >/dev/null 2>&1; then echo docker; else echo source; fi
}

# ---------- docker mode ----------
docker_start() {
  docker network inspect flagsmith >/dev/null 2>&1 || docker network create flagsmith >/dev/null
  docker ps -a --format '{{.Names}}' | grep -qx flagsmith-db || docker run -d --name flagsmith-db --network flagsmith \
    -e POSTGRES_USER=flagsmith -e POSTGRES_PASSWORD=flagsmith -e POSTGRES_DB=flagsmith \
    -v flagsmith-pg:/var/lib/postgresql/data postgres:15-alpine >/dev/null
  docker start flagsmith-db >/dev/null
  docker ps -a --format '{{.Names}}' | grep -qx flagsmith || docker run -d --name flagsmith --network flagsmith -p "$PORT:8000" \
    -e DATABASE_URL=postgresql://flagsmith:flagsmith@flagsmith-db:5432/flagsmith \
    -e DJANGO_ALLOWED_HOSTS='*' -e DJANGO_SECRET_KEY=local-dev-secret-not-for-prod \
    -e TASK_RUN_METHOD=SYNCHRONOUSLY -e ENABLE_ADMIN_ACCESS_USER_PASS=true \
    -e EXPERIMENTATION_ENABLED="${EXPERIMENTATION_ENABLED:-true}" \
    flagsmith/flagsmith:latest >/dev/null
  docker start flagsmith >/dev/null
  wait_up
}

# ---------- source mode ----------
find_uv() { # Flagsmith's uv.lock needs uv >= 0.13.7; old copies on PATH are common
  local c v
  for c in uv /usr/local/bin/uv "$HOME/.local/bin/uv" "$HOME/.cargo/bin/uv"; do
    v=$("$c" --version 2>/dev/null | awk '{print $2}') || continue
    [[ -n "$v" ]] && [[ "$(printf '%s\n0.13.7\n' "$v" | sort -V | head -1)" == 0.13.7 ]] && { echo "$c"; return; }
  done
  python3 -m uv --version >/dev/null 2>&1 && { echo "python3 -m uv"; return; }
  return 1
}

src_install() {
  UV=$(find_uv) || { echo "need uv >= 0.13.7: pip install 'uv>=0.13.7' (or: uv self update)" >&2; exit 1; }
  if [[ ! -d "$SRC/.git" ]]; then
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$REF" --filter=blob:none --sparse https://github.com/Flagsmith/flagsmith.git "$SRC"
    git -C "$SRC" sparse-checkout set api
  fi
  if [[ ! -x "$VENV/bin/flagsmith" ]]; then
    $UV venv -q --clear "$VENV" -p 3.13
    (cd "$SRC/api" && VIRTUAL_ENV="$VENV" $UV sync -q --active --frozen --no-dev)
  fi
}

src_db() {
  command -v pg_ctlcluster >/dev/null || command -v pg_ctl >/dev/null || { echo "need PostgreSQL (apt install postgresql)" >&2; exit 1; }
  service postgresql start >/dev/null 2>&1 || pg_ctlcluster 16 main start 2>/dev/null || true
  for _ in $(seq 1 15); do pg_isready -q -h localhost && break; sleep 1; done
  su postgres -c "psql -tAc \"SELECT 1 FROM pg_roles WHERE rolname='flagsmith'\"" | grep -q 1 \
    || su postgres -c "psql -qc \"CREATE USER flagsmith WITH PASSWORD 'flagsmith' CREATEDB;\""
  su postgres -c "psql -tAc \"SELECT 1 FROM pg_database WHERE datname='flagsmith'\"" | grep -q 1 \
    || su postgres -c "psql -qc 'CREATE DATABASE flagsmith OWNER flagsmith;'"
}

src_start() {
  if [[ -f "$PIDF" ]] && kill -0 "$(cat "$PIDF")" 2>/dev/null; then wait_up; return; fi
  src_install; src_db; api_env
  (cd "$SRC/api" && "$VENV/bin/python" manage.py migrate -v0 && "$VENV/bin/python" manage.py createcachetable -v0)
  cd "$SRC/api"
  nohup "$VENV/bin/flagsmith" start --bind "0.0.0.0:$PORT" api </dev/null >"$LOG" 2>&1 &
  echo $! >"$PIDF"; cd - >/dev/null
  wait_up
}

src_stop() {
  if [[ -f "$PIDF" ]]; then kill "$(cat "$PIDF")" 2>/dev/null || true; rm -f "$PIDF"; fi  # gunicorn master stops its workers
  echo stopped
}

case "${1:-start}" in
  start) m=$(pick_mode); echo "mode: $m"; [[ "$m" == docker ]] && docker_start || src_start ;;
  stop) docker rm -f flagsmith >/dev/null 2>&1 || true; src_stop ;;
  status) curl -s "http://localhost:$PORT/version/" | jq -c . 2>/dev/null || echo down ;;
  logs) if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx flagsmith; then docker logs --tail 50 flagsmith; else tail -50 "$LOG"; fi ;;
  *) sed -n '2,16p' "$0"; exit 2 ;;
esac
