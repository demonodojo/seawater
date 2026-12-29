# AGENTS.md

Guía para agentes que trabajan en seawater (framework web en [sal](../sal)).

## Estilo de código sal

- **Preferimos métodos a funciones.** Si una operación pertenece a un tipo, se escribe como `method`, `static` o `init`, no como `fn` con prefijo:
  - `method Request.param(name)` y no `req_param(r, name)`.
  - `static Response.redirect(url)` y no `redirect_to(url)`.
  - `init Ctx(...)` (se llama `Ctx.new(...)`) y no `sw_begin(...)`.
  - Los nombres de método no llevan el prefijo del tipo: `c.render(...)`, no `c.ctx_render(...)`.
- Una `fn` libre solo para lo que no tiene un tipo dueño (utilidades puras sobre `String`/`Int`, p. ej. `url_decode`, `sw_ident_ok`) o cuando el método no es posible:
  - el receptor tiene parámetros de tipo,
  - el tipo está definido en otro módulo (un método debe estar en el mismo módulo que su struct).
- Si un método auxiliar no usa `self`, hazlo `static` o `fn`.

## Control de flujo: `for`, `match` y `Symbol`

- **Recorre con `for`, no con índice manual.** Un `i = 0` + `while i < n` que solo avanza de uno en uno se escribe `for i in 0..n`; una lista se recorre con `for x in &xs`.
  - `for x in &xs` liga `&T` (no consume la lista); `for x in xs` la consume. Si después necesitas la lista, presta.
  - Usa `while` solo cuando el avance del índice no es uniforme (p. ej. saltar bloques anidados en `view.sal`).
- **Despacha etiquetas fijas con `match` sobre `String`,** no con cadenas de `if str_eq(...) != 0 / elsif`:
  ```sal
  match sw_extension(path)
      "html" => "text/html; charset=utf-8"
      "css" => "text/css; charset=utf-8"
      _ => "application/octet-stream"
  ```
  - Incluye siempre un brazo `_`.
  - Un brazo cuyo cuerpo lleva sentencias necesita suite indentada tras `=>`; `x = ...` o `()` en la misma línea dan `E_PARSE` ("expected pattern"). Para un brazo sin efecto escribe la suite con `()` dentro.
  - Un brazo puede hacer `return`; el resto de brazos debe devolver el mismo tipo (o `()`) si el `match` es expresión.
- **`Symbol` solo para conjuntos de etiquetas fijos e internos** (`sw_env() -> Symbol` con `:production` / `:test` / `:development`, comparado con `== :production` y convertido con `.to_str()`). Los símbolos existen en compilación: no sirven para claves dinámicas (cabeceras, parámetros, rutas, claves de `Kv`), que siguen siendo `String`.

## Convenciones del proyecto

- Los módulos son planos en la raíz (`router.sal`, `view.sal`, `record.sal`…) y las apps los importan como `seawater/<módulo>.sal`.
- Cada app declara en su `Sal.toml` las dependencias `io`, `salkit`, `pgsal` y `seawater`. Fija las dependencias Git de `pgsal` a `=0.2.0` y `salkit` a `=0.2.1`, igual que la raíz y el generador. Usa los métodos de `PgResult` (`is_ok`, `error`, `rows`, `get`, `affected`), no los accesores obsoletos `pg_*`. `pg_close` consume la conexión.
- El tipo `App impl Application` define `routes` y `dispatch`. El arranque es `Server.run(App.site())` y la aplicación importa su propio `config/routes.sal`.

## Controladores

- Cada controlador implementa `Controller`. Usa `match &c.controller` en `App.dispatch` y `match &c.action` en el controlador. La aplicación devuelve `Option[Response]` y el controlador devuelve `Response`.
- El `Ctx` se presta. Pasa la base aparte, como en `static PostsController.show(c: &Ctx, db: &mut Db) -> Response ! io, alloc`.
- Usa `&mut Ctx` para los métodos de despacho y para las acciones que escriben en la sesión o el flash.

## Modelos

- Un modelo tipado implementa `Model[T]` (`model.sal`): escribe `table`, `id`, `attrs`, `build` (y si quiere `rules`, `numeric_fields`); el resto lo da el protocolo. No copies `save`/`valid`/`to_json` entre modelos: si falta algo común, añádelo como método provisto del protocolo.
- Un método provisto y un `static` del mismo nombre chocan (`Tipo__nombre`): por eso el protocolo usa `load`/`list` y el modelo expone `static T.find`/`T.all`.
- Límites actuales de sal: no se admiten comentarios dentro del cuerpo de un `protocol` (E_PARSE); dos tipos del mismo módulo con el mismo protocolo con métodos provistos dan E_TYPE ("expected &B, found &A"): un modelo por módulo.
- Las validaciones son un diccionario campo -> regla -> argumento (`{title: {presence: "true", length: "3..80"}, slug: {unique: "true"}}`) y van por `validate_rules` / `validate_unique` (las comparte `Record`).
- Una validación propia es una regla `{method: "nombre"}`: redefine `check(&self, name)` con un `match name` que llame al método, que devuelve `""` o el mensaje. Solo en modelos tipados: `Record` ignora `method`.

## Consultas

- Para condiciones compuestas o reutilizables usa `Arel` (`arel.sal`) y `Query.where_arel`, no concatenes SQL ni cadenas de `where`:
  `Arel.and(a, b)`, `Arel.or(a, b)`, `Arel.not(x)`; para un nº variable, `Arel.all(&items)` / `Arel.any(&items)` con
  `items: List[Arel]`. Columnas cualificadas (`"posts.id"`) y `Arel.raw` para fragmentos con `$1`.
