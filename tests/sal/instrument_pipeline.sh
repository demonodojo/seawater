#!/usr/bin/env bash
# Compila la app mínima del fixture con --instrument y ejecuta 20 peticiones completas.
# Falla si el instrumentador emite cualquier evento (LEAK, OOB, ...): con SAL_INSTRUMENT_STRICT=1
# también cuentan los bloques efímeros, así que un pipeline sin fugas no debe dejar nada vivo.
set -uo pipefail
exec 2>&1

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
FIX="$ROOT/tests/sal/fixtures/leak_app"
SAL="${SAL_BIN:-$ROOT/../sal/target/debug/sal}"
case "$SAL" in
  /*) ;;
  *) SAL="$ROOT/$SAL" ;;
esac

if [ ! -x "$SAL" ]; then
  echo "FAIL test_instrument: no se encuentra el compilador sal en $SAL (define SAL_BIN)"
  exit 1
fi

cd "$FIX" || { echo "FAIL test_instrument: no existe $FIX"; exit 1; }
mkdir -p target
log="$FIX/target/instrument.log"

"$SAL" install >"$log" 2>&1
if [ $? -ne 0 ]; then
  echo "FAIL test_instrument: sal install"
  cat "$log"
  exit 1
fi

"$SAL" -o target/leak_app build --instrument main.sal >"$log" 2>&1
if [ $? -ne 0 ]; then
  echo "FAIL test_instrument: no compila el fixture con --instrument"
  cat "$log"
  exit 1
fi

SAL_INSTRUMENT=1 SAL_INSTRUMENT_STRICT=1 ./target/leak_app >/dev/null 2>"$log"
code=$?
if [ $code -ne 0 ]; then
  echo "FAIL test_instrument: el pipeline terminó con código $code bajo --instrument"
  cat "$log"
  exit 1
fi

if [ -s "$log" ]; then
  echo "FAIL test_instrument: --instrument emitió eventos"
  cat "$log"
  exit 1
fi

echo "ok"
