---
name: seawater-orm
description: Crea modelos, consultas y migraciones en seawater sobre QuestDB (questdb-rust por PostgreSQL Wire), con model.sal (ActiveRecord ligero) o record.sal (Query/Record dinámico). Úsala al definir tablas, escribir consultas con filtros/orden/paginación, añadir validaciones, asociaciones o transacciones, o depurar errores de base de datos.
---

# Modelos y base de datos

Hay dos capas; elige una y no las mezcles en el mismo recurso.

| Capa | Cuándo | API |
|---|---|---|
| `model.sal` + struct del modelo | modelo explícito y tipado (lo que genera `generate model`) | `Post.new(kv)`, `Post.find`, `Post.all`, `model_create/update/delete` |
| `record.sal` | CRUD dinámico sin struct, prototipos y tareas | `Query.from(...)`, `Record.build/find/set/save` |

Conexión: `DATABASE_URL` (por ejemplo `questdb://admin:quest@127.0.0.1:8812/qdb`) o
`DB_HOST`/`DB_PORT`/`DB_USER`/`DB_PASSWORD`/`DB_NAME`; por defecto `127.0.0.1:8812`. `db = Db.new()`
una vez por proceso; reconecta si se cae. `Db` es un struct (`conn: PgConn`, `err`, `schema`) y las
funciones lo reciben como `db: &mut Db`.

## Migraciones

`db/migrate/NNN_descripcion.sql` y `NNN_descripcion.down.sql`. `db_migrate(&mut db, &"db/migrate")` aplica las
no registradas en `schema_migrations`, cada una dentro de `BEGIN; …; COMMIT`, y devuelve cuántas aplicó
(o `-1` con error en `db_last_error(&db)`); `db_rollback` deshace la última con su `.down.sql` y devuelve
`1`/`0`/`-1`. La versión es el prefijo antes del primer `_`: usa prefijos de ancho fijo (`001`, `002`…)
para conservar el orden.

```sql
CREATE TABLE posts (
  id bigserial PRIMARY KEY,
  title text NOT NULL,
  body text,
  published boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
```

`db_rollback` busca por versión, así que mantén el mismo prefijo en el `.sql` y en el `.down.sql`.
La tabla debe existir antes de usar `Record.save`: el esquema se consulta y se cachea por proceso.

## Query (record.sal)

Inmutable: cada método devuelve una `Query` nueva. Los nombres de tabla/columna se validan
(`[a-z0-9_]` → si no, `invalid_identifier`) y cada valor se convierte en un literal del tipo real de
su columna según `information_schema`: booleanos como `TRUE`/`FALSE`, números sin comillas y texto
entrecomillado (con `'` escapada). Así `where(&"published", &"true")` y `where(&"title", &"42")`
funcionan con sus tipos respectivos. `where_raw` no conoce el tipo de la expresión: su valor va como
parámetro `$n`.

```sal
q = Query.from(&"posts").where(&"published", "true").where_op(&"views", &">=", "10")
q2 = q.order(&"id DESC").limit(20).offset(40)
rows = q.all(&mut db)            # JSON '[{...}, ...]'
one  = q2.first(&mut db)         # JSON '{...}'
n    = q.count(&mut db)
sql  = q.to_sql()                # inspección sin base de datos
```

Métodos: `where`, `where_op(col, op, val)`, `where_null`, `where_not_null`, `where_in(col, "1,2,3")`,
`where_any(col, "1,2,3")` (`= ANY(ARRAY[...])`), `where_raw("lower(a) = lower($1)", val)`, `order`,
`limit`, `offset`, `page(n, per)`, `select(cols)`, `distinct`, `group(cols)`, `union(&Query)`,
`union_all(&Query)`, `join(table, expr)`, `left_join(table, expr)`, `join_as(table, alias, expr)`,
`left_join_as(table, alias, expr)`, `with_many(child, fk, key)`, `with_one(parent, fk, key)`,
`add_extra(expr)`, `all`, `first`, `count`, `count_distinct(db, col)`, `exists`, `pluck(db, col)`,
`delete_all`, `update_all(db, kv)`.
Un `op` no permitido se convierte en `=`.

`distinct` aplica `SELECT DISTINCT` a la proyección y `union`/`union_all` añaden la otra consulta al
final (sus parámetros van detrás; el `order`/`limit` de la primera consulta se aplican al resultado
combinado y `count` cuenta las filas del UNION). `delete_all`/`update_all` operan sobre la consulta base.

