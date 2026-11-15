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

## Convenciones del proyecto

- Los módulos son planos en la raíz (`router.sal`, `view.sal`, `record.sal`…) y las apps los importan como `seawater/<módulo>.sal`.
- Cada app declara en su `Sal.toml` las dependencias `io`, `salkit`, `pgsal` y `seawater`.
- sal no tiene funciones como valores: el despacho `controlador#acción` es un `if` (`app_dispatch` → `<ctrl>_dispatch`).

## Controladores: `c: &Ctx` / `c: &mut Ctx` y `db: &mut Db`

- El `Ctx` **no** guarda la base de datos. Toda acción, `<ctrl>_dispatch` y `app_dispatch` recibe `db: &mut Db` aparte: `fn posts_show(c: &Ctx, db: &mut Db) -> Response`.
- Se pasa `c: &Ctx` por defecto; `c: &mut Ctx` cuando la acción escribe en la sesión o en el flash (`c.flash_set`, `c.session_set`). `app_dispatch` y `sw_respond` usan `&mut Ctx`.
- No hay `borrow`/`take`/`keep`: el modelo es el de Rust (move por defecto, `&T`/`&mut T`, `.clone()`).
- Los controladores se llaman desde `app_dispatch`, que recibe el `Ctx` prestado: no lo consumas ni lo guardes.

## Modelos

- Un modelo tipado implementa `Model[T]` (`model.sal`): escribe `table`, `id`, `attrs`, `build` (y si quiere `rules`, `numeric_fields`); el resto lo da el protocolo. No copies `save`/`valid`/`to_json` entre modelos: si falta algo común, añádelo como método provisto del protocolo.
- Un método provisto y un `static` del mismo nombre chocan (`Tipo__nombre`): por eso el protocolo usa `load`/`list` y el modelo expone `static T.find`/`T.all`.
- Límites actuales de sal: no se admiten comentarios dentro del cuerpo de un `protocol` (E_PARSE); dos tipos del mismo módulo con el mismo protocolo con métodos provistos dan E_TYPE ("expected &B, found &A"): un modelo por módulo.
- Las validaciones van por `validate_rules` / `validate_unique` (las comparte `Record`).

## Mapas de cadenas

- Se usa `Kv` (`util.sal`), un `struct` sobre `Dict[String, String]`: `kv.get(&k)`, `kv.set(&k, v)`, `kv.has(&k)`, `kv.remove(&k)`, `kv.len()`, `kv.merge(&otro)`, `kv.clear()`.
- Para recorrerlo: `ks = kv.keys()` (lista de salkit, **ordenada alfabéticamente**) y `kv.get(sk_sl_get(&ks, i))`. No dependas del orden de inserción.
- Las copias de un `Kv` comparten los datos. No se puede guardar un `Kv` en un `vec` (solo guarda `Int`): usa un campo de struct.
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

- Usar el compilador actual: `sal/target/debug/sal` (el de `~/.cargo/bin` es antiguo y no tiene `sal test`).
- `sal install && sal test` en la raíz. Los tests viven en `tests/sal/test_*.sal` y devuelven el número de fallos como código de salida.
- Para probar contra Postgres: `examples/blog` (`docker compose up -d --wait`, `DATABASE_URL=postgres://blog:blog@127.0.0.1:55433/blog_development`).