- Columnas y joins van por métodos de `Query`, no dentro del WHERE: `select("a, users.name")` (las simples salen de
  `t`; los agregados `count(*)`, `sum(views)`… se admiten), `group("published")`, `join(tabla, expr)` / `left_join(tabla, expr)`
  con el alias igual al nombre de la tabla, y `join_as(tabla, alias, expr)` / `left_join_as` para alias propio (self-joins;
  la tabla base es siempre `t`). La condición `ON` es un `Arel` (`Arel.cols("posts.user_id", "users.id")`); nombrar la
  tabla base (`posts.id`) se reescribe al alias `t`. `count`/`pluck`/`all`/`first` incluyen los joins; `delete_all` y
  `update_all` resuelven los ids con una consulta previa cuando hay joins (dos viajes). El `order` acepta columnas cualificadas.
- `limit`/`offset`/`page` se compilan al `LIMIT m, n` de questdb-rust (desde la fila `m+1` hasta la `n`; no hay `OFFSET`):
  `limit(20).offset(40)` da `LIMIT 40, 60`, y `offset(40)` solo da `LIMIT 40, 2147483647`.
- QuestDB no soporta `HAVING`: agrupa con `group` y filtra el resultado (subconsulta o en la app).

## Arel

- `Arel.in_list(col, &vals)` para listas ya separadas (`List[String]`); `Arel.one_of(col, csv)`
  es la versión CSV (`"1,2,3"`). La coma solo separa valores, no columnas. Lista vacía →
  `FALSE` (nunca `IN ()`).
- Para fragmentos SQL con un valor, usa `Arel.raw_col(frag, col, val)` si conoces la columna:
  tipa el valor con su tipo (un booleano va como `FALSE`, no como texto, que el servidor rechaza).
  `Arel.raw` queda para expresiones sin columna conocida (sin tipar).

## Mapas de cadenas

- Se usa `Kv` (`util.sal`), un `struct` sobre `Dict[String, String]`: `kv.get(&k)`, `kv.set(&k, v)`, `kv.has(&k)`, `kv.remove(&k)`, `kv.len()`, `kv.merge(&otro)`, `kv.clear()`.
- Constrúyelo con un literal cuando conozcas las claves: `Kv.from({title: "Hola", "X-Frame-Options": "DENY"})`; con la clave en una variable, `{[k]: v}` (`{k: v}` tiene la clave `"k"`).
- Para recorrerlo: `for k, v in kv.d.items()`, que presta clave y valor sin copiarlos, en orden de inserción. `kv.keys()` devuelve una copia ordenada alfabéticamente: úsala si el orden importa (la firma de la sesión) o si cambias el `Kv` dentro del bucle.
- Un objeto JSON se arma con `json_object(&{post: rec.to_json(), title: json_quote(&t)})` (los valores ya son JSON) o con `kv_to_json(&kv)` (los valores son texto). No concatenes llaves y comillas a mano.
- `d[k]` provoca un pánico si falta la clave: usa `d.get(k, defecto)` o `k in d`. Con `k: &String`, escribe con `d.put(k, v)`: `d[k] = v` pide una `String`.
- `kv.clone()` copia los datos: las dos copias son independientes.
- `Option` (que devuelve `dict_get`) se define en `util.sal`; el preludio de sal no se resuelve desde las apps.

## Propiedad (errores frecuentes)

- Leer un campo `String` por valor lo **mueve**: `p = c.req.path` deja `c.req.path` vacío. Copia con `.clone()` (o pasa `&c.req.path`).
- Asignar una `String` a otro nombre la mueve. Para conservar ambas, `.clone()`.
- Los literales no se convierten solos a `&String`: escribe `&"texto"` en argumentos que piden referencia. Los builtins (`str_eq`, `str_len`, `bytes_*`) no mueven el receptor.
- Un parámetro o variable no puede cambiar de tipo: `x` que guarda un `String` no se reasigna con un `Int`.
- No pases un slice prestado a una función que recibe `String` por valor: al salir lo libera y el dueño lo vuelve a liberar (doble free). Recibe `&String`.
- `to` es palabra reservada (no la uses como nombre de parámetro).
- Evita nombrar una variable como el módulo del que sale el tipo (`post`, `session`): el calificador implícito gana y `post.persisted()` falla con "not exported". Usa `rec`, `sess`…

## Pruebas

- CI: `.github/workflows/ci.yml` usa SAL v0.10.1 y QuestDB-Rust fijados a commits, comprueba los lockfiles, ejecuta `sal test`, la integración obligatoria y compila el blog y sus tareas. `SEAWATER_REQUIRE_DB=1` impide omitir la integración cuando no hay base.

- Usar el compilador actual: `sal/target/debug/sal` (el de `~/.cargo/bin` es antiguo y no tiene `sal test`).
- `sal install && sal test` en la raíz. Los tests viven en `tests/sal/test_*.sal` y devuelven el número de fallos como código de salida.
- Para probar contra QuestDB: `examples/blog` (`docker compose up -d --wait`, `DATABASE_URL=questdb://admin:quest@127.0.0.1:55433/qdb`). El compose construye `questdb-rust` (`QUESTDB_RUST_DIR`, por defecto `../../../questdb-rust`) y expone PGWire en `55433`.
- `sal test` incluye `test_db_integration.sal` (DELETE/UPDATE/JOIN contra questdb-rust; fixture en `tests/sal/fixtures/db_it`). Usa `SEAWATER_DB_URL`/`DATABASE_URL`, reutiliza el 55433 si escucha o levanta el compose `seawater-it`; sin base ni docker se omite.
