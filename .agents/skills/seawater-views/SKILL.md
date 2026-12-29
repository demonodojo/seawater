---
name: seawater-views
description: Escribe y depura plantillas de seawater (HTML con {{ }}, {% %} y filtros), layouts y parciales. Úsala al crear o modificar app/views/*.html.tpl, arreglar datos que no aparecen o se escapan mal, añadir bucles/condicionales/filtros o construir el contexto JSON de una vista.
---

# Plantillas de seawater

Ubicación: `app/views/<controlador>/<acción>.html.tpl`, layouts en `app/views/layouts/`, parciales con
guion bajo (`_form.html.tpl`). `SEAWATER_VIEWS` cambia el directorio (por defecto `app/views`).

## Sintaxis

| Sintaxis | Significado |
|---|---|
| `{{ expr }}` | valor escapado con HTML (`&lt;`, `&amp;`, …) |
| `{{{ expr }}}` | valor **sin** escapar (solo con HTML de confianza, p. ej. `csrf_field`, `yield`) |
| `{% if c %}…{% elsif c %}…{% else %}…{% end %}` | condicional |
| `{% unless c %}…{% end %}` | condicional negado |
| `{% each lista as x %}…{% end %}` | bucle; `@index` (0-based) y `@index1` (1-based) dentro |
| `{% render "posts/form" %}` | parcial `app/views/posts/_form.html.tpl` |
| `{# comentario #}` | comentario, no se emite |
| `expr \| filtro \| filtro:arg` | filtros encadenados |

`expr` es una ruta con puntos (`post.title`, `flash.notice`), un literal entre comillas, un número,
`yield` (cuerpo de la vista dentro del layout) o una variable de bucle. No hay expresiones arbitrarias:
nada de aritmética, llamadas a métodos, `and`/`or` ni comparaciones salvo las de `if`.

Condiciones de `if`/`elsif`/`unless`: ruta (verdadero si no está vacía/0/false), `ruta == valor`,
`ruta != valor`, `!cond`, literal `"texto"`. Un valor ausente es falso; `"0"` es falso; un array u
objeto vacío es falso. Para combinar condiciones, calcula el booleano en el controlador y pásalo en el
contexto.

## Filtros

`upcase`, `downcase`, `capitalize`, `length` (longitud en bytes), `truncate:N`, `default:"x"` (solo si
está vacío), `url_encode`, `json` (comillas JSON), `br` (escapa y convierte saltos de línea en `<br>`),
`raw` (no escapa; equivalente a `{{{ }}}`).

```html
<h1>{{ post.title | default:"Sin título" }}</h1>
<time>{{ post.created_at | truncate:10 }}</time>
<p>{{ post.body | br }}</p>
<input value="{{ q | url_encode }}">
```

## Layouts y parciales

`layouts/application.html.tpl` envuelve cada `c.render`; coloca el contenido con `{{{ yield }}}` y
variables globales como `{{ csrf_token }}` o `{% if flash.notice %}`. Un `c.render_plain` no aplica
layout. Los parciales ven el mismo contexto; pásales datos por el contexto del render, no por parámetros.
Si el parcial no existe, la salida incluye `<!-- missing partial ... -->` (no es un error fatal).

## Contexto desde el controlador

```sal
c.render(&"posts/index", &json_object(&{posts: rows}))
```

- `rows`/`rec.to_json()` ya son JSON del servidor PGWire (`to_jsonb`), así que los tipos se conservan.
- `json_object(&{clave: valor})` arma el objeto desde un diccionario cuyos valores ya son JSON: pasa los
  textos por `json_quote` (`salkit/json.sal`) y los `Kv` (por ejemplo `errors`) por `kv_to_json`. No
  concatenes llaves y comillas a mano.
- Claves: usa nombres simples (`posts`, `post`, `errors`, `form_action`); se resuelven por ruta con
  puntos.
- En código sal, cada `{` literal en una cadena se escribe `{{` (el generador lo hace en `{{"key":…}}`).

## Escapado y seguridad

`{{ }}` escapa; úsalo siempre con datos de usuario. `{{{ }}}` y el filtro `raw` solo para HTML generado
por el framework (`csrf_field`, `yield`) o contenido saneado. `br` escapa antes de insertar `<br>`.
Nunca metas JSON de usuario dentro de un `<script>` con `{{{ }}}`.

## Comprobar

- Los tests de plantillas viven en `tests/sal/test_view.sal` y usan `view_render_string(tpl, ctx,
  yield, views_dir)`; en tests se sustituyen llaves por `~`/`^` para no ensuciar las cadenas. Añade un
  caso ahí si cambias el motor.
- `sal test` en la raíz; para una app, arranca `bin/seawater server` y mira la página.
- Si un valor sale vacío, comprueba la ruta exacta en el JSON del contexto (los nombres son
  sensibles a mayúsculas) y que el controlador no lo esté pisando con un global.
