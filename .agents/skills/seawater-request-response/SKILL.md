---
name: seawater-request-response
description: Implementa rutas, controladores, parámetros, respuestas, sesión, flash y CSRF en seawater (sal). Úsala al añadir o cambiar acciones de controlador, rutas REST, formularios con strong params, respuestas JSON, redirecciones o autenticación por sesión.
---

# Rutas y controladores

## Registrar una ruta

`config/routes.sal` define `app_routes()` y `app_dispatch(c, db)`. Como sal no tiene funciones como
valores, el despacho son dos `match` sobre nombres: `app_dispatch` sobre `c.controller` y
`<ctrl>_dispatch` sobre `c.action`. Los generadores lo emiten así; `if c.controller_is(...)` /
`c.action_is(...)` sigue valiendo en apps antiguas, pero en una app mantén el estilo que ya tenga el
fichero y en código nuevo usa `match`.

```sal
import "seawater/router.sal"
import "seawater/controller.sal"
import "app/controllers/posts_controller.sal"

fn app_routes() -> Routes ! alloc
    r = Routes.new()
    x = r.root(&"pages#home")                    # "/"
    x = r.get(&"/health", &"pages#health")
    x = r.resources(&"posts")                    # 7 rutas REST
    x = r.resources_only(&"sessions", &"new,create")
    x = r.get(&"/files/*path", &"files#show")
    r

fn app_dispatch(c: &mut Ctx, db: &mut Db) -> Response ! io, alloc
    match &c.controller
        "posts" =>
            return posts_dispatch(c, db)
        _ =>
            ()
    Response.not_found()
```

- Verbos: `add/get/post/put/patch/delete`; patrones con `:param` y `*glob`.
- `r.resources` genera index, new, create, show, edit, update (PATCH/PUT) y destroy (DELETE).
- `r.find` normaliza la barra final (`/posts/` = `/posts`).
- En `config/routes.sal` los marcadores `# seawater:imports`, `# seawater:routes` y
  `# seawater:dispatch` los usan los generadores; consérvalos.
- Los métodos que devuelven `Int` (`r.get`, …) se consumen asignando a una variable (`x = …`).

## Controlador

```sal
import "seawater/controller.sal"
import "app/models/post.sal"
import "salkit/json.sal"

fn posts_show(c: &Ctx, db: &mut Db) -> Response ! io, alloc
    rec = Post.find(db, c.param_int(&"id"))
    if rec.persisted() == 0
        return Response.not_found()
    if c.wants_json() != 0
        return Response.json(rec.to_json())
    c.render(&"posts/show", &("{\"post\":" + rec.to_json() + "}"))

fn posts_dispatch(c: &Ctx, db: &mut Db) -> Response ! io, alloc
    match &c.action
        "show" =>
            return posts_show(c, db)
        _ =>
            ()
    Response.not_found()
```

Reglas:

- Acciones, `<ctrl>_dispatch` y `app_dispatch` reciben el `Ctx` **prestado**: `c: &Ctx`, o
  `c: &mut Ctx` si escriben sesión/flash. No existe `borrow`/`take`/`keep`.
- La base de datos **no** va dentro del `Ctx`: se pasa aparte como `db: &mut Db`.
- No nombres una variable local igual que el módulo del tipo (`post`, `session`): el calificador
  implícito gana y `post.persisted()` falla. Usa `rec`, `sess`, `p`…
- En `match` despacha con `&c.action` / `&c.controller` (sin `&` mueves el campo del `Ctx`): incluye
  siempre `_`, y un brazo con sentencias va en suite indentada tras `=>` (ver `AGENTS.md`).

## Parámetros

| Necesitas | Usa |
|---|---|
| query, form o JSON aplanado | `c.param(&"q")` |
| entero | `c.param_int(&"id")` |
| campo con ámbito (`post[title]`) | `c.param2(&"post", &"title")` |
| strong params (`scope[a,b]` → `Kv`) | `c.permit(&"post", &"title,body")` |
| cabecera | `c.header(&"x-csrf-token")` |

`Request`/`Ctx` mezclan query, formulario y cuerpo JSON (`{"post":{"title":"x"}}` se aplana a
`post[title]`). `_method` en un formulario POST cambia el verbo a PUT/PATCH/DELETE. `c.wants_json()`
mira `Accept`, `Content-Type` y el sufijo `.json`.

## Responder

Estáticos de `Response`: `html`, `text`, `json`, `json_status`, `with_status`, `redirect`,
`redirect_status`, `head`, `not_found`, `unauthorized`, `forbidden`, `unprocessable`, `error`.
Instancia: `r.set_header`, `r.header`, `r.set_cookie(nombre, valor, max_age)`, `r.clear_cookie`,
`r.status` (campo).

Vistas desde el controlador:

- `c.render(&"posts/index", &ctx_json)` — layout `application`.
- `c.render_status_view(422, &"posts/new", &ctx_json)` — mismo render con otro estado (fallo de
  validación).
- `c.render_plain(&"posts/_list", &ctx_json)` — sin layout, para fragmentos AJAX.

`ctx_json` es un objeto JSON en texto. En sal las llaves son literales: `"{\"title\":\"x\"}"`. Usa las
ayudas de `salkit/json.sal` (`jb_kv`, `jb_obj`, `json_quote`, `kv_to_json`) en lugar de concatenar
comillas a mano. `c.render` fusiona `ctx_json` con los globales (`flash`, `csrf_token`, `csrf_field`,
`path`, `params`, `logged_in`); manda el tuyo si hay colisión.

## Sesión, flash y CSRF

```sal
fn posts_create(c: &mut Ctx, db: &mut Db) -> Response ! io, alloc
    ...
    x = c.session_set(&"user_id", int_to_str(user.id))
    x = c.session_get(&"user_id")
    x = c.session_delete(&"user_id")
    x = c.session_reset()
    x = c.flash_set(&"notice", "Post creado")   # visible en la PRÓXIMA petición
    x = c.flash_now(&"notice", "…")             # visible al renderizar ahora
    Response.redirect(&("/posts/" + int_to_str(saved.id)))
```

La cookie de sesión va firmada con HMAC-SHA-256 usando `SECRET_KEY_BASE`. Los métodos no seguros
(POST/PUT/PATCH/DELETE) exigen `authenticity_token` (campo) o `x-csrf-token` (cabecera) igual a
`c.csrf`; sin él, el pipeline responde 422 antes de llegar al controlador. Las rutas bajo `/api/` están
exentas. En las plantillas, `{{{ csrf_field }}}` inserta el campo oculto.

## Errores y pipeline

El pipeline (`app.sal`/`server.sal`) resuelve en este orden: 400 si la petición es inválida, estáticos
desde `public/`, 405 si la ruta existe con otro verbo, 404 si no hay controlador, CSRF, tu controlador,
y por último sesión + cabeceras de seguridad + log. Devuelve `Response.not_found()` en acciones
desconocidas en lugar de dejar caer la petición.

## Antes de terminar

- `sal build main.sal -o target/app` (o `sal test` si tocaste tests).
- Prueba la acción con `curl -i`; si es POST, incluye el token CSRF o llama a una ruta `/api/`.
- Revisa que no mueves campos `String` del `Ctx` (`p = c.req.path` los deja vacíos): usa
  `c.req.path.clone()` o `&c.req.path`.
