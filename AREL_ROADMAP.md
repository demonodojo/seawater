# Roadmap de Arel

Estado de `arel.sal` y plan para completarlo. Última revisión: 2026-12-10, verificada por `psql` directo contra `questdb-rust` local (HEAD
`aff086d`, árbol sin commitear, binario reconstruido el 2026-12-10; no contra la documentación de
QuestDB upstream). Cerrados en GitHub y reverificados: #6, #7 (parcial), #19, #20 (solo `EXISTS`),
#21, #22.
Pendiente nuevo: #23 (`IN` correlacionado).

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
`where_any(col, csv)` (`= ANY(ARRAY[...])`) y `distinct_on(cols)` (`DISTINCT ON (...)`, #22 corregido
verificado por psql). El `IN` correlacionado no se expone: el servidor lo rechaza ([nuevo issue #23](https://github.com/demonodojo/questdb-rust/issues/23)).

Pruebas: `tests/sal/test_arel.sal` (94 comprobaciones de SQL y binding) y los casos de
join de `tests/sal/test_query_join.sal`. La integración real
(`tests/sal/fixtures/db_it`) cubre INNER/LEFT JOIN, self-join, HAVING, OR, subconsultas,
`DISTINCT`, `count(DISTINCT col)`, `UNION`/`UNION ALL`, `ANY(ARRAY)`, `DISTINCT ON` y la
reutilización de una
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
| `GROUP BY g HAVING count(*) > 2` (sin agregado en el SELECT) | funciona: `HAVING count(*) > 2 ... ORDER BY user_id` devuelve solo `1` (reverificado 2026-12-09) | [#19](https://github.com/demonodojo/questdb-rust/issues/19) |
| `HAVING t."g" = 2` (columna agrupada cualificada) | funciona (reverificado 2026-12-09, también como `v_articles.user_id`) | [#19](https://github.com/demonodojo/questdb-rust/issues/19) |
| `FROM (SELECT ...) x` | funciona | — |
| `SELECT 1` dentro de una tabla derivada | funciona (reverificado 2026-12-09: `count(*)` sobre `(SELECT 1 FROM v_users) x` = 3) | [#21](https://github.com/demonodojo/questdb-rust/issues/21) |
| `WHERE id IN (SELECT ...)` / `NOT IN` | funciona | — |
| `EXISTS (SELECT 1 ...)` / `NOT EXISTS` sin correlación | funciona | — |
| `EXISTS (SELECT t.* ...)` con alias `t` | funciona (reverificado 2026-12-09); sigue fallando el calificador por nombre de tabla sin alias (`v_users.id`: `Invalid column`) | [#21](https://github.com/demonodojo/questdb-rust/issues/21) |
| `EXISTS` correlacionada | funciona si la referencia externa va por nombre de tabla (reverificado 2026-12-09); con alias `t` dentro y fuera el build reconstruido (2026-12-10) falla al parsear (`unsupported: trailing input near '= 1 AND t.active = TRUE'`), así que seawater renombra el alias interno a `s` (`Arel.realias`); con alias interno distinto funciona, y los paréntesis extra ya no rompen nada. Sigue fallando el calificador por nombre de tabla sin alias interno (`v_users.id`: `Invalid column`) | [#20](https://github.com/demonodojo/questdb-rust/issues/20) |
| `IN (SELECT ...)` correlacionada | **error**: `correlated subqueries are not supported` (reverificado 2026-12-09) → [#23](https://github.com/demonodojo/questdb-rust/issues/23) | [#20](https://github.com/demonodojo/questdb-rust/issues/20) / [#23](https://github.com/demonodojo/questdb-rust/issues/23) |
| `JOIN ... ON a = b AND c = d` | funciona (solo igualdades; `<>`/`<` siguen rechazados) | — |
| `WHERE bool = 'false'` | funciona | — |
| `SELECT 1` / `SELECT version()` en el nivel superior | funciona | — |
| `DISTINCT`, `count(DISTINCT ...)`, varios agregados | funcionan | — |
| `DISTINCT ON (...)` | funciona (reverificado 2026-12-09, una y dos columnas, forma `t."col"` incluida); expuesto como `distinct_on` | [#22](https://github.com/demonodojo/questdb-rust/issues/22) |
| `ORDER BY 1`, `OFFSET` sin `LIMIT` | funcionan | — |
| `UNION` / `UNION ALL` | funcionan | — |
| `UPDATE SET col = expr`, `INSERT ... SELECT`, `ON CONFLICT` | funcionan | — |
| `CREATE INDEX`, `TRUNCATE`, `ALTER TABLE RENAME` | funcionan | — |
| `= ANY(ARRAY[...])` | funciona | — |
| `CREATE TABLE ... (x LONG)` / `SYMBOL` / `LONG256` / `BYTEA` | funcionan (issue [#6](https://github.com/demonodojo/questdb-rust/issues/6) cerrado y reverificado por psql el 2026-12-10) | — |
| `CREATE TABLE ... TIMESTAMP(ts) PARTITION BY DAY` | funciona: insert + select con timestamp designado (issue [#7](https://github.com/demonodojo/questdb-rust/issues/7) cerrado el 2026-12-10); siguen rechazados `PARTITION BY WEEK` y `CREATE TABLE AS SELECT` (comentado en #7) | [#7](https://github.com/demonodojo/questdb-rust/issues/7) |

Consecuencia (2026-12-10): `HAVING` ya no tiene las restricciones de #19 (se mantiene en seawater la
forma simple sin cualificar). Las subconsultas y `EXISTS` funcionan sin correlación, y el `EXISTS`
correlacionado también, referenciando la tabla externa por nombre y con alias interno `s` (#20); el `IN` correlacionado
sigue bloqueado ([#23](https://github.com/demonodojo/questdb-rust/issues/23)). `count` con GROUP BY y
`exists_sql` mantienen su SQL adaptado (#21) aunque el servidor ya acepta `SELECT 1`/`t.*`: no se
simplifica por rutina. El `ON` compuesto admite varias igualdades, no otros operadores.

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

Restricciones históricas de questdb-rust ([#19](https://github.com/demonodojo/questdb-rust/issues/19),
corregido y reverificado por psql el 2026-12-09): el HAVING ya se evalúa sin agregado en el SELECT
(`HAVING count(*) > 2` devuelve solo el grupo esperado) y admite la columna agrupada cualificada.
Se mantiene la forma simple documentada (`user_id` sin cualificar, agregado en el SELECT).
`count()` con GROUP BY mantiene su columna nombrada ([#21](https://github.com/demonodojo/questdb-rust/issues/21),
corregido): usa las columnas del SELECT o la primera del GROUP BY, sin cambios.

### Fase 3 — proyección y orden (hecha: `asc`/`desc`; `Arel.count/sum` no)

`Query.distinct()` marca el SELECT como `DISTINCT`, y `union`/`union_all` añaden otra
consulta al final con sus parámetros detrás (los `$n` se renumeran con `arel_shift` y
`count` cuenta las filas del resultado combinado). `where_any` reutiliza el binding de
`where_in` para emitir `= ANY(ARRAY[$1,$2])`.

`select`, `group` y `order` reciben cadenas (`"users.name DESC"`), y `Arel.asc(col)` /
`Arel.desc(col)` devuelven una especificación de `order` como `String`: la columna base
sin cualificar y sin entrecomillar más la dirección de una lista fija (`match` sobre
`asc`/`desc` en `sw_op_dir`), para componer con `Query.order()`, que entrecomilla y
rebasa a `t.*` (`sw_order_clause`). Una columna inválida se degrada a
`invalid_identifier` (luego `t."invalid_identifier"`), igual que el resto de
identificadores. Casos 90–94 de `test_arel.sal`. No se hizo `Arel.count/sum`: un Arel de
proyección obligaría a un segundo tipo o a reutilizar `sql/params` para expresiones no
booleanas; el beneficio es pequeño frente a la cadena saneada que ya existe.

### Fase 4 — subconsultas y `EXISTS` (hecha sin correlación)

`Query` expone `where_in_query`, `where_not_in_query`, `where_exists` y `where_not_exists`, más
`distinct_on(cols)` (`SELECT DISTINCT ON (...)`, una fila por grupo según el ORDER BY; casos
85–88 de `test_arel.sal` y checks 50–51 de la integración).
No están en `Arel` porque `Query` vive en `record.sal`, que ya importa `arel.sal` (el import
inverso sería circular). Los parámetros de la subconsulta van detrás de los del WHERE externo
(`Query.bind_params`) y sus `$n` se renumeran con `arel_shift`.

`IN`/`NOT IN (SELECT ...)` aceptan la subconsulta completa (joins, WHERE, GROUP BY, HAVING y
LIMIT). `EXISTS` usa `SELECT 1` cuando la subconsulta no fija `select`, porque el servidor
rechaza `t.*` ahí ([#21](https://github.com/demonodojo/questdb-rust/issues/21)); `IN` usa `*`
en ese caso.

Correlación (verificada por psql el 2026-12-09, build `aff086d`): un `EXISTS` correlacionado SÍ
funciona si la referencia externa se escribe con el nombre de la tabla externa
(`Arel.cols("users.id", "posts.user_id")` desde una subconsulta sobre `users`), porque `sw_rebase`
solo reescribe la tabla propia de cada una. En el build reconstruido el 2026-12-10, con alias `t`
dentro y fuera el servidor falla al parsear la correlación, así que `Query.with_sub` aplica
`Arel.realias` solo a `EXISTS`/`NOT EXISTS` (renombra el alias de la subconsulta a `s`, conservando
`Arel.unparen`). Caso 89 de `test_arel.sal` y check 52 de la integración; salida 18 de
`arel_demo.sal`. Bloqueado: el `IN`
correlacionado, rechazado con `correlated subqueries are not supported`
([#23](https://github.com/demonodojo/questdb-rust/issues/23)). No se emula.

### Fase 5 — documentación, ejemplo e integración

- [x] `README.md`: fila de `arel.sal` con la API actual y ejemplo de `or_where_arel`/
      `having_raw`.
- [x] `.agents/skills/seawater-orm/SKILL.md`: misma lista, `HAVING` con sus restricciones y
      subconsultas no correlacionadas.
- [x] `AGENTS.md`: una línea sobre `in_list` frente a `one_of` (CSV) y
      el uso de `raw_col` para booleanos.
- [x] `examples/blog`: un caso real de `Arel` (condición compuesta reutilizada en dos
      consultas) para que la API se vea fuera de los tests (`tasks/arel_demo.sal`).
- [x] `tests/sal/fixtures/db_it`: `having_raw`, `having_arel`, `or_where_arel`,
      `IN`/`NOT IN (SELECT ...)` y `EXISTS`/`NOT EXISTS` contra la base real. El esquema con
      timestamp designado y `PARTITION BY` sigue sin poder crearse hasta
      [#7](https://github.com/demonodojo/questdb-rust/issues/7); la fixture usa tablas simples.
- [x] `tests/sal/test_arel.sal` es la referencia de la API; el
      identificador numérico de cada `ck_*` se mantiene secuencial (casos 1–94).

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
| 8 | `having_arel` / `having_raw` | 2.2 | hecho (#19 corregido, reverificado por psql 2026-12-09; workaround mantenido) |
| 9 | `Arel.asc` / `Arel.desc` para `order` | 3 | hecho (`Arel.count/sum` descartado: sin tipo de proyección) |
| 10 | Subconsultas / `EXISTS` | 4 | hecho; `EXISTS` correlacionado por nombre de tabla con alias interno `s` (`Arel.realias`, #20 corregido), `IN` correlacionado pendiente ([#23](https://github.com/demonodojo/questdb-rust/issues/23)) |
| 13 | `DISTINCT` / `DISTINCT ON` / `count(DISTINCT col)` / `UNION` / `ANY(ARRAY)` | 3 | hecho (`DISTINCT ON` expuesto como `distinct_on`, #22 corregido y reverificado por psql) |
| 11 | Docs y ejemplo | 5 | hecho (`README`, skill y `arel_demo.sal`) |
| 12 | Casos nuevos en `db_it` | 5 | hecho |

**Definición de terminado (fases 1, 2, 4 y 5):** API implementada con `static` y estilo sal;
casos unitarios de SQL y binding; casos de integración contra `questdb-rust`; docs
actualizadas; `sal test` y `tests/sal/db_integration.sh` en verde.

## 6. Deuda menor (no bloquea)

- `count()` con GROUP BY y `where_exists` generan SQL adaptado (`count_select`, `exists_sql`); #19
  y #21 están corregidos y reverificados por psql (2026-12-09), pero no se simplifican por rutina:
  el SQL adaptado sigue siendo válido y está cubierto por tests.
- El `IN` correlacionado queda pendiente del issue
  [#23](https://github.com/demonodojo/questdb-rust/issues/23) de questdb-rust.

- `arel_qual`, `arel_bare` y `arel_shift` son `fn` libres; podrían ser `static Arel.qual`
  etc. siguiendo AGENTS.md, pero `arel_shift` es genérico sobre SQL y se comparte con
  `record.sal`.
- Un identificador inválido se degrada en silencio a `"invalid_identifier"`. Si se quiere
  error, hay que decidir cómo lo propaga sal sin `Result` en todos los constructores.
- `Arel` expone sus campos (necesario para que `record.sal` construya los joins); no hay
  encapsulación real.
