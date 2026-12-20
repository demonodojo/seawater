#!/usr/bin/env bash
# Prueba de integración del ORM contra questdb-rust: DELETE/UPDATE con WHERE, JOINs y transacciones
# reales sobre tests/sal/fixtures/db_it/main.sal.
#
# Base de datos:
# - SEAWATER_DB_URL / DATABASE_URL si están definidas (no se arranca nada).
# - si ya escucha QuestDB en 127.0.0.1:55433 (el compose de examples/blog), se usa esa.
# - si hay docker y el código de questdb-rust, se levanta un compose aislado (proyecto seawater-it).
# - si no hay ninguna de las anteriores, se omite la prueba (imprime "ok (omitido: ...)").
# - SEAWATER_REQUIRE_DB=1 convierte cualquier omisión en un fallo (obligatorio en CI).
set -uo pipefail
exec 2>&1

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FIX="$ROOT/tests/sal/fixtures/db_it"
SAL="${SAL_BIN:-$ROOT/../sal/target/debug/sal}"
case "$SAL" in
  /*) ;;
  *) SAL="$ROOT/$SAL" ;;
esac

if [ ! -x "$SAL" ]; then
  echo "FAIL db_integration: no se encuentra el compilador sal en $SAL (define SAL_BIN)"
  exit 1
fi

TMP="$(mktemp -d)"
COMPOSE_STARTED=""
cleanup() {
  if [ -n "$COMPOSE_STARTED" ]; then
    docker compose -p seawater-it -f "$ROOT/examples/blog/docker-compose.yml" down -v >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

log="$TMP/db_it.log"
url="${SEAWATER_DB_URL:-${DATABASE_URL:-}}"

if [ -z "$url" ]; then
  if (exec 3<>/dev/tcp/127.0.0.1/55433) 2>/dev/null; then
    url="questdb://admin:quest@127.0.0.1:55433/qdb"
  elif command -v docker >/dev/null 2>&1; then
    qdir="${QUESTDB_RUST_DIR:-$ROOT/../questdb-rust}"
    if [ ! -f "$qdir/Dockerfile" ]; then
      if [ "${SEAWATER_REQUIRE_DB:-0}" = "1" ]; then
        echo "FAIL db_integration: QuestDB requerido pero no disponible en $qdir"
        exit 1
      fi
      echo "ok (omitido: no hay SEAWATER_DB_URL/DATABASE_URL ni código de questdb-rust en $qdir)"
      exit 0
    fi
    if ! QUESTDB_RUST_DIR="$qdir" docker compose -p seawater-it -f "$ROOT/examples/blog/docker-compose.yml" up -d --wait >"$log" 2>&1; then
      echo "FAIL db_integration: no arranca questdb-rust con docker compose"
      cat "$log"
      exit 1
    fi
    COMPOSE_STARTED=1
    url="questdb://admin:quest@127.0.0.1:55433/qdb"
  else
    if [ "${SEAWATER_REQUIRE_DB:-0}" = "1" ]; then
      echo "FAIL db_integration: QuestDB requerido pero no disponible"
      exit 1
    fi
    echo "ok (omitido: sin SEAWATER_DB_URL/DATABASE_URL, sin questdb escuchando en 55433 y sin docker)"
    exit 0
  fi
fi

export DATABASE_URL="$url"
cd "$FIX" || { echo "FAIL db_integration: no existe $FIX"; exit 1; }

if ! "$SAL" install >"$log" 2>&1; then
  echo "FAIL db_integration: sal install"
  cat "$log"
  exit 1
fi

out="$("$SAL" run main.sal 2>"$TMP/run.log")"
code=$?
if [ $code -ne 0 ] || [ "$out" != "ok" ]; then
  echo "FAIL db_integration (código $code)"
  cat "$TMP/run.log"
  printf '%s\n' "$out"
  exit 1
fi

echo "ok"
