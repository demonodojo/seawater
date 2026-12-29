# seawater

Framework de aplicaciones web al estilo Ruby on Rails, escrito en [sal](../sal). Convención sobre configuración:
rutas, controladores, vistas, modelos sobre [questdb-rust](../questdb-rust) por PostgreSQL Wire ([pgsal](../pgsal)),
migraciones, sesión firmada, flash y CSRF.

```text
miapp/
  main.sal                      Server.run(App.site())
  config/routes.sal             App impl Application (routes y dispatch)
  app/controllers/*.sal         static PostsController.show(c: &Ctx, db: &mut Db) -> Response
  app/views/<ctrl>/<acc>.html.tpl   plantillas; layouts/application.html.tpl; parciales _x.html.tpl
  db/migrate/001_x.sql (+ .down.sql)
  public/                       estáticos
  tasks/migrate.sal             sal run tasks/migrate.sal
```

## Aplicaciones en Sal 0.10.1

`main.sal` importa `seawater/server.sal` y `config/routes.sal` y llama a `Server.run(App.site())`.
El servidor recibe un `any[Application]` y se puede probar en proceso con
`srv = Server.new(App.site(), "clave-de-prueba")` y `srv.process(&raw, &mut db)`.

Para migrar una aplicación anterior, conserva las rutas y mueve su definición a `App.routes`.
En [config/routes.sal](examples/blog/config/routes.sal), `App.dispatch` elige el controlador mediante
`match &c.controller`. Devuelve `Some(Posts.dispatch(c, db))` para los posts y `None` si desconoce
el controlador. El servidor convierte `None` en 404.

Cada [controlador](examples/blog/app/controllers/posts_controller.sal) implementa `Controller`.
Su método `dispatch` elige una acción con `match &c.action` y devuelve `Response.not_found()`
si la acción no existe. Convierte las acciones en métodos estáticos, por ejemplo
`static PostsController.show(c: &Ctx, db: &mut Db) -> Response ! io, alloc`.

## Piezas

| Módulo | Qué hace |
|---|---|
| `router.sal` | `Routes.new()`, `.get/.post/…`, `.resources("posts")` (7 rutas REST), `:param`, `*glob`, `_method` |
| `request.sal` | `Request.new(raw)`; `.param .param2 .header .cookie .is_json`; formularios, JSON y query |
| `response.sal` | `Response.html/text/json/redirect/not_found/with_status…`, `.set_cookie`, `.wire` |
| `controller.sal` | `Ctx` (init `Ctx.new`): `.render .param .permit .flash_set .session_set .action_is .wants_json`; la base va aparte (`db: &mut Db`) |
| `view.sal` | plantillas `{{ x }}`, `{{{ raw }}}`, `{% if/elsif/else/unless/each/render %}`, filtros, layouts |
| `model.sal` | protocolo `Model` (con `Reflect`) para modelos tipados, `model_all/find/create/update/delete/where`, `db_json_*` (el servidor PGWire devuelve JSON con `to_jsonb`), validaciones (`validate_rules`) |
| `record.sal` | ORM dinámico: `Query.from(t).where(..).select(..).join(..).group(..).order(..).limit(..).all(db)` y `Record` (`find`, `save`, `changed`, `validates`, `has_many`, `belongs_to`) |
| `arel.sal` | expresiones de consulta componibles (estilo Arel): `Arel.eq/gt/like/one_of/in_list/not_in/between`, `Arel.is_null/raw/raw_col/cols/col_cmp/frag`, `Arel.always/never`, `Arel.and/or/not/all/any`; se añaden con `Query.where_arel`/`or_where_arel`/`having_arel` |
| `migrate.sal` | `db_migrate`, `db_rollback` con `schema_migrations` |
| `util.sal` | `Kv` (mapa de cadenas sobre `Dict`: `Kv.from({title: "Hola"})`, `for k, v in kv.d.items()`), `json_object`, `kv_to_json`, URL y HTML |
| `session.sal` | cookie firmada HMAC-SHA-256, flash, token CSRF |
| `app.sal` / `server.sal` | pipeline (404/405, estáticos, CSRF, log) y servidor `Server.run(App.site())` |

