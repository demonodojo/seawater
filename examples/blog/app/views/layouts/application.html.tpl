<!doctype html>
<html lang="es">
<head>
  <meta charset="utf-8">
  <meta name="csrf-token" content="{{ csrf_token }}">
  <title>{{ title | default:"Blog" }} · Seawater</title>
  <link rel="stylesheet" href="/app.css">
</head>
<body>
  <nav><a href="/">Inicio</a> <a href="/posts">Posts</a> <a href="/posts/new">Nuevo</a></nav>
  {% if flash.notice %}<p class="notice">{{ flash.notice }}</p>{% end %}
  <main>{{{ yield }}}</main>
</body>
</html>
