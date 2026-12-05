# Ansible Linux Lab

A hands-on Linux administration and Ansible lab that runs on **WSL2 + Docker**,
with no virtual machines. Built to practise real infrastructure workflows on an
8 GB laptop.

## Architecture

```
Windows 11
├── Docker Desktop (WSL2 backend)
│   ├── linux-node-1   Ubuntu 24.04 + sshd + nginx   :2221 -> 22, :8081 -> 80
│   └── linux-node-2   Ubuntu 24.04 + sshd + nginx   :2222 -> 22, :8082 -> 80
│
└── WSL2 Ubuntu 26.04  (Ansible control node)
    └── SSH (key-based) -> 127.0.0.1:2221 / 127.0.0.1:2222
```

Ansible is agentless: the control node connects over SSH and runs Python modules
on the targets. The containers are managed nodes, not VMs.

## Layout

```
.
├── ansible.cfg              # inventory/roles paths, SSH behaviour
├── compose.yaml             # two target nodes, 256 MB / 0.5 CPU each
├── docker/
│   ├── Dockerfile           # ubuntu:24.04 + openssh-server + python3 + sudo
│   └── entrypoint.sh        # unique host keys, sshd in foreground
├── inventory/
│   ├── hosts.yml            # group `web`, connection variables
│   ├── group_vars/web.yml   # environment overrides
│   └── host_vars/           # per-node site name, colour, published port
├── playbooks/site.yml       # orchestration entry point
├── roles/
│   ├── base/                # packages, group, user, sudo, directories
│   └── nginx/               # installation, templates, validation, reload
└── .env                     # local public key (gitignored)
```

## Prerequisites

- Windows 11 with WSL2 and Docker Desktop (WSL integration enabled for Ubuntu)
- Ansible installed in the WSL Ubuntu distro
- An SSH key pair on the control node

## Quick start

```bash
# 1. One-time: create a lab key (no passphrase; lab use only)
ssh-keygen -t ed25519 -C ansible-linux-lab -f ~/.ssh/lab_ed25519

# 2. Put the PUBLIC key in .env
cp .env.example .env
$EDITOR .env        # SSH_PUBKEY=ssh-ed25519 AAAA... ansible-linux-lab

# 3. Build and start the two nodes
docker compose up -d --build

# 4. Verify connectivity
ansible -m ping all
```

Expected: both hosts return `SUCCESS` / `"ping": "pong"`.

## Design notes

- **No systemd in the containers.** `sshd` runs as PID 1. Service management
  that relies on `systemd`/`service` will not work; later roles validate and
  reload services explicitly instead of pretending containers are VMs.
- **Disposable nodes.** Host keys are regenerated on every container start, so
  `host_key_checking` is disabled in `ansible.cfg`. In production this would be
  replaced with managed `known_hosts`.
- **Bootstrap user.** The image creates `ansible` with key-only SSH and
  passwordless sudo so automation can connect. Additional users and permission
  changes are applied by Ansible itself.
- **Docker Desktop networking.** Published ports are reachable from the Ubuntu
  distro on `127.0.0.1`, which is why the inventory uses it.

### Templates, validation, and handlers

`roles/nginx` installs Nginx and renders two Jinja2 templates from
`roles/nginx/templates/`:

- `lab-site.conf.j2` — the vhost, including the app version as a response header
- `index.html.j2` — the visible page (hostname, environment, version)

Values come from `inventory/group_vars/web.yml` (environment, version) and
`inventory/host_vars/<node>.yml` (site name, accent colour, published port).

Configuration tasks notify the `nginx configuration changed` topic. Two handlers
run in order:

1. `nginx -t` — validate the assembled configuration.
2. `nginx -s reload` — only if validation succeeded.

Containers do not run systemd, so Nginx is started with `nginx` (guarded by
`pgrep`) and reloaded with `nginx -s reload`; `systemctl` would not work. If the
new configuration is invalid, the running Nginx keeps serving the old one.

### Roles

`playbooks/site.yml` applies two roles:

- `base` — packages, `labteam` group, `labuser`, passwordless sudo for the
  automation account, and the `/opt/lab` directories with owner/mode.
- `nginx` — installation, templated vhost and page, default-site removal,
  validation, and handler-driven reload.

Each role's `defaults/` holds overridable knobs; its `vars/` holds internal
constants (file paths, the sudoers rule) that inventory data should not
override. HTTP verification lives in `roles/nginx/tasks/verify.yml`, runs on the
control node, and is reached only after `meta: flush_handlers`.

## Status

- [x] WSL2 control node with Ansible
- [x] Two Docker-managed Linux nodes over SSH
- [x] Inventory and Ansible connectivity
- [x] Baseline playbook and variables
- [x] Handlers and templates
- [x] Roles
- [x] User and permission management
- [x] Nginx deployment
- [ ] Linux hardening
- [ ] Docker management with Ansible
- [ ] Idempotency evidence and full documentation
