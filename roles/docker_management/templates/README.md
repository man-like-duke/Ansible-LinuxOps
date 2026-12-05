# Templates

This role deliberately ships no Jinja2 templates. It manages the upstream
`nginx:alpine` image directly, with no host bind mounts and no custom Nginx
configuration. The directory exists to keep the role structure consistent with
the other roles in this lab.