Los tipos usan `method`, `static` e `init` de sal: `Response.redirect("/x")`, `c.render("posts/index", ctx)`, `Ctx.new(...)`.
Acciones y despacho reciben el `Ctx` prestado (`&Ctx`, o `&mut Ctx` si escriben sesión/flash) y la base como `db: &mut Db`.

Cada petición se atiende dentro de una región `@arena` (`Server.process_arena`): la petición, la sesión, los modelos y
las vistas se descartan de golpe al terminar, y solo la respuesta serializada se copia al montón del proceso.
El `Db` de la petición es local (`Db.scoped`) sobre el `Db` del hilo que la atiende, así que ningún puntero
de la región queda en estado persistente.

## Ejemplo

```bash
cd examples/blog
docker compose up -d --wait          # construye y arranca questdb-rust (PGWire en :55433)
export DATABASE_URL=questdb://admin:quest@127.0.0.1:55433/qdb
sal install && sal run tasks/migrate.sal
sal build main.sal -o target/app && PORT=3000 target/app     # http://127.0.0.1:3000/posts
```

El compose usa el `Dockerfile` de `questdb-rust` (por defecto `../../../questdb-rust`; cámbialo con
`QUESTDB_RUST_DIR`). Expone PGWire en `127.0.0.1:55433` y la API HTTP en `127.0.0.1:55434`; los datos
viven en el volumen `questdb-data`. Se puede usar cualquier `DATABASE_URL` con esquema propio (`questdb://`,
`postgres://`…): solo se leen host, puerto, usuario, clave y base.

`bin/seawater new miapp` crea una app mínima; también `server`, `migrate`, `rollback`, `test` y generadores:

```bash
seawater generate scaffold article title:string body:text views:integer public:boolean price:float
seawater migrate            # modelo + migración + controlador + vistas + rutas, listo en /articles
seawater generate model|controller ...
```

## Convenciones y límites

- Cada app declara en su `Sal.toml` las dependencias `io`, `salkit`, `pgsal` y `seawater` (el resolutor de sal usa la raíz).
  `pgsal` es el cliente PostgreSQL Wire; el servidor es `questdb-rust` (puerto `8812` por defecto).
  Se fija `pgsal = 0.2.0` y `salkit = 0.2.1` mediante dependencias Git; `sal install` descarga las releases sin necesitar clones vecinos. Usa un compilador SAL compatible con 0.10 y con las funcionalidades de seawater (`Reflect`, `@arena`).
- `Server.serve` lanza `SEAWATER_CONCURRENCY` hilos (8 por defecto) que aceptan conexiones del mismo socket
  mientras vive el servidor: una conexión lenta solo ocupa su hilo. Cada petición abre su propia conexión
  a QuestDB al primer uso y la cierra al terminar.
- Escucha en 127.0.0.1 (limitación de `tcp_listen`): usa un proxy inverso.
  Un `panic` aborta el proceso; `seawater server` lo reinicia.
- En producción exige `SECRET_KEY_BASE`.
- Propiedad: move por defecto, `&`/`&mut` y `.clone()`. Leer un campo `String` por valor (`p = c.req.path`) lo mueve.

## Tests

GitHub Actions ejecuta `.github/workflows/ci.yml` en cada PR y push a `main`, con SAL v0.10.1 y una revisión fija de QuestDB-Rust. Compila el framework y el ejemplo, ejecuta `sal test` (incluidos generadores e instrumentación) y exige una integración real con la base (`SEAWATER_REQUIRE_DB=1`).

`sal install && sal test` (útil, router, vistas, sesión/modelo, pipeline, generadores). Requiere el `sal` actual (`sal/target/debug/sal`), no el de `~/.cargo/bin`; para el compilador de `test_instrument.sal` se puede fijar `SAL_BIN`.

