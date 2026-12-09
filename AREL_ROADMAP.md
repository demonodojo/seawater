# Roadmap de Arel

Estado de `arel.sal` y plan para completarlo. Última revisión: 2026-12-08, verificada
contra el `questdb-rust` del repo (no contra la documentación de QuestDB upstream).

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
| Listas | `Arel.one_of(col, csv)` |
| Crudo | `Arel.frag(sql)` (sin parámetros), `Arel.raw(frag, val)` (un `$1` sin tipar) |
| Combinadores | `Arel.all`, `Arel.any`, `Arel.and`, `Arel.or`, `Arel.not` |

Integración: `Query.where_arel(&expr)` (AND) y el `ON` de `join`, `left_join`,
`join_as`, `left_join_as`. La compilación de parámetros es compartida con `where`
(`Query.bind` + `sw_bind_sql` + `sw_schema_type`).

Pruebas: `tests/sal/test_arel.sal` (22 comprobaciones de SQL y binding) y los casos de
join de `tests/sal/test_query_join.sal`. La integración real
(`tests/sal/fixtures/db_it`) usa `Arel.cols` en INNER/LEFT JOIN y self-join.

## 2. Invariantes (no romper al añadir API)

1. **Inmutable:** todo constructor devuelve un `Arel` nuevo; nada muta `self`.
2. **`params[i]` ↔ `cols[i]`:** un parámetro más es una columna más. `cols` guarda el
   nombre base (`posts.id` → `id`) porque el esquema no distingue tablas.
3. **Renumerar solo con `arel_shift`:** nunca concatenar fragmentos con `$n` propios sin
   desplazarlos. `not`/`and`/`or` ya lo respetan al no renumerar hacia atrás.
4. **Identificadores y operadores saneados:** columnas por `arel_qual`/`sw_ident`,
   operadores por `sw_op_ok`. Un identificador inválido se degrada a
   `"invalid_identifier"`; no se lanza error.
5. **Orden de parámetros de `Query`:** joins → `where` → (`having`, si existiera). Si se
   añade una cláusula nueva hay que tocar a la vez `Query.bind`, `where_sql_joined` y
   `sw_bind_sql`; un desajuste envía literales del tipo equivocado.
6. **Estilo sal:** `static`/`method` antes que `fn`; `match` para etiquetas fijas; `Kv`;
   propiedad explícita (`&String` para no mover).

## 3. Lo que el servidor permite (verificado)

Probado con `psql -p 8813` contra `questdb-rust`. Cada fallo está reportado en
`demonodojo/questdb-rust`; los números remiten a esos issues.

