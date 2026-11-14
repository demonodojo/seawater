---
name: seawater-orm
description: Crea modelos, consultas y migraciones en seawater sobre PostgreSQL, con model.sal (ActiveRecord ligero) o record.sal (Query/Record dinámico). Úsala al definir tablas, escribir consultas con filtros/orden/paginación, añadir validaciones, asociaciones o transacciones, o depurar errores de base de datos.
---

# Modelos y base de datos

Hay dos capas; elige una y no las mezcles en el mismo recurso.

| Capa | Cuándo | API |
|---|---|---|
| `model.sal` + struct del modelo | modelo explícito y tipado (lo que genera `generate model`) | `Post.new(kv)`, `Post.find`, `Post.all`, `model_create/update/delete` |
| `record.sal` | CRUD dinámico sin struct, prototipos y tareas | `Query.from(...)`, `Record.build/find/set/save` |

Conexión: `DATABASE_URL` o `DB_HOST`/`DB_PORT`/`DB_USER`/`DB_PASSWORD`/`DB_NAME`. `db = Db.new()`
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
(`[a-z0-9_]` → si no, `invalid_identifier`) y los valores van siempre parametrizados (`$n`).

```sal
q = Query.from(&"posts").where(&"published", "true").where_op(&"views", &">=", "10")
q2 = q.order(&"id DESC").limit(20).offset(40)
rows = q.all(&mut db)            # JSON '[{...}, ...]'
one  = q2.first(&mut db)         # JSON '{...}'
n    = q.count(&mut db)
sql  = q.to_sql()                # inspección sin base de datos
```

Métodos: `where`, `where_op(col, op, val)`, `where_null`, `where_not_null`, `where_in(col, "1,2,3")`,
`where_raw("lower(a) = lower($1)", val)`, `order`, `limit`, `offset`, `page(n, per)`,
`with_many(child, fk, key)`, `with_one(parent, fk, key)`, `add_extra(expr)`, `all`, `first`, `count`,
`exists`, `pluck(db, col)`, `delete_all`, `update_all(db, kv)`. Un `op` no permitido se convierte en `=`.

## Record (dinámico)

```sal
r = Record.build(&"posts", &c.permit(&"post", &"title,body"))
x = r.validates(&"title:presence,length=3..80;slug:unique;price:numeric;kind:inclusion=a|b")
ok = r.save(&mut db)             # Int 1/0; valida, INSERT o UPDATE solo de lo cambiado
if ok == 0
    errs = r.errors()            # Kv campo -> mensaje; o db_last_error(&db)
```

- `validates` sustituye la lista de reglas. Separadores: `;` entre campos, `,` entre reglas, `=` para
  el argumento. Reglas: `presence`, `length=min..max`, `numeric` (solo si hay valor), `inclusion=a|b`,
  `unique` (consulta la tabla; requiere `valid_db`/`save`, no `valid`).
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
Las filas vuelven como JSON calculado por Postgres (`to_jsonb`), de ahí que se pasen tal cual a las
vistas.

## Comprobar

- `sal test` cubre la generación de SQL en `tests/sal/test_record.sal` (sin base de datos).
- Contra Postgres real: `examples/blog` (`docker compose up -d --wait`,
  `DATABASE_URL=postgres://blog:blog@127.0.0.1:55433/blog_development`), `bin/seawater migrate` y
  `sal run tasks/record_demo.sal` como referencia completa.
- Si `save` falla con la tabla desconocida, la migración no se aplicó o el nombre no coincide.
