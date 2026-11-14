<h1>{{ post.title }}</h1>
<p>{{ post.body | br }}</p>
<p><a href="/posts/{{ post.id }}/edit">Editar</a></p>
<form method="post" action="/posts/{{ post.id }}">
  {{{ csrf_field }}}<input type="hidden" name="_method" value="delete">
  <button>Eliminar</button>
</form>
