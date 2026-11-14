{% if errors %}<ul class="errors">{% each errors as e %}<li>{{ e }}</li>{% end %}</ul>{% end %}
<form method="post" action="{{ form_action }}">
  {{{ csrf_field }}}
  {% if form_method == "patch" %}<input type="hidden" name="_method" value="patch">{% end %}
  <p><input name="post[title]" value="{{ post.title }}" placeholder="Título"></p>
  <p><textarea name="post[body]" placeholder="Contenido">{{ post.body }}</textarea></p>
  <button>Guardar</button>
</form>
