# Roadmap de Arel

Estado de `arel.sal` y plan para completarlo. Última revisión: 2026-12-09, verificada
contra el árbol de trabajo de `questdb-rust` con los arreglos de #1–#5 y #8–#18 (no contra la
documentación de QuestDB upstream).

`Arel` ya no es un proyecto pendiente: existe, se usa en `Query` y tiene pruebas. Lo que
sigue es una lista de huecos concretos, ordenados por coste/valor, para cerrarlo.

## 1. Qué hay hoy

```sal
struct Arel
    sql: String           # fragmento con $1..$n
    params: List[String]  # valor de cada $i
    cols: List[String]    # columna que tipa cada $i ("" = sin tipar)
```

| Grupo | API actual |
|---|---|
| Condiciones | `Arel.cmp/eq/neq/gt/gte/lt/lte/like/ilike` |
| Columnas | `Arel.cols(a, b)` (`=`), `Arel.col_cmp(a, op, b)` |
| Nulos | `Arel.is_null`, `Arel.is_not_null` |
| Listas | `Arel.one_of(col, csv)`, `Arel.in_list(col, &vals)`, `Arel.not_in`, `Arel.not_in_list` |
| Rangos | `Arel.between(col, lo, hi)` |
| Constantes | `Arel.always()`, `Arel.never()` |
| Crudo | `Arel.frag(sql)` (sin parámetros), `Arel.raw(frag, val)` (un `$1` sin tipar), `Arel.raw_col(frag, col, val)` (lo tipa) |
| Combinadores | `Arel.all`, `Arel.any`, `Arel.and`, `Arel.or`, `Arel.not` |

Integración: `Query.where_arel(&expr)` (AND), `Query.or_where_arel(&expr)` (OR del bloque
acumulado), `Query.having_arel`/`having_raw` y el `ON` de `join`, `left_join`,
`join_as`, `left_join_as`. Las subconsultas no correlacionadas se añaden con
`Query.where_in_query`/`where_not_in_query`/`where_exists`/`where_not_exists` (ver fase 4).
La compilación de parámetros es compartida con `where` (`Query.bind_params`/
`Query.bind_cols` + `sw_bind_sql` + `sw_schema_type`).

