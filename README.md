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
│   ├── hardening/           # SSH, accounts, sudo, file permissions
│   └── nginx/               # installation, templates, validation, reload
├── scripts/
│   ├── audit-linux.sh       # read-only audit (before/after)
│   └── verify-stage7.sh     # focused post-hardening evidence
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

`playbooks/site.yml` applies three roles in order:

- `base` — packages, `labteam` group, `labuser`, passwordless sudo for the
  automation account, and the `/opt/lab` directories with owner/mode.
- `hardening` — SSH drop-in policy, account/sudo tightening, and sensitive file
  modes. It runs after `base` because the accounts and sudoers rule must exist,
  and before `nginx` so the application is deployed on a hardened host. Its SSH
  handler is flushed inside the role, so a failed validation stops the play
  before Nginx is touched.
- `nginx` — installation, templated vhost and page, default-site removal,
  validation, and handler-driven reload.

Each role's `defaults/` holds overridable knobs; its `vars/` holds internal
constants (file paths, the sudoers rule, the sshd drop-in path) that inventory
data should not override. HTTP verification lives in
`roles/nginx/tasks/verify.yml`, runs on the control node, and is reached only
after `meta: flush_handlers`.

### Linux hardening

`roles/hardening` owns `/etc/ssh/sshd_config.d/10-lab.conf` as a Jinja2
template. It does not replace `/etc/ssh/sshd_config`; it manages a drop-in and
uses `sshd -T` to prove the effective result. The template task validates the
candidate with `sshd -t -f %s` before moving it into place. On a change, the
handler runs `sshd -t` against the assembled configuration and then
`kill -HUP 1`; PID 1 is `sshd` in this container, so `systemctl` is not
available or appropriate.

#### Before / after evidence

| Control | Before | After | Verified with |
|---|---|---|---|
| Root SSH login | `permitrootlogin no` | `no` enforced by the role | `sshd -T` |
| Password authentication | `passwordauthentication no` | `no` + `authenticationmethods publickey` | `sshd -T` |
| Allowed SSH users | `allowusers ansible` | `allowusers ansible` | `sshd -T` |
| `MaxAuthTries` | 6 | 3 | `sshd -T` |
| `LoginGraceTime` | 120 | 30 | `sshd -T` |
| `ClientAliveInterval` / `CountMax` | 0 / 3 | 300 / 2 | `sshd -T` |
| TCP forwarding | `allowtcpforwarding yes` | `no` | `sshd -T` |
| Agent forwarding | `allowagentforwarding yes` | `no` | `sshd -T` |
| X11 / empty passwords | `no` / `no` | `no` / `no` | `sshd -T` |
| Sudo group members | `ubuntu,ansible` | empty | `getent group sudo`, `id` |
| Automation sudo | `%sudo` plus NOPASSWD drop-in | NOPASSWD drop-in only | `sudo -u ansible sudo -n true` |
| `labuser` sudo | none | none | `sudo -u labuser sudo -n true` → denied |
| `/etc/sudoers.d` | `0755 root:root` | `0750 root:root` | `stat` |
| SSH/sudo/account files | 0644 / 0440 / 0640 / 0600 | enforced | `stat` |
| Listening sockets | 22, 80, Docker DNS | 22, 80, Docker DNS | `ss -lntup` |
| Installed packages | 162 installed, 102 manual | unchanged; nothing removed | `apt-mark showmanual` |
| Ansible SSH | ping OK | ping OK after reload | fresh `ansible -m ping` |
| Nginx | 200, v1.0.2 | 200, v1.0.2 | `curl`, `ansible.builtin.uri` |

The `ansible` account keeps its explicit `NOPASSWD` rule in
`/etc/sudoers.d/ansible`; it was removed from the broad `%sudo` group so the
validated drop-in is the single source of sudo privilege. The unused `ubuntu`
account is not deleted, but it is removed from every supplementary group
(including `sudo`). `labuser` remains outside `sudo` entirely.

#### Validation and idempotency

The role validates with `sshd -t` and `visudo -cf`, inspects with `sshd -T`,
and asserts the effective values rather than trusting the template. After the
SSH reload, a fresh SSH connection and `ansible -m ping` both succeed. Two
consecutive `ansible-playbook playbooks/site.yml` runs report:

```
linux-node-1 : ok=43 changed=0 unreachable=0 failed=0 skipped=1
linux-node-2 : ok=43 changed=0 unreachable=0 failed=0 skipped=1
```

The skipped task is the guarded Nginx start (already running). The first
hardening application changed five resources per node (drop-in,
`/etc/sudoers.d` mode, `ubuntu` group removal, `ansible` group removal, sshd
reload); every later run is `changed=0`. Two verification-only issues were
found and fixed during the first application: a misplaced `when:` and an
unreliable `sudo -l -U` return code. Neither affected the applied security
state; the final check uses `sudo -u labuser sudo -n true` to test the actual
capability.

#### Package surface and excluded controls

The image has 162 installed packages, 102 marked manual. The manual set is
inflated by the Ubuntu base image; project-intentional packages are `curl`,
`htop`, `tree`, `vim` (base role), `nginx` (nginx role), and `openssh-server`,
`python3`, `sudo`, `iproute2`, `procps`, `ca-certificates` (image). No package
was removed: package minimization belongs in the image build (smaller base,
`--no-install-recommends`, explicit package list), not in destructive runtime
cleanup.

The following controls are deliberately **not** implemented in the containers:

| Control | What it normally does | Why not here | Where it belongs |
|---|---|---|---|
| Kernel `sysctl` hardening | Restricts network/IPC/kernel attack surface | The container shares the host kernel; most knobs are namespaced or read-only, and changes affect the host | Host/VM provisioning or Kubernetes pod security |
| UFW / iptables / firewalld | Host-level packet filtering | Docker publishes ports at the host layer; container rules do not control host exposure and can conflict with Docker | Docker host, cloud security group, or network policy |
| fail2ban | Bans hosts after failed authentication | Key-only auth for a single account, no public SSH exposure, and no systemd/journald for log-driven banning | Internet-facing host with a real SSH service |
| systemd hardening | `PrivateTmp`, `NoNewPrivileges`, sandboxing | No systemd in these containers; PID 1 is `sshd` | Real systemd host |
| auditd | Kernel-level audit trail | No auditd/systemd; kernel audit is host-scoped | Real host or compliance environment |
| SELinux / AppArmor | Mandatory access control | Not enabled in these containers | Host with a MAC policy |

## Status

- [x] WSL2 control node with Ansible
- [x] Two Docker-managed Linux nodes over SSH
- [x] Inventory and Ansible connectivity
- [x] Baseline playbook and variables
- [x] Handlers and templates
- [x] Roles
- [x] User and permission management
- [x] Nginx deployment
- [x] Linux hardening
- [ ] Docker management with Ansible
- [x] Idempotency evidence and full documentation