`test_instrument.sal` compila `tests/sal/fixtures/leak_app` con `--instrument`, ejecuta 20 peticiones completas y falla si aparece cualquier evento (`LEAK`, `OOB`…) o queda memoria viva (usa `SAL_INSTRUMENT_STRICT=1`).

`test_generator.sal` compila una app recién creada y otra con dos recursos y un controlador generado por separado.

`test_db_integration.sal` ejecuta `tests/sal/fixtures/db_it/main.sal` contra un questdb-rust real y cubre `delete_all`/`destroy`/`update_all` con y sin JOIN, `save` de un registro cargado y JOINs (INNER, LEFT, alias, self-join y columnas de la tabla unida en el WHERE). Usa `SEAWATER_DB_URL`/`DATABASE_URL` si están definidas; si no, reutiliza un questdb en `127.0.0.1:55433` o levanta un compose aislado (`proyecto seawater-it`, imagen de `examples/blog`). Sin base ni docker se omite con `ok (omitido: ...)`.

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

method Post.rules(&self) -> Dict[String, Dict[String, String]] ! alloc      # opcional; igual que en Record.validates
    {title: {presence: "true", length: "3..80"}}
```

```sal
p = Post.build(&c.permit(&"post", &"title,votes"))   # desde un kv; lo que falta queda a cero
p.valid()  p.errors()  saved = p.save(db)  p.destroy(db)  p.to_json()
Post.find(db, 7)  Post.all(db)  Post.list(db, &"title")  Post.from_row(&row)  Post.default()
```

Una regla `method` valida con un método del modelo, que devuelve `""` o el mensaje de error. `check`
elige el método por su nombre (sal no guarda funciones en un diccionario); con `"a|b"` se prueban en
orden hasta el primer error del campo:

```sal
method Post.rules(&self) -> Dict[String, Dict[String, String]] ! alloc
    {title: {presence: "true", method: "sin_spam"}}

method Post.check(&self, name: &String) -> String ! alloc
    match name
        "sin_spam" => self.sin_spam()
        _ => "validación desconocida: " + name

method Post.sin_spam(&self) -> String ! alloc
    if sk_contains(&self.title, &"spam") != 0
        return "parece spam"
    ""
```

Columnas `Int`, `Float`, `Bool` y `String`; `id: Int` es la clave. La tabla es el nombre del tipo en
minúsculas y en plural (`Post` → `posts`). `to_json` escribe cada columna con su tipo JSON. Todo método
provisto (`table`, `id`, `attrs`, `persisted`, `errors`, `check`, `valid`, `errors_db`/`valid_db` con `unique`,
`save`, `destroy`, `to_json`) se puede redefinir con la misma firma; `build`, `from_row`, `find`, `all` y
`list` son `static` del protocolo. `seawater generate model` genera este esqueleto. Cada modelo en su propio
módulo (`app/models/x.sal`): sal aún no admite dos tipos del mismo módulo que implementen un protocolo con
métodos provistos. `util.sal` toma `Option` y `Result` de `reflect/reflect.sal`: la aplicación no declara
otros.

## ORM (`record.sal`)

```sal
posts = Query.from("posts").where(&"published", &"true").order(&"id DESC").page(1, 20).with_many(&"comments", &"post_id", &"comments").all(&mut db)
pub = Arel.eq(&"published", &"true")
Query.from(&"posts").where_arel(&Arel.and(&pub, &Arel.gt(&"views", &"100"))).count(&mut db)
Query.from(&"posts").where(&"user_id", &"1").or_where_arel(&Arel.eq(&"user_id", &"2")).all(&mut db)
Query.from(&"posts").select(&"published, count(*)").group(&"published").having_raw(&"count(*) > $1", &"1").all(&mut db)
Query.from(&"posts").where_in_query(&"user_id", &Query.from(&"users").select(&"id").where(&"active", &"true")).count(&mut db)
Query.from(&"posts").where_exists(&Query.from(&"users").where(&"name", &"ana")).count(&mut db)
Query.from(&"posts").select(&"published").distinct().order(&"published").all(&mut db)
Query.from(&"posts").select(&"id").where(&"published", &"true").union_all(&Query.from(&"drafts").select(&"id")).order(&"id").all(&mut db)
Query.from(&"posts").where_any(&"id", &"1,2,3").count(&mut db)
Query.from(&"posts").where(&"published", &"true").count_distinct(&mut db, &"user_id")   # count(DISTINCT user_id)
Query.from(&"posts").left_join(&"users", &Arel.cols(&"posts.user_id", &"users.id")).select(&"posts.id, users.name").order(&"users.name").all(&mut db)
Query.from(&"posts").select(&"published, count(*)").group(&"published").all(&mut db)
Query.from(&"posts").join_as(&"posts", &"p", &Arel.cols(&"posts.parent_id", &"p.id")).select(&"posts.id, p.title").all(&mut db)
p = Record.build(&"posts", &c.permit(&"post", &"title,body"))
x = p.validates(&{title: {presence: "true", length: "3..80"}, slug: {unique: "true"}})
if p.save(&mut db) == 0
    ...                       # p.errors() o db_last_error(&db)