Además, `Query` expone lo que el servidor ya ejecuta sin necesidad de `Arel`: `distinct()`,
`count_distinct(db, col)` (`count(DISTINCT col)`), `union(&Query)`/`union_all(&Query)` y
`where_any(col, csv)` (`= ANY(ARRAY[...])`). `DISTINCT ON` no se expone: el servidor lo rechaza
(issue [#22](https://github.com/demonodojo/questdb-rust/issues/22)).

Pruebas: `tests/sal/test_arel.sal` (84 comprobaciones de SQL y binding) y los casos de
join de `tests/sal/test_query_join.sal`. La integración real
(`tests/sal/fixtures/db_it`) cubre INNER/LEFT JOIN, self-join, HAVING, OR, subconsultas,
`DISTINCT`, `count(DISTINCT col)`, `UNION`/`UNION ALL`, `ANY(ARRAY)` y la reutilización de una
condición compuesta. Ejemplo ejecutable: `examples/blog/tasks/arel_demo.sal`.

## 2. Invariantes (no romper al añadir API)

1. **Inmutable:** todo constructor devuelve un `Arel` nuevo; nada muta `self`.
2. **`params[i]` ↔ `cols[i]`:** un parámetro más es una columna más. `cols` guarda el
   nombre base (`posts.id` → `id`) porque el esquema no distingue tablas.
3. **Renumerar solo con `arel_shift`:** nunca concatenar fragmentos con `$n` propios sin
   desplazarlos. `not`/`and`/`or` ya lo respetan al no renumerar hacia atrás.
4. **Identificadores y operadores saneados:** columnas por `arel_qual`/`sw_ident`,
   operadores por `sw_op_ok`. Un identificador inválido se degrada a
   `"invalid_identifier"`; no se lanza error.
5. **Orden de parámetros de `Query`:** joins → `where` → `having` → `union`. Si se
   añade una cláusula nueva hay que tocar a la vez `Query.bind`, `where_sql_joined` y
   `sw_bind_sql`; un desajuste envía literales del tipo equivocado.
6. **Estilo sal:** `static`/`method` antes que `fn`; `match` para etiquetas fijas; `Kv`;
   propiedad explícita (`&String` para no mover).

## 3. Lo que el servidor permite (verificado)

Probado con `psql -p 8913` contra el árbol de trabajo de `questdb-rust` que resuelve
#1–#5 y #8–#18. Cada fallo restante está reportado en `demonodojo/questdb-rust`; los
números remiten a esos issues.

| Consulta | Resultado | Issue |
|---|---|---|
| `WHERE id NOT IN (1,2)` / `BETWEEN 1 AND 2` | funciona | — |
| `WHERE lower(g) = 'a'` | funciona (fragmento crudo) | — |
| `GROUP BY g HAVING count(*) > 1` (con agregado en el SELECT) | funciona | — |
| `GROUP BY g HAVING count(*) > 1` (sin agregado en el SELECT) | se **ignora**: devuelve todos los grupos | [#19](https://github.com/demonodojo/questdb-rust/issues/19) |
| `HAVING t."g" = 2` (columna agrupada cualificada) | **error**: `Invalid column`; sin cualificar (`g = 2`) funciona | [#19](https://github.com/demonodojo/questdb-rust/issues/19) |
| `FROM (SELECT ...) x` | funciona | — |
| `SELECT 1` dentro de una tabla derivada | **error**: `SELECT list must name columns or *` | [#21](https://github.com/demonodojo/questdb-rust/issues/21) |
| `WHERE id IN (SELECT ...)` / `NOT IN` | funciona | — |
| `EXISTS (SELECT 1 ...)` / `NOT EXISTS` sin correlación | funciona | — |
| `EXISTS (SELECT t.* ...)` | **error**: `expected identifier near *`; con `SELECT 1` funciona | [#21](https://github.com/demonodojo/questdb-rust/issues/21) |
| `EXISTS` / `IN (SELECT ...)` correlacionadas | **error**: `constant expected` | [#20](https://github.com/demonodojo/questdb-rust/issues/20) |
| `JOIN ... ON a = b AND c = d` | funciona (solo igualdades; `<>`/`<` siguen rechazados) | — |
| `WHERE bool = 'false'` | funciona | — |
| `SELECT 1` / `SELECT version()` en el nivel superior | funciona | — |
| `DISTINCT`, `count(DISTINCT ...)`, varios agregados | funcionan | — |
| `DISTINCT ON (...)` | **error**: `unknown column distinct` | [#22](https://github.com/demonodojo/questdb-rust/issues/22) |
| `ORDER BY 1`, `OFFSET` sin `LIMIT` | funcionan | — |
| `UNION` / `UNION ALL` | funcionan | — |
| `UPDATE SET col = expr`, `INSERT ... SELECT`, `ON CONFLICT` | funcionan | — |
| `CREATE INDEX`, `TRUNCATE`, `ALTER TABLE RENAME` | funcionan | — |
| `= ANY(ARRAY[...])` | funciona | — |
| `CREATE TABLE ... (x LONG)` / `SYMBOL` | funcionan (el issue [#6](https://github.com/demonodojo/questdb-rust/issues/6) sigue abierto) | — |
| `CREATE TABLE ... TIMESTAMP(ts) PARTITION BY DAY` | **error**: solo `PARTITION BY NONE` | [#7](https://github.com/demonodojo/questdb-rust/issues/7) |

Consecuencia: `HAVING` se puede exponer, con las restricciones de #19 (el SELECT debe llevar
un agregado y las columnas agrupadas van sin cualificar). Las subconsultas y `EXISTS`
funcionan sin correlación; la correlacionada sigue bloqueada (#20). `count` con GROUP BY
evita `SELECT 1` en la tabla derivada (#21) usando una columna nombrada. El `ON` compuesto
admite varias igualdades, no otros operadores.

## 4. Fases

### Fase 0 — verificación previa (hecha)

- [x] Comprobar `NOT IN`, `BETWEEN` y funciones en `WHERE` contra el servidor.
- [x] Comprobar `HAVING`, subconsultas y `ON` compuesto (descartados, ver §3).
- [x] Confirmar que `import "seawater/record.sal"` basta para usar `Arel`: los imports
      de sal son transitivos, no hace falta un import extra ni re-exportar.

### Fase 1 — cerrar las condiciones (hecha, 2026-12-09)

Implementada en `arel.sal` con sus casos en `test_arel.sal` (24–43). Sin cambios en `Query`.

**1.1 `Arel.in_list(col, &List[String])`**
```sal
static Arel.in_list(col: &String, vals: &List[String]) -> Arel ! alloc
```
Genera un `$n` por valor; `cols` repite la columna base. `one_of` pasa a delegar:
`Arel.in_list(col, &sk_split_char(csv, 44))`. Lista vacía → `Arel.frag("FALSE")`
(coherente con `Arel.any(&[])`), nunca `IN ()`.

**1.2 `Arel.not_in` / `Arel.not_in_list`**
Reutiliza 1.1 y niega con `NOT`. Lista vacía → `TRUE`.

**1.3 `Arel.between(col, lo, hi)`**
`col BETWEEN $1 AND $2`, dos params y dos `cols`.

**1.4 `Arel.always()` / `Arel.never()`**
Evitan `Arel.frag("TRUE")` escrito a mano. No usar `true`/`false` como nombre de método
(son literales del lenguaje).

**1.5 `Arel.raw_col(frag, col, val)`**
Igual que `Arel.raw` pero tipa el valor con `arel_bare(col)`. Arregla el caso que hoy
falla: `Arel.raw("published = $1", "false")` envía el booleano como texto y el servidor
lo rechaza. `raw` se mantiene para expresiones sin columna conocida.

**1.6 Robustecer `one_of`**
Hoy `Arel.one_of(&"id", &"")` produce `IN ($1)` con un `""` y
`Arel.one_of(&"a,b", &"1,2")` convierte `"a,b"` en `"invalid_identifier"` sin avisar.
Con 1.1, el caso vacío queda en `FALSE`; dejar documentado que la coma solo separa
valores, no columnas.

**Aceptación**
- Cada constructor nuevo con caso de SQL generado y de `params`/`cols`.
- Caso de binding con esquema (`compile`) para `between` y `raw_col`.
- `Arel.not` sobre `in_list` mantiene la numeración.
- `sal test` en verde; sin cambios de comportamiento en lo existente.

### Fase 2 — `Query` (hecha)

**2.1 `Query.or_where_arel(&expr)` — hecha**
```sal
Query.from(&"posts").where(&"a", &"1").or_where_arel(&Arel.eq(&"b", &"2"))
# WHERE (t."a" = $1 OR "b" = $2)
```
Si no hay `conds`, delega en `where_arel`; si hay, envuelve `"(" + conds + " OR " +
expr_renumerado + ")"` y concatena params/cols. La renumeración usa
`arel_shift(expr, self.params.len())` como `where_arel`; el desplazamiento por joins sigue en
`where_sql_joined`. Semántica: agrupa el acumulado, no reordena (`a AND b OR c`).
Casos 44–47 de `test_arel.sal` y check 39 de `db_it`.

**2.2 `HAVING` — hecha, con restricciones del servidor**
`Query` gana `hav`, `hparams` y `hcols`; `having_arel(&expr)` tipa sus valores como
`where_arel` y `having_raw(frag, val)` numera un `$1` sin tipar, para agregados y alias:
`having_raw("count(*) > $1", "1")`. Orden de parámetros: joins → WHERE → HAVING.

Restricciones de questdb-rust ([#19](https://github.com/demonodojo/questdb-rust/issues/19)):
el HAVING solo se evalúa si el SELECT lleva un agregado, y una columna agrupada debe ir sin
cualificar (`user_id`, no `sw_it_posts.user_id`). `count()` con GROUP BY no puede usar
`SELECT 1` en la tabla derivada ([#21](https://github.com/demonodojo/questdb-rust/issues/21)):
usa las columnas del SELECT o la primera del GROUP BY.

### Fase 3 — proyección y orden (opcional, bajo valor; `DISTINCT` hecho)

`Query.distinct()` marca el SELECT como `DISTINCT`, y `union`/`union_all` añaden otra
consulta al final con sus parámetros detrás (los `$n` se renumeran con `arel_shift` y
`count` cuenta las filas del resultado combinado). `where_any` reutiliza el binding de
`where_in` para emitir `= ANY(ARRAY[$1,$2])`.

Hoy `select`, `group` y `order` reciben cadenas (`"users.name DESC"`). Un Arel de
proyección (`Arel.asc/desc`, `Arel.count/sum`) obligaría a un segundo tipo o a reutilizar
`sql/params` para expresiones no booleanas; el beneficio es pequeño frente a la cadena
saneada que ya existe. Propuesta: no hacerlo salvo necesidad real; si aparece, empezar por
`Arel.desc(col) -> String` (una especificación de `order`, no una expresión).

### Fase 4 — subconsultas y `EXISTS` (hecha sin correlación)

`Query` expone `where_in_query`, `where_not_in_query`, `where_exists` y `where_not_exists`.
No están en `Arel` porque `Query` vive en `record.sal`, que ya importa `arel.sal` (el import
inverso sería circular). Los parámetros de la subconsulta van detrás de los del WHERE externo
(`Query.bind_params`) y sus `$n` se renumeran con `arel_shift`.

`IN`/`NOT IN (SELECT ...)` aceptan la subconsulta completa (joins, WHERE, GROUP BY, HAVING y
LIMIT). `EXISTS` usa `SELECT 1` cuando la subconsulta no fija `select`, porque el servidor
rechaza `t.*` ahí ([#21](https://github.com/demonodojo/questdb-rust/issues/21)); `IN` usa `*`
en ese caso.

Bloqueado: la subconsulta correlacionada (referirse a la tabla externa) da `constant expected`
([#20](https://github.com/demonodojo/questdb-rust/issues/20)). No se emula.

### Fase 5 — documentación, ejemplo e integración

- [x] `README.md`: fila de `arel.sal` con la API actual y ejemplo de `or_where_arel`/
      `having_raw`.
- [x] `.agents/skills/seawater-orm/SKILL.md`: misma lista, `HAVING` con sus restricciones y
      subconsultas no correlacionadas.
- [ ] `AGENTS.md`: si la API crece, una línea sobre `in_list` frente a `one_of` (CSV) y
      el uso de `raw_col` para booleanos.
- [x] `examples/blog`: un caso real de `Arel` (condición compuesta reutilizada en dos
      consultas) para que la API se vea fuera de los tests (`tasks/arel_demo.sal`).
- [x] `tests/sal/fixtures/db_it`: `having_raw`, `having_arel`, `or_where_arel`,
      `IN`/`NOT IN (SELECT ...)` y `EXISTS`/`NOT EXISTS` contra la base real. El esquema con
      timestamp designado y `PARTITION BY` sigue sin poder crearse hasta
      [#7](https://github.com/demonodojo/questdb-rust/issues/7); la fixture usa tablas simples.
- [ ] `tests/sal/test_arel.sal` pasa a ser la referencia de la API; mantener el
      identificador numérico de cada `ck_*` secuencial.

## 5. Seguimiento

| # | Tarea | Fase | Estado |
|---|---|---|---|
| 1 | `in_list` + `one_of` delegando | 1.1 | hecho |
| 2 | `not_in` / `not_in_list` | 1.2 | hecho |
| 3 | `between` | 1.3 | hecho |
| 4 | `always` / `never` | 1.4 | hecho |
| 5 | `raw_col` (tipado) | 1.5 | hecho |
| 6 | `one_of` con CSV vacío → `FALSE` | 1.6 | hecho |
| 7 | `or_where_arel` | 2.1 | hecho |
| 8 | `having_arel` / `having_raw` | 2.2 | hecho (servidor: #19) |
| 9 | `Arel` para `order`/`select` | 3 | opcional |
| 10 | Subconsultas / `EXISTS` | 4 | hecho sin correlación (servidor: #20) |
| 13 | `DISTINCT` / `count(DISTINCT col)` / `UNION` / `ANY(ARRAY)` | 3 | hecho (`DISTINCT ON`: servidor #22) |
| 11 | Docs y ejemplo | 5 | hecho (`README`, skill y `arel_demo.sal`) |
| 12 | Casos nuevos en `db_it` | 5 | hecho |

**Definición de terminado (fases 1, 2, 4 y 5):** API implementada con `static` y estilo sal;
casos unitarios de SQL y binding; casos de integración contra `questdb-rust`; docs
actualizadas; `sal test` y `tests/sal/db_integration.sh` en verde.

## 6. Deuda menor (no bloquea)

- `count()` con GROUP BY y `where_exists` generan SQL adaptado al servidor (`count_select`,
  `exists_sql`); cuando se resuelvan #19 y #21 se pueden simplificar.

- `arel_qual`, `arel_bare` y `arel_shift` son `fn` libres; podrían ser `static Arel.qual`
  etc. siguiendo AGENTS.md, pero `arel_shift` es genérico sobre SQL y se comparte con
  `record.sal`.
- Un identificador inválido se degrada en silencio a `"invalid_identifier"`. Si se quiere
  error, hay que decidir cómo lo propaga sal sin `Result` en todos los constructores.
- `Arel` expone sus campos (necesario para que `record.sal` construya los joins); no hay
  encapsulación real.
