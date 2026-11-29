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
| `model.sal` | protocolo `Model` (con `Reflect`) para modelos tipados, `model_all/find/create/update/delete/where`, `db_json_*` (Postgres devuelve JSON con `to_jsonb`), validaciones (`validate_rules`) |
| `record.sal` | ORM dinámico: `Query.from(t).where(..).order(..).limit(..).all(db)` y `Record` (`find`, `save`, `changed`, `validates`, `has_many`, `belongs_to`) |
| `migrate.sal` | `db_migrate`, `db_rollback` con `schema_migrations` |
| `session.sal` | cookie firmada HMAC-SHA-256, flash, token CSRF |
| `app.sal` / `server.sal` | pipeline (404/405, estáticos, CSRF, log) y servidor `sw_run()` |

Los tipos usan `method`, `static` e `init` de sal: `Response.redirect("/x")`, `c.render("posts/index", ctx)`, `Ctx.new(...)`.
Acciones y despacho reciben el `Ctx` prestado (`&Ctx`, o `&mut Ctx` si escriben sesión/flash) y la base como `db: &mut Db`.

Cada petición se atiende dentro de una región `@arena` (`sw_handle_arena`): la petición, la sesión, los modelos y
las vistas se descartan de golpe al terminar, y solo la respuesta serializada se copia al montón del proceso.
El `Db` de la petición es local (`Db.scoped`) sobre el `Db` del hilo que la atiende, así que ningún puntero
de la región queda en estado persistente.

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
- Cada petición va en un hilo nuevo: `sw_serve` acepta hasta `SEAWATER_CONCURRENCY` conexiones (8 por
  defecto), lanza un hilo por cada una y los une al acabar la tanda. Cada hilo abre su propia conexión a
  Postgres al primer uso y la cierra al terminar la petición.
- Escucha en 127.0.0.1 (limitación de `tcp_listen`): usa un proxy inverso.
  Un `panic` aborta el proceso; `seawater server` lo reinicia.
- En producción exige `SECRET_KEY_BASE`.
- Propiedad: move por defecto, `&`/`&mut` y `.clone()`. Leer un campo `String` por valor (`p = c.req.path`) lo mueve.

## Tests

`sal install && sal test` (útil, router, vistas, sesión/modelo, pipeline). Requiere el `sal` actual (`sal/target/debug/sal`), no el de `~/.cargo/bin`; para el compilador de `test_instrument.sal` se puede fijar `SAL_BIN`.

`test_instrument.sal` compila `tests/sal/fixtures/leak_app` con `--instrument`, ejecuta 20 peticiones completas y falla si aparece cualquier evento (`LEAK`, `OOB`…) o queda memoria viva (usa `SAL_INSTRUMENT_STRICT=1`).

## Modelos tipados (`Model`)

Un modelo es un struct con sus columnas que implementa los protocolos `Model` de `model.sal` y `Reflect` de
sal (`reflect = { std = "reflect" }` en `Sal.toml`). Por reflexión, `Model` sabe qué columnas tiene el
struct, de qué tipo y cómo leerlas y escribirlas: el modelo solo declara sus campos y, si quiere, sus reglas.

```sal
import "seawater/model.sal"
import "reflect/reflect.sal"

struct Post impl Model, Reflect
    id: Int
    title: String
    votes: Int
    price: Float
    published: Bool

method Post.rules(&self) -> String ! alloc      # opcional; mismo formato que Record.validates
    "title:presence,length=3..80"
```

```sal
p = Post.build(&c.permit(&"post", &"title,votes"))   # desde un kv; lo que falta queda a cero
p.valid()  p.errors()  saved = p.save(db)  p.destroy(db)  p.to_json()
Post.find(db, 7)  Post.all(db)  Post.list(db, &"title")  Post.from_row(&row)  Post.default()
```

Columnas `Int`, `Float`, `Bool` y `String`; `id: Int` es la clave. La tabla es el nombre del tipo en
minúsculas y en plural (`Post` → `posts`). `to_json` escribe cada columna con su tipo JSON. Todo método
provisto (`table`, `id`, `attrs`, `persisted`, `errors`, `valid`, `errors_db`/`valid_db` con `unique`,
`save`, `destroy`, `to_json`) se puede redefinir con la misma firma; `build`, `from_row`, `find`, `all` y
`list` son `static` del protocolo. `seawater generate model` genera este esqueleto. Cada modelo en su propio
módulo (`app/models/x.sal`): sal aún no admite dos tipos del mismo módulo que implementen un protocolo con
métodos provistos. `util.sal` toma `Option` y `Result` de `reflect/reflect.sal`: la aplicación no declara
otros.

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
