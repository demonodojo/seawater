#!/usr/bin/env bash
# Comprueba los generadores de bin/seawater sobre apps temporales:
# - `new` y `generate scaffold` emiten despacho con match (&c.controller / &c.action).
# - `generate controller` inserta una rama `match` en un app_dispatch moderno y una rama `if`
#   en uno antiguo (apps generadas antes del cambio).
# - las apps resultantes compilan con el compilador actual.
set -uo pipefail
exec 2>&1

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SAL="${SAL_BIN:-$ROOT/../sal/target/debug/sal}"
case "$SAL" in
  /*) ;;
  *) SAL="$ROOT/$SAL" ;;
esac

if [ ! -x "$SAL" ]; then
  echo "FAIL test_generator: no se encuentra el compilador sal en $SAL (define SAL_BIN)"
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL test_generator: $*"; exit 1; }
have() { grep -q -- "$2" "$1" || fail "falta «$2» en $1"; }
hasnt() { grep -q -- "$2" "$1" && fail "sobra «$2» en $1"; }

export SAL_BIN="$SAL"
cd "$TMP" || fail "no se puede entrar en $TMP"

# --- new: despacho con match -------------------------------------------------
"$ROOT/bin/seawater" new blog >/dev/null || fail "seawater new blog"
have blog/Sal.toml 'pgsal = { git = "https://github.com/demonodojo/pgsal.git", version = "=0.2.0" }'
have blog/Sal.toml 'salkit = { git = "https://github.com/demonodojo/salkit.git", version = "=0.2.1" }'
have blog/config/routes.sal 'match &c.controller'
have blog/app/controllers/pages_controller.sal 'match &c.action'
have blog/app/controllers/pages_controller.sal 'return pages_home(c, db)'

# --- generate scaffold: rama match + controller + modelo + migración ---------
(cd blog && "$ROOT/bin/seawater" generate scaffold post title:string body:text published:boolean >/dev/null) \
  || fail "seawater generate scaffold post"
have blog/config/routes.sal 'import "app/controllers/posts_controller.sal"'
have blog/config/routes.sal 'x = r.resources(&"posts")'
have blog/config/routes.sal '"posts" =>'
have blog/config/routes.sal 'return posts_dispatch(c, db)'
have blog/app/controllers/posts_controller.sal 'match &c.action'
have blog/app/controllers/posts_controller.sal '"destroy" =>'
have blog/app/models/post.sal 'struct Post impl Model, Reflect'
have blog/db/migrate/001_create_posts.sql 'CREATE TABLE posts'
have blog/app/views/posts/index.html.tpl '{% each posts as r %}'

# generate controller: solo el controlador (las rutas se añaden a mano)
(cd blog && "$ROOT/bin/seawater" generate controller comment >/dev/null) \
  || fail "seawater generate controller comment"
have blog/app/controllers/comment_controller.sal 'match &c.action'
have blog/app/controllers/comment_controller.sal '"index" =>'
have blog/app/views/comment/index.html.tpl '<h1>comment#index</h1>'
hasnt blog/config/routes.sal 'comment_dispatch'

(cd blog && "$SAL" build main.sal -o target/app >build.log 2>&1) \
  || { cat blog/build.log; fail "la app generada con scaffold no compila"; }

# --- app antigua: app_dispatch con if ---------------------------------------
cp -r blog blogif || fail "no se puede copiar blog"
rm -rf blogif/target blogif/build.log
awk '
  skip { if ($0 == "    Response.not_found()") { skip = 0; print } next }
  /^fn app_dispatch/ {
    print
    print "    if c.controller_is(&\"pages\") != 0"
    print "        return pages_dispatch(c, db)"
    print "    # seawater:dispatch"
    skip = 1
    next
  }
  { print }
' blogif/config/routes.sal > blogif/routes.tmp && mv blogif/routes.tmp blogif/config/routes.sal \
  || fail "no se puede reescribir app_dispatch"
have blogif/config/routes.sal 'if c.controller_is(&"pages") != 0'
hasnt blogif/config/routes.sal 'match &c.controller'

(cd blogif && "$ROOT/bin/seawater" generate scaffold comment body:text >/dev/null) \
  || fail "seawater generate scaffold comment"
have blogif/config/routes.sal 'import "app/controllers/comments_controller.sal"'
have blogif/config/routes.sal 'if c.controller_is(&"comments") != 0'
have blogif/config/routes.sal 'return comments_dispatch(c, db)'
hasnt blogif/config/routes.sal '"comments" =>'
have blogif/app/controllers/comments_controller.sal 'match &c.action'

(cd blogif && "$SAL" install >build.log 2>&1 && "$SAL" build main.sal -o target/app >>build.log 2>&1) \
  || { cat blogif/build.log; fail "la app con app_dispatch if no compila"; }

echo ok
