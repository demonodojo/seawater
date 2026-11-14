# seawater

Framework de aplicaciones web al estilo Ruby on Rails, escrito en [sal](../sal). Convención sobre configuración:
rutas, controladores, vistas, modelos sobre PostgreSQL ([pgsal](../pgsal)), migraciones, sesión firmada, flash y CSRF.

```text
miapp/
  main.sal                      import "seawater/server.sal" ; fn main() -> sw_run()
  config/routes.sal             app_routes() -> Routes + app_dispatch(c, db)   (controlador#acción -> función)
  app/controllers/*.sal         fn posts_show(c: &Ctx, db: &mut Db) -> Response
  app/views/<ctrl>/<acc>.html.tpl   plantillas; layouts/application.html.tpl; parciales _x.html.tpl
  db/migrate/001_x.sql (+ .down.sql)
  public/                       estáticos
  tasks/migrate.sal             sal run tasks/migrate.sal
```

## Piezas

| Módulo | Qué hace |
|---|---|
| `router.sal` | `Routes.new()`, `.get/.post/…`, `.resources("posts")` (7 rutas REST), `:param`, `*glob`, `_method` |
| `request.sal` | `Request.new(raw)`; `.param .param2 .header .cookie .is_json`; formularios, JSON y query |
| `response.sal` | `Response.html/text/json/redirect/not_found/with_status…`, `.set_cookie`, `.wire` |
| `controller.sal` | `Ctx` (init `Ctx.new`): `.render .param .permit .flash_set .session_set .action_is .wants_json`; la base va aparte (`db: &mut Db`) |
| `view.sal` | plantillas `{{ x }}`, `{{{ raw }}}`, `{% if/elsif/else/unless/each/render %}`, filtros, layouts |
| `model.sal` | `model_all/find/create/update/delete/where`, `db_json_*` (Postgres devuelve JSON con `to_jsonb`), validaciones |
| `record.sal` | ORM dinámico: `Query.from(t).where(..).order(..).limit(..).all(db)` y `Record` (`find`, `save`, `changed`, `validates`, `has_many`, `belongs_to`) |
| `migrate.sal` | `db_migrate`, `db_rollback` con `schema_migrations` |
| `session.sal` | cookie firmada HMAC-SHA-256, flash, token CSRF |
| `app.sal` / `server.sal` | pipeline (404/405, estáticos, CSRF, log) y servidor `sw_run()` |

Los tipos usan `method`, `static` e `init` de sal: `Response.redirect("/x")`, `c.render("posts/index", ctx)`, `Ctx.new(...)`.
Acciones y despacho reciben el `Ctx` prestado (`&Ctx`, o `&mut Ctx` si escriben sesión/flash) y la base como `db: &mut Db`.

## Ejemplo

```bash
cd examples/blog
docker compose up -d --wait
export DATABASE_URL=postgres://blog:blog@127.0.0.1:55433/blog_development
sal install && sal run tasks/migrate.sal
sal build main.sal -o target/app && PORT=3000 target/app     # http://127.0.0.1:3000/posts
```

`bin/seawater new miapp` crea una app mínima; también `server`, `migrate`, `rollback`, `test` y generadores:

```bash
seawater generate scaffold article title:string body:text views:integer public:boolean price:float
seawater migrate            # modelo + migración + controlador + vistas + rutas, listo en /articles
seawater generate model|controller ...
```

## Convenciones y límites

- Cada app declara en su `Sal.toml` las dependencias `io`, `salkit`, `pgsal` y `seawater` (el resolutor de sal usa la raíz).
- sal no tiene valores de función: el despacho `controlador#acción` es el `if` de `app_dispatch`.
- Un solo hilo y una conexión; escucha en 127.0.0.1 (limitación de `tcp_listen`): usa un proxy inverso.
  Un `panic` aborta el proceso; `seawater server` lo reinicia.
- En producción exige `SECRET_KEY_BASE`.
- Propiedad: move por defecto, `&`/`&mut` y `.clone()`. Leer un campo `String` por valor (`p = c.req.path`) lo mueve.

## Tests

`sal install && sal test` (útil, router, vistas, sesión/modelo, pipeline). Requiere el `sal` actual (`sal/target/debug/sal`), no el de `~/.cargo/bin`.

## ORM (`record.sal`)

```sal
posts = Query.from("posts").where(&"published", &"true").order(&"id DESC").page(1, 20).with_many(&"comments", &"post_id", &"comments").all(&mut db)
p = Record.build(&"posts", &c.permit(&"post", &"title,body"))
x = p.validates(&"title:presence,length=3..80;slug:unique")
if p.save(&mut db) == 0
    ...                       # p.errors() o db_last_error(&db)
p = Record.find(&mut db, &"posts", 7)
x = p.set(&"title", "Nuevo")   # p.changed(); save hace UPDATE solo de lo cambiado y toca updated_at
```

Sin herencia ni funciones como valores no hay callbacks automáticos: llama a tus hooks antes de `save`.
Demostración completa: `examples/blog/tasks/record_demo.sal`.