p = Record.find(&mut db, &"posts", 7)
x = p.set(&"title", "Nuevo")   # p.changed(); save hace UPDATE solo de lo cambiado y toca updated_at
```

Sin herencia ni funciones como valores no hay callbacks automáticos: llama a tus hooks antes de `save`.
Los valores de `Query`/`Record` se escriben como literales del tipo de su columna (`information_schema`):
booleanos `TRUE`/`FALSE`, números sin comillas y texto entrecomillado.

`questdb-rust` admite `DELETE` y `UPDATE` con `WHERE` multirfila, `RETURNING` y transacciones por conexión, así
que `delete_all`, `destroy`, `save` y `model_update` funcionan con el dialecto PostgreSQL de la demo.
Su JOIN acepta varias igualdades en el `ON` (`ON a.x = b.y AND a.z = b.w`), pero no otros operadores: las
demás condiciones van en `where`/`where_arel` sobre columnas cualificadas, y el LEFT se emite como
`LEFT JOIN` (no `LEFT OUTER JOIN`).

`HAVING` funciona con `having_arel`/`having_raw`, también sin agregado en el SELECT y con la columna
agrupada cualificada ([#19](https://github.com/demonodojo/questdb-rust/issues/19), corregido).
`IN (SELECT ...)`, `EXISTS` y `NOT EXISTS` admiten subconsultas no correlacionadas, y un `EXISTS` sí
puede correlacionarse referenciando la tabla externa por su nombre (`Arel.cols("users.id", "posts.user_id")`
desde una subconsulta sobre `users`); `with_sub` renombra el alias interno de la subconsulta a `s`
(`Arel.realias`) y desenvuelve la condición de la subconsulta, porque con alias `t` dentro y fuera el
servidor falla al parsear la correlación ([#20](https://github.com/demonodojo/questdb-rust/issues/20),
corregido); el `IN` correlacionado sigue rechazado por el servidor
([#23](https://github.com/demonodojo/questdb-rust/issues/23)). También funcionan `DISTINCT` (`Query.distinct`),
`DISTINCT ON (...)` (`Query.distinct_on(cols)`, una fila por grupo, primera según el `ORDER BY`;
[#22](https://github.com/demonodojo/questdb-rust/issues/22), corregido),
`count(DISTINCT col)` (`Query.count_distinct`, o en el SELECT como `count(distinct col)`),
`UNION`/`UNION ALL` (`Query.union`/`union_all`), `= ANY(ARRAY[...])` (`Query.where_any`) y
`Arel.asc(col)`/`Arel.desc(col)` como especificaciones de `order` para `Query.order()`.
Demostración completa: `examples/blog/tasks/record_demo.sal` (ORM) y
`examples/blog/tasks/arel_demo.sal` (`Arel` reutilizable en varias consultas).