| Consulta | Resultado | Issue |
|---|---|---|
| `WHERE id NOT IN (1,2)` | funciona | — |
| `WHERE id BETWEEN 1 AND 2` | funciona | — |
| `WHERE lower(g) = 'a'` | funciona (fragmento crudo) | — |
| `GROUP BY g HAVING count(*) > 1` | **error**: `aggregate functions are not allowed in GROUP BY` | [#1](https://github.com/demonodojo/questdb-rust/issues/1) |
| `GROUP BY g HAVING c > 1` (alias) | se acepta pero **no filtra** (devuelve todas las filas) | [#2](https://github.com/demonodojo/questdb-rust/issues/2) |
| `FROM (SELECT ...) x` | **error**: `expected identifier near (...)` | [#3](https://github.com/demonodojo/questdb-rust/issues/3) |
| `WHERE id IN (SELECT ...)` | **error**: `cannot compare LONG with type CURSOR` | [#5](https://github.com/demonodojo/questdb-rust/issues/5) |
| `JOIN ... ON a AND b` | **error**: solo una comparación en el `ON` | [#4](https://github.com/demonodojo/questdb-rust/issues/4) |
| `WHERE bool = 'false'` | **error**: `unsupported boolean comparison` (hay que enviar literal sin comillas) | [#8](https://github.com/demonodojo/questdb-rust/issues/8) |
| `CREATE TABLE ... (x LONG)` / `SYMBOL` | **error**: `unsupported PostgreSQL column type` | [#6](https://github.com/demonodojo/questdb-rust/issues/6) |
| `CREATE TABLE ... TIMESTAMP(ts) PARTITION BY DAY` | **error**: `unsupported CREATE TABLE clause`; CTAS pide lista de columnas | [#7](https://github.com/demonodojo/questdb-rust/issues/7) |

Consecuencia: `HAVING`, subconsultas y `EXISTS` **no se pueden implementar** mientras el
servidor no los soporte; no son deuda del ORM. `NOT IN` y `BETWEEN` sí. El `ON` compuesto
y las comparaciones booleanas con literal de texto se evitan en el ORM (condiciones en el
`WHERE`, `raw_col` para tipar), pero el servidor los rechaza igual.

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

### Fase 2 — `Query` (solo lo que el servidor admite)

**2.1 `Query.or_where_arel(&expr)`**
```sal
Query.from(&"posts").where(&"a", &"1").or_where_arel(&Arel.eq(&"b", &"2"))
# WHERE (t."a" = $1 OR "b" = $2)
```
Implementación: si no hay `conds`, delega en `where_arel`; si hay, envuelve
`"(" + conds + " OR " + expr_renumerado + ")"` y concatena params/cols. La renumeración
usa `arel_shift(expr, self.params.len())` como `where_arel`; el desplazamiento por joins
sigue en `where_sql_joined`, así que ambos órdenes son consistentes.
Semántica de asociatividad: `or_where_arel` siempre agrupa el acumulado, no reordena
(`a AND b OR c` → `(a AND b) OR c`); documentarlo.

**2.2 `having` — descartado por el servidor ([#1](https://github.com/demonodojo/questdb-rust/issues/1), [#2](https://github.com/demonodojo/questdb-rust/issues/2))**
No implementar `having_arel` ni un campo `hav` en `Query`: `HAVING` con agregado da error
y con alias no filtra (§3). Alternativas (filtro en memoria, reescribir a subconsulta)
tampoco están disponibles. Cuando `questdb-rust` lo soporte, el diseño es:
campo `hav: String` + `hparams`/`hcols`, cláusula tras `group_sql`, parámetros después de
los de `where`, y tocar `Query.bind`/`sw_bind_sql` a la vez.

### Fase 3 — proyección y orden (opcional, bajo valor)

Hoy `select`, `group` y `order` reciben cadenas (`"users.name DESC"`). Un Arel de
proyección (`Arel.asc/desc`, `Arel.count/sum`) obligaría a un segundo tipo o a reutilizar
`sql/params` para expresiones no booleanas; el beneficio es pequeño frente a la cadena
saneada que ya existe. Propuesta: no hacerlo salvo necesidad real; si aparece, empezar por
`Arel.desc(col) -> String` (una especificación de `order`, no una expresión).

### Fase 4 — subconsultas y `EXISTS`

Bloqueado por [#3](https://github.com/demonodojo/questdb-rust/issues/3) (tablas derivadas),
[#5](https://github.com/demonodojo/questdb-rust/issues/5) (`IN (SELECT ...)`) y
[#14](https://github.com/demonodojo/questdb-rust/issues/14) (`EXISTS`): el parser
acepta el `IN` pero trata la subconsulta como `CURSOR`. No diseñar hasta que el servidor lo
ejecute. Candidatos si alguna vez funciona: `Arel.exists(&Query)`,
`Arel.in_query(col, &Query)`.

### Fase 5 — documentación, ejemplo e integración

- [ ] `README.md`: ampliar la fila de `arel.sal` con `in_list`, `not_in`, `between`,
      `raw_col`; añadir un ejemplo de `or_where_arel` cuando exista.
- [ ] `.agents/skills/seawater-orm/SKILL.md`: misma lista y nota de que `HAVING` no es
      posible en este servidor.
- [ ] `AGENTS.md`: si la API crece, una línea sobre `in_list` frente a `one_of` (CSV) y
      el uso de `raw_col` para booleanos.
- [ ] `examples/blog`: un caso real de `Arel` (condición compuesta reutilizada en dos
      consultas) para que la API se vea fuera de los tests.
- [ ] `tests/sal/fixtures/db_it`: extender con `not_in`, `between` y `raw_col` booleano
      contra la base real, que es donde se destapan los fallos de tipado. El esquema real
      (timestamp designado y `PARTITION BY`) sigue sin poder crearse hasta
      [#6](https://github.com/demonodojo/questdb-rust/issues/6) y
      [#7](https://github.com/demonodojo/questdb-rust/issues/7); hasta entonces la fixture
      usa tablas simples.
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
| 7 | `or_where_arel` | 2.1 | pendiente |
| 8 | `having_arel` | 2.2 | descartado (servidor: #1, #2) |
| 9 | `Arel` para `order`/`select` | 3 | opcional |
| 10 | Subconsultas / `EXISTS` | 4 | bloqueado (servidor: #3, #5, #14) |
| 11 | Docs y ejemplo | 5 | pendiente |
| 12 | Casos nuevos en `db_it` | 5 | pendiente |

**Definición de terminado (fases 1, 2.1 y 5):** API implementada con `static` y estilo sal;
casos unitarios de SQL y binding; casos de integración contra `questdb-rust`; docs
actualizadas; `sal test` y `tests/sal/db_integration.sh` en verde.

## 6. Deuda menor (no bloquea)

- `arel_qual`, `arel_bare` y `arel_shift` son `fn` libres; podrían ser `static Arel.qual`
  etc. siguiendo AGENTS.md, pero `arel_shift` es genérico sobre SQL y se comparte con
  `record.sal`.
- Un identificador inválido se degrada en silencio a `"invalid_identifier"`. Si se quiere
  error, hay que decidir cómo lo propaga sal sin `Result` en todos los constructores.
- `Arel` expone sus campos (necesario para que `record.sal` construya los joins); no hay
  encapsulación real.