`count_distinct(db, col)` cuenta los valores distintos no nulos de `col` (`count(DISTINCT col)`), con
los joins y el WHERE de la consulta; con UNION cuenta sobre el resultado combinado. Ignora `select`,
`group`, `having` y `order` (para contar por grupo usa `select("g, count(distinct c)").group("g")`).
`DISTINCT ON (...)` funciona (`Query.distinct_on(cols)`; [#22](https://github.com/demonodojo/questdb-rust/issues/22), corregido y verificado por psql):
una fila por grupo según el `ORDER BY`.

`limit`/`offset`/`page` se emiten como el `LIMIT m, n` de questdb-rust (desde la fila `m+1` hasta la `n`,
sin `OFFSET`): `limit(20).offset(40)` genera `LIMIT 40, 60`; `offset(40)` solo genera `LIMIT 40, 2147483647`.
`page(n, per)` recorta a la página 1 y a un tamaño mínimo de 1.

### Columnas y joins

`select` recibe una lista de columnas separada por comas. Las simples salen de la tabla base (`t`),
las cualificadas de la tabla que se nombre; sin `select` se devuelve `t.*`. También admite agregados
(`count(*)`, `sum(views)`, `avg(users.views)`, `count(distinct id)`). `order` y `group` aceptan
columnas cualificadas. Nombrar la tabla base con su nombre (`posts.id`) se reescribe al alias `t`.

```sal
q = Query.from(&"posts").select(&"posts.id, users.name").order(&"users.name DESC")
# o con Arel: .order(&Arel.desc(&"users.name"))
q = Query.from(&"posts").select(&"id, title, views")
counts = Query.from(&"posts").select(&"published, count(*)").group(&"published").all(&mut db)
```

`join(table, expr)` / `left_join(table, expr)` unen una tabla cuyo alias es su propio nombre (se emite
siempre: questdb-rust exige alias explícito en el `JOIN`). La
condición `ON` es un `Arel`; para columnas con columna usa `Arel.cols(a, b)` o
`Arel.col_cmp(a, op, b)` (sin parámetros) y `Arel.eq`/`frag` si lleva valor:

```sal
posts = Query.from(&"posts").left_join(&"users", &Arel.cols(&"posts.user_id", &"users.id"))
posts = posts.select(&"posts.id, posts.title, users.name").where(&"users.active", &"true")
rows = posts.all(&mut db)
Query.from(&"posts").join(&"comments", &Arel.cols(&"comments.post_id", &"posts.id")).count(&mut db)
```

Para un alias propio (y así unir dos veces la misma tabla) usa `join_as(table, alias, expr)` /
`left_join_as`. La tabla base sigue siendo `t`, así que un self-join referencia `t` y el alias:

```sal
Query.from(&"posts").join_as(&"posts", &"p", &Arel.cols(&"posts.parent_id", &"p.id")).select(&"posts.id, p.title").all(&mut db)
```

Los valores de un `ON` o de un `where` sobre una columna de la tabla unida se tipan con el esquema de
esa tabla (se consultan todas las tablas unidas). `count`/`pluck`/`all`/`first` incluyen los joins;
con joins, `delete_all`/`update_all` resuelven primero los ids y operan por `id IN (...)` (dos viajes).
`HAVING` se añade con `having_raw(frag, val)` (agregado o alias, con `$1` en el fragmento) o
`having_arel(&expr)` (columnas). El servidor ya lo evalúa sin agregado en el SELECT y admite la
columna agrupada cualificada ([#19](https://github.com/demonodojo/questdb-rust/issues/19), corregido);
seawater mantiene la forma simple (`user_id` sin cualificar, agregado en el SELECT).
`questdb-rust` admite `DELETE` multirfila con `WHERE`, `UPDATE` y `RETURNING` (lo usan `delete_all`,
`destroy`, `save` y `model_update`), y `BEGIN`/`COMMIT`/`ROLLBACK` por conexión.

`to_sql()` devuelve la consulta con `$n` (inspección sin base de datos); `compile(&schema)` devuelve
un `Bound` con los literales tipados y solo los parámetros de `where_raw`.

### Arel (`arel.sal`)

Condiciones componibles y reutilizables, sin concatenar SQL. Cada expresión es inmutable y se añade
con `Query.where_arel(&expr)` o `Query.or_where_arel(&expr)` (OR del bloque acumulado):
`Arel.eq/neq/gt/gte/lt/lte/like/ilike/one_of/in_list/not_in/not_in_list/between`,
`Arel.is_null/is_not_null/always/never`, `Arel.raw(frag, val)` (un `$1` sin tipar),
`Arel.raw_col(frag, col, val)` (lo tipa; úsalo con booleanos), `Arel.frag(sql)` (sin parámetros),
`Arel.cols(a, b)` / `Arel.col_cmp(a, op, b)` (columna con columna, para `ON`), `Arel.and(a, b)`,
`Arel.or(a, b)`, `Arel.not(x)` y `Arel.all(&items)` / `Arel.any(&items)` con `items: List[Arel]`
(lista vacía: `TRUE`/`FALSE`). `Arel.asc(col)` / `Arel.desc(col)` devuelven una especificación de
`order` como `String` (columna base + dirección) para componer con `Query.order(...)`. Las columnas
pueden ir cualificadas (`"posts.id"`).

```sal
pub = Arel.eq(&"published", &"true")
q = Query.from(&"posts").where_arel(&Arel.and(&pub, &Arel.gt(&"views", &"100")))
q = Query.from(&"posts").where(&"user_id", &"1").or_where_arel(&Arel.eq(&"user_id", &"2"))
```

Subconsultas no correlacionadas: `where_in_query(col, &Query)`, `where_not_in_query`,
`where_exists(&Query)` y `where_not_exists(&Query)`. Un `EXISTS` SÍ puede correlacionarse (#20
corregido) referenciando la tabla externa por su nombre, p. ej. `Arel.cols("users.id", "posts.user_id")`
dentro de una subconsulta sobre `users` usada desde `posts`; `with_sub` renombra el alias interno de
la subconsulta a `s` (`Arel.realias`) porque con `t` dentro y fuera el servidor falla al parsear; el `IN`
correlacionado sigue rechazado por el servidor (#23). `DISTINCT ON`: `select(...).distinct_on(&"user_id")`.

```sal
activos = Query.from(&"users").select(&"id").where(&"active", &"true")
q = Query.from(&"posts").where_in_query(&"user_id", &activos).count(&mut db)
```

## Record (dinámico)

```sal
r = Record.build(&"posts", &c.permit(&"post", &"title,body"))
x = r.validates(&{title: {presence: "true", length: "3..80"}, slug: {unique: "true"}, price: {numeric: "true"}, kind: {inclusion: "a|b"}})
ok = r.save(&mut db)             # Int 1/0; valida, INSERT o UPDATE solo de lo cambiado
if ok == 0
    errs = r.errors()            # Kv campo -> mensaje; o db_last_error(&db)
```

- `validates` sustituye la lista de reglas. Es un diccionario campo -> regla -> argumento (siempre texto).
  Reglas: `presence: "true"`, `length: "min..max"`, `numeric: "true"` (solo si hay valor), `inclusion: "a|b"`,
  `unique: "true"` (consulta la tabla; requiere `valid_db`/`save`, no `valid`).
  `method: "nombre"` llama a `check` y solo vale en modelos tipados (`Model`); `Record` la ignora.
- `Record.find(&mut db, &tabla, id)` / `find_by(&mut db, &tabla, &col, &val)` devuelven un `Record`
  con `persisted() == 0` si no existe.
- `set(&mut self, &col, val)`, `get(&"col")`, `get_int(&"col")`, `assign(&kv)`, `changed()` (columnas
  sucias), `reload(&mut db)`, `destroy(&mut db)`, `to_json()`.
- Asociaciones: `has_many(&mut db, &child, &fk)` → JSON array, `has_one`, `belongs_to(&mut db, &parent, &fk)`.
- Sin herencia ni callbacks: llama a tus hooks antes de `save`.

## Modelo explícito (model.sal)

El generador crea un struct con `id` + campos, `new(&attrs)`, `from_row(&json)`, `all(db)`, `find(db, id)`,
`destroy(db, id)`, `persisted`, `attrs`, `errors`, `valid`, `save(db)` y `to_json`. Ahí `save` devuelve
**el modelo** (id 0 si falló), no un `Int`; comprueba `saved.persisted()`. Los campos `String` del struct
se mueven al leerlos: usa `.clone()` (o `&campo`) si los reutilizas.

## SQL directo y transacciones

```sal
rows = db_json_all(&mut db, &"SELECT * FROM posts")
row  = db_json_one_p(&mut db, &"SELECT * FROM posts WHERE id = $1", &ps)
sql  = db_query(&mut db, &"…")      # PgResult
e    = db_exec(&mut db, &"UPDATE …") # "" si ok, mensaje de error si no
x = db_begin(&mut db) ; x = db_commit(&mut db) ; x = db_rollback_tx(&mut db)
```

Preferir `db_*_p` con parámetros a concatenar valores. `model_*` valida identificadores; `db_exec` no.
Las filas vuelven como JSON calculado por el servidor PGWire (`to_jsonb`), de ahí que se pasen tal cual a
las vistas.

## Comprobar

- `sal test` cubre la generación de SQL en `tests/sal/test_record.sal` (sin base de datos) y ejecuta
  `test_db_integration.sal` (fixture `tests/sal/fixtures/db_it`) contra questdb-rust: DELETE/UPDATE/JOIN
  reales. Usa `SEAWATER_DB_URL`/`DATABASE_URL`, reutiliza el 55433 o levanta el compose `seawater-it`; sin
  base ni docker se omite.
- Contra QuestDB real: `examples/blog` (`docker compose up -d --wait`,
  `DATABASE_URL=questdb://admin:quest@127.0.0.1:55433/qdb`), `bin/seawater migrate` y
  `sal run tasks/record_demo.sal` como referencia completa.
- Si `save` falla con la tabla desconocida, la migración no se aplicó o el nombre no coincide.
