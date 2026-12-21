#!/usr/bin/env bash
# Compila una aplicación nueva y otra con varios controladores y modelos.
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
have blog/main.sal 'Server.run(App.site())'
have blog/config/routes.sal 'enum App impl Application'
have blog/app/controllers/pages_controller.sal 'enum PagesController impl Controller'
have blog/app/controllers/pages_controller.sal 'PagesController.home(c, db)'
(cd blog && "$SAL" build main.sal -o target/app >build.log 2>&1) \
  || { cat blog/build.log; fail "la app nueva no compila"; }

# --- generate scaffold: rama match + controller + modelo + migración ---------
(cd blog && "$ROOT/bin/seawater" generate scaffold post title:string body:text published:boolean >/dev/null) \
  || fail "seawater generate scaffold post"
have blog/config/routes.sal 'import "app/controllers/posts_controller.sal"'
have blog/config/routes.sal 'x = r.resources(&"posts")'
have blog/config/routes.sal '"posts" =>'
have blog/config/routes.sal 'Some(Posts.dispatch(c, db))'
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
have blog/app/controllers/comment_controller.sal 'enum CommentController impl Controller'
hasnt blog/config/routes.sal 'Comment.dispatch'
hasnt blog/config/routes.sal 'fn app_dispatch'
hasnt blog/app/controllers/posts_controller.sal 'fn posts_'

# Registra el controlador suelto y comprueba que un segundo recurso conserva el primero.
sed -i '/# seawater:imports/i import "app/controllers/comment_controller.sal"
  /# seawater:routes/i\    x = r.get(&"/comment", &"comment#index")
  /# seawater:dispatch/i\        "comment" => Some(Comment.dispatch(c, db))' blog/config/routes.sal
(cd blog && "$ROOT/bin/seawater" generate scaffold note body:text >/dev/null) \
  || fail "seawater generate scaffold note"
have blog/config/routes.sal 'Some(Notes.dispatch(c, db))'
have blog/config/routes.sal 'Some(Posts.dispatch(c, db))'

(cd blog && "$SAL" build main.sal -o target/app >build.log 2>&1) \
  || { cat blog/build.log; fail "la app generada con scaffold no compila"; }

echo ok
