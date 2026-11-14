<h1>Posts</h1>
{% unless posts %}<p>No hay posts todavía.</p>{% end %}
<ul>
{% each posts as p %}  <li>#{{ p.id }} <a href="/posts/{{ p.id }}">{{ p.title }}</a></li>
{% end %}</ul>
