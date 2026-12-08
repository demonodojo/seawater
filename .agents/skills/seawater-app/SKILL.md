---
name: seawater-app
description: Crea, genera, arranca y verifica aplicaciones web seawater (framework sal tipo Rails con QuestDB). Úsala al iniciar un proyecto seawater, añadir un recurso con los generadores, aplicar migraciones, levantar el servidor o diagnosticar por qué la app no compila o no responde.
compatibility: Requiere el compilador sal actual (sal/target/debug/sal), bash, y Docker o un QuestDB compatible con PostgreSQL Wire para las apps con base de datos.
---

# Crear y operar una app seawater

El framework vive en la raíz de este repositorio (módulos planos: `router.sal`, `view.sal`,
`record.sal`…). Las apps son proyectos sal independientes que declaran `seawater` como dependencia por
ruta, como `examples/blog`.

## Compilador correcto

Usa el `sal` en construcción, no el de `~/.cargo/bin` (antiguo, sin `sal test`):

```bash
SAL=/ruta/a/sal/target/debug/sal
```

`bin/seawater` invoca `sal` del `PATH`; se puede sobreescribir con `SAL_BIN`:

```bash
SAL_BIN=/ruta/a/sal/target/debug/sal bin/seawater new miapp
```

## Crear una app

Desde la raíz del framework:

```bash
SAL_BIN=/ruta/a/sal/target/debug/sal bin/seawater new miapp
```

Genera `Sal.toml` con `io`, `salkit`, `pgsal` y `seawater` (rutas absolutas al repo), `main.sal`,
`config/routes.sal` con los marcadores `# seawater:imports`, `# seawater:routes`,
`# seawater:dispatch`, un controlador `pages`, un layout y las tareas de migración. Ejecuta `sal install`
al final; si cambian las dependencias, repite `sal install`.

La app escucha en `127.0.0.1` (limitación de `tcp_listen`) y es de un solo hilo y una conexión: para
exponerla, pon un proxy inverso delante.

## Generadores

```bash
bin/seawater generate scaffold article title:string body:text views:integer public:boolean price:float
bin/seawater generate model|controller <nombre> [campo:tipo ...]
```

Tipos: `string`, `text`, `integer`, `boolean`, `float`. `scaffold` crea modelo, migración, controlador,
vistas y registra las rutas insertando líneas **antes** de los marcadores `# seawater:*` de
`config/routes.sal`. Si alguien borró esos marcadores, el script lo avisa: añade a mano el `import`, el
`router_resources(r, "<tabla>")` y la rama del controlador en `app_dispatch` (`match &c.controller` o
`if c.controller_is(&"<tabla>") != 0`, como el resto del fichero).

Tras un scaffold:

```bash
bin/seawater migrate
bin/seawater server 3000
```

## Base de datos

`DATABASE_URL=questdb://usuario:clave@host:puerto/bd` o `DB_HOST`/`DB_PORT`/`DB_USER`/
`DB_PASSWORD`/`DB_NAME` (por defecto `127.0.0.1:8812`). Para el ejemplo incluido:

```bash
cd examples/blog
docker compose up -d --wait          # questdb-rust con PGWire en 127.0.0.1:55433
export DATABASE_URL=questdb://admin:quest@127.0.0.1:55433/qdb
bin/seawater migrate      # o: sal run tasks/migrate.sal
bin/seawater rollback
```

Las migraciones son `db/migrate/NNN_descripcion.sql` con su `.down.sql`; `db_migrate` recorre el
directorio, aplica las pendientes y las registra en `schema_migrations`. La versión es el prefijo antes
del primer `_` (`001_create_posts.sql` → `001`): usa el mismo prefijo en el `.down.sql`.

## Servidor y entorno

```bash
bin/seawater server [puerto]     # sal build main.sal -o target/app; reinicia si el proceso muere
PORT=3000 bin/seawater server
```

Variables: `PORT` (3000), `SEAWATER_ENV` (`development`|`production`|`test`), `SECRET_KEY_BASE`
(obligatoria en producción; en desarrollo hay una clave insegura por defecto), `SEAWATER_VIEWS`
(`app/views`), `SEAWATER_PUBLIC` (`public`). Un `panic` aborta el proceso; el script `server` lo
reinicia.

## Verificar

1. `sal install && sal test` en la raíz del framework (tests del framework) o en la app.
2. `sal build main.sal -o target/app` compila.
3. `curl -i http://127.0.0.1:3000/` responde 200; una ruta inexistente da 404 y un método no
   permitido sobre una ruta existente da 405.
4. Un `POST` sin token CSRF devuelve 422 (salvo rutas `/api/…`).

## Fallos frecuentes

- **No compila tras mover la app**: las rutas de `Sal.toml` son absolutas; ajústalas o vuelve a generar.
- **404 en todo**: falta el `import` del controlador en `config/routes.sal`, falta la rama en
  `app_dispatch`, o el `seawater/server.sal` no encuentra `config/routes.sal` (se importa por ruta
  relativa desde el módulo, así que la app debe llamarse desde su raíz).
- **Segfault al final de una petición**: el despacho consumió el `Ctx` (se pasó por valor en vez de
  `c: &Ctx`) y sal liberó sus cadenas. Ver la skill `seawater-request-response`.
- **El servidor no ve cambios**: `bin/seawater server` compila una vez; reinícialo.
- **Migración a medias**: `db_migrate` ejecuta `BEGIN; …; INSERT schema_migrations; COMMIT`; si una
  migración falla, revisa `db_last_error` y el orden de los `.sql` en `db/migrate`.
