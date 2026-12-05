# Ansible Linux Lab

A hands-on Linux administration and Ansible lab that runs on **WSL2 + Docker**,
with no virtual machines. Built to practise real infrastructure workflows on an
8 GB laptop.

## Architecture

```
Windows 11
├── Docker Desktop (WSL2 backend)
│   ├── linux-node-1   Ubuntu 24.04 + sshd + nginx   :2221 -> 22, :8081 -> 80
│   ├── linux-node-2   Ubuntu 24.04 + sshd + nginx   :2222 -> 22, :8082 -> 80
│   └── ansible-managed-nginx   nginx:1.31.10-alpine :8080 -> 80
│
└── WSL2 Ubuntu 26.04  (Ansible control node)
    ├── SSH (key-based) -> 127.0.0.1:2221 / 127.0.0.1:2222
    └── Docker API (unix:///var/run/docker.sock) -> Docker Desktop
```

Ansible is agentless: for the Linux nodes, the control node connects over SSH
and runs Python modules on the targets. The containers are managed nodes, not
VMs.

Two management models coexist. `linux-node-1` and `linux-node-2` are configured
over SSH by `playbooks/site.yml`. `ansible-managed-nginx` is not an SSH target
and is not in the `web` inventory: its network, image, and container are
declared in Ansible and applied through the Docker API by
`playbooks/docker.yml`.

## Layout

```
.
├── ansible.cfg              # inventory/roles paths, SSH behaviour
├── compose.yaml             # existing two-node target stack (unchanged)
├── docker/                  # image for the SSH target nodes
│   ├── Dockerfile           # ubuntu:24.04 + openssh-server + python3 + sudo
│   └── entrypoint.sh        # unique host keys, sshd in foreground
├── inventory/
│   ├── hosts.yml            # group `web`, connection variables
│   ├── group_vars/web.yml   # environment overrides
│   └── host_vars/           # per-node site name, colour, published port
├── playbooks/
│   ├── site.yml             # base -> hardening -> nginx over SSH
│   └── docker.yml           # separate Docker-API workload (Stage 8)
├── roles/
│   ├── base/                # packages, group, user, sudo, directories
│   ├── hardening/           # SSH, accounts, sudo, file permissions
│   ├── nginx/               # installation, templates, validation, reload
│   └── docker_management/   # network, pinned image, container via API
├── scripts/
│   ├── audit-linux.sh       # read-only audit (before/after)
│   └── verify-stage7.sh     # focused post-hardening evidence
└── .env                     # local public key (gitignored)
```

## Prerequisites

- Windows 11 with WSL2 and Docker Desktop (WSL integration enabled for Ubuntu)
- Ansible installed in the WSL Ubuntu distro
- An SSH key pair on the control node
- Python Docker SDK (`python3-docker`) and the `community.docker` collection
  for the Docker API workload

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

# 5. Optional: manage the disposable Docker workload through the API
ansible-playbook playbooks/docker.yml
```

Expected: both hosts return `SUCCESS` / `"ping": "pong"`, and the Docker
playbook reports the managed container as healthy on port 8080.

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

The Stage 8 role is intentionally not in that list. `playbooks/docker.yml`
targets `localhost` with `connection: local` and applies `docker_management`
against the Docker API; it never runs against the `web` inventory.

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

## Docker management with Ansible (Stage 8)

### Objective

Stage 8 adds a second management model: Ansible configures the Docker engine
through the Docker API. It is deliberately separate from the SSH-managed Linux
nodes and does not change their architecture, hardening, users, or Nginx.

### Docker API architecture

```
SSH model:
Ansible -> SSH -> linux-node-1 / linux-node-2
        -> Linux configuration -> nginx + users + permissions + hardening

Docker API model:
Ansible -> unix:///var/run/docker.sock -> Docker Desktop engine
        -> ansible-managed-nginx
```

`ansible-managed-nginx` is not a managed Linux node. It has no SSH service, no
inventory entry, no users, and no host-level hardening role. It is one
disposable container whose lifecycle is described in Ansible tasks. The
existing node stack still uses `compose.yaml` and remains unchanged.

### community.docker dependency

| Component | Version | Notes |
|---|---|---|
| `ansible-core` | 2.20.1 | Ansible control node in WSL2 |
| `community.docker` | 5.0.4 | installed collection |
| Python Docker SDK | 7.1.0 (`python3-docker 7.1.0-2ubuntu1`) | required by the Docker modules |
| `requests` | 2.32.5 | SDK dependency |
| Docker Engine | 29.2.1 (API 1.53) | Docker Desktop |
| Connection | `unix:///var/run/docker.sock` | Docker Desktop WSL integration socket |

The Python SDK was installed from the distro package because `pip` is not
installed on the control node:

```bash
sudo apt-get install -y python3-docker
```

The socket is not assumed blindly. Every module receives the explicit
`docker_host` value, and the role starts with
`community.docker.docker_host_info`; if the API or SDK is unavailable, the play
fails before touching resources. No Docker Engine or additional daemon was
installed inside WSL, and no Docker Desktop configuration was changed.

The project's `docker/` directory shadows `import docker` when Python runs from
the repository root. SDK checks are therefore run from a neutral directory;
Ansible modules execute from their own temporary module directory, so the role
itself is unaffected.

### Managed resources

| Resource | Name | Module | Purpose |
|---|---|---|---|
| Network | `ansible-lab-net` | `community.docker.docker_network` | dedicated bridge network |
| Image | `nginx:1.31.10-alpine` | `community.docker.docker_image` | pinned upstream image |
| Container | `ansible-managed-nginx` | `community.docker.docker_container` | disposable web workload |

No volume is created: the workload serves the image's static page and has no
persistent state. No Docker Compose file is used for Stage 8.

### Image choice

`nginx:1.31.10-alpine` is a specific patch release on Alpine. The tag is
explicit and is not `latest`. Mutable tags make a deployment non-reproducible:
the same playbook can silently deploy different bytes, and a rollback cannot
identify what previously ran. Pinning a version makes the intent reviewable.

This lab pins a tag rather than a digest. A stricter production policy would
use the digest form; the digest observed for this tag was
`sha256:7fc0fb4af7bf006aeb31aea88069976060f8f0a0a86b667126742cc17f4e31ae`.
The tag-to-digest mapping can still change if the publisher republishes the
tag, which is why digest pinning is stronger.

### Container configuration

| Setting | Value |
|---|---|
| Name | `ansible-managed-nginx` |
| Image | `nginx:1.31.10-alpine` |
| Restart policy | `unless-stopped` |
| Published port | `8080` -> container `80/tcp` |
| Network | `ansible-lab-net` (bridge) |
| Health check | local HTTP request inside the container |
| Privileged | `false` |
| Host networking | no (`NetworkMode=ansible-lab-net`) |
| Docker socket mount | no |
| Host filesystem mounts | none (`Mounts` is empty) |
| Capabilities | drop `ALL`; add `CHOWN`, `KILL`, `NET_BIND_SERVICE`, `SETGID`, `SETUID` |
| Security option | `no-new-privileges:true` |

Labels written to the network and container:

- `com.ansible.managed=true`
- `com.ansible.role=docker_management`
- `com.ansible.stage=8`
- `com.ansible.workload=ansible-managed-nginx`

The official `nginx:alpine` image is **not fully rootless**. The master process
runs as root inside the container so it can bind port 80 and drop its workers;
the worker processes run as UID 101 (`nginx`). Docker Desktop's `docker top`
may resolve UID 101 to a host-side username such as `statd` from the VM's
passwd file; that is a display artifact, not the container user. A fully
rootless design would need a non-root image, a custom configuration, and an
unprivileged listening port, which is outside this stage.

### Health check

The container health check is:

```text
wget -q -O /dev/null http://127.0.0.1:80/ || exit 1
```

It runs every 10 seconds with a 3-second timeout, 3 retries, and a 5-second
start period. `wget` is provided by BusyBox in the Alpine image. This verifies
that nginx answers an HTTP request from inside the container, not merely that a
process exists. Verification reads `.State.Health.Status` through
`community.docker.docker_container_info` and requires `healthy`; the Docker
health log recorded exit code 0 for every check.

### Verification

`roles/docker_management/tasks/verify.yml` checks:

- the `ansible-lab-net` network exists and uses the bridge driver;
- the `nginx:1.31.10-alpine` image exists;
- the container exists, is running, and uses the expected image;
- the restart policy is `unless-stopped`;
- only `8080:80` is published and the expected network is attached;
- Docker reports the container as `healthy`;
- the ownership labels are present;
- `Privileged=false`, `CapDrop=[ALL]`, the exact capability allow-list, and
  `no-new-privileges` are in effect;
- there are no bind mounts and no Docker socket mount;
- HTTP `127.0.0.1:8080` returns 200 with the expected Nginx page;
- `linux-node-1` and `linux-node-2` containers are still running;
- HTTP `127.0.0.1:8081` and `127.0.0.1:8082` still return 200.

`ansible -m ping all` is also run after the playbook to prove the SSH path is
still healthy. All checks are read-only inspections; they do not replace the
Stage 7 hardening verification.

### Idempotency results

First run after teardown:

```text
localhost : ok=18 changed=3 unreachable=0 failed=0 skipped=4
```

The three changes were the network, the image pull, and the container. The
immediately following run:

```text
localhost : ok=17 changed=0 unreachable=0 failed=0 skipped=4
```

No `changed_when: false` is used to hide Docker changes; only read-only
inspection tasks are marked unchanged. Tightening the capability and
`no-new-privileges` settings later recreated the container once (`changed=1`),
and the next run returned to `changed=0`.

### Recovery after manual container stop

```text
docker stop ansible-managed-nginx
# Status=exited, Running=false, HTTP 8080 -> no response

ansible-playbook playbooks/docker.yml
# changed=1, Status=running, Health=healthy, HTTP 8080 -> 200
```

Ansible started the existing stopped container; the container ID was unchanged,
so it did not need to recreate it. `linux-node-1`/`linux-node-2` stayed running
and 8081/8082 stayed at 200 throughout.

### Ansible + community.docker vs Docker Compose

| | Docker Compose | Ansible + community.docker |
|---|---|---|
| Focus | an application/service stack | individual Docker resources inside a broader configuration workflow |
| Desired state | `compose.yaml` | Ansible tasks and variables |
| Engine access | Compose CLI talks to the Docker API | Ansible modules talk to the Docker API |
| Strengths | concise local app lifecycle, service relationships, one command | inventory, variables, templating, cross-host orchestration, integration with SSH-managed hosts, explicit lifecycle state |
| Trade-offs | limited to the Compose model; not general configuration management | more verbose for one app stack; requires the collection and Python SDK |

Neither approach universally replaces the other. Compose is a good fit for a
self-contained application stack on one Docker engine. Ansible is a good fit
when Docker resources are one part of a larger multi-host configuration
workflow, or when Docker resources must share inventory, variables,
verification, and lifecycle controls with non-Docker hosts. This stage uses
`community.docker` because the objective is to demonstrate Ansible managing the
Docker API. The existing `compose.yaml` node stack is intentionally left alone.

### Cleanup and lifecycle

`docker_management_state` defaults to `present`. Explicit teardown is:

```bash
ansible-playbook playbooks/docker.yml -e docker_management_state=absent
```

The role removes, in order, the container, the network, and — because
`docker_management_remove_image_on_cleanup` defaults to `true` — the pinned
image. It never targets `linux-node-1` or `linux-node-2`. Set
`docker_management_remove_image_on_cleanup: false` to keep the image as a pull
cache.

The cleanup test reported `changed=3`; afterwards the Stage 8 container,
network, and image were gone, while both node containers stayed up, 8081/8082
returned 200, and SSH ping succeeded. A later `present` run recreated the
workload (`changed=3`), and the following run was `changed=0`.

### Security considerations

- **Docker API access is highly privileged.** Anyone who can reach the Docker
  socket can create privileged containers, mount host paths, or otherwise
  affect the host. Membership in the `docker` group is effectively
  root-equivalent. Protect the socket and do not expose it over the network.
- The managed container does **not** mount `/var/run/docker.sock`, does not use
  `privileged`, does not use host networking, has no host bind mounts, and
  publishes only port 8080.
- Capabilities are dropped to `ALL` and only `CHOWN`, `KILL`,
  `NET_BIND_SERVICE`, `SETGID`, and `SETUID` are added; `no-new-privileges` is
  enabled.
- The official `nginx:alpine` image is not fully rootless: the master runs as
  root inside the container and workers run as UID 101. A genuinely rootless
  design would require a different image and configuration.
- The existing SSH-managed nodes keep their Stage 7 hardening. Stage 8 changes
  neither their SSH policy nor their Nginx configuration.

### Limitations

- Single Docker engine (Docker Desktop); no clustering, scheduling, or
  multi-node placement. This is **not Kubernetes** and is not a substitute for
  it.
- No persistent volume, TLS, authentication, custom Nginx configuration, or
  application deployment; only the default nginx page.
- Tag pinning is not digest pinning; a publisher can republish a tag.
- The health check covers local HTTP availability only, not upstream
  dependencies.
- Docker Desktop's WSL integration and socket path are environment-specific; a
  remote engine would need a different `docker_host` and TLS settings.
- The role manages a single container and does not model service dependencies
  or an application stack.
- Docker API privilege is coarse: this setup cannot safely delegate control of
  one container to an unprivileged user while blocking the rest of the engine.

## Idempotency and failure testing (Stage 9)

Stage 9 is a controlled test campaign, not a new deployment. No new roles,
workloads, networks, or infrastructure were added. Every failure injection was
reversible, and the repository finishes in the declared desired state.

### Stage 9A baseline

| Check | Result |
|---|---|
| `site.yml` run 1 | `linux-node-1`/`linux-node-2`: `ok=43 changed=0 skipped=1` |
| `site.yml` run 2 | `linux-node-1`/`linux-node-2`: `ok=43 changed=0 skipped=1` |
| `docker.yml` run 1 | `localhost`: `ok=17 changed=0 skipped=4` |
| `docker.yml` run 2 | `localhost`: `ok=17 changed=0 skipped=4` |
| SSH | `ansible -m ping all` → `SUCCESS` / `"ping": "pong"` both nodes |
| Node HTTP | `8081` → 200; `8082` → 200 |
| Node headers | `X-Lab-Version: 1.0.2`; `X-Lab-Environment: lab` |
| Docker workload | `ansible-managed-nginx` running, `healthy`, `unless-stopped` |
| Docker HTTP | `8080` → 200 |
| Stage 7 hardening | read-only verifier passed on both nodes (`rc=0`) |

The Stage 7 verifier confirmed: key-only SSH, `permitrootlogin no`,
`passwordauthentication no`, `AllowUsers ansible`, `MaxAuthTries 3`, the
`/etc/sudoers.d` mode `0750`, passwordless sudo only for `ansible`, no sudo for
`labuser`, and Nginx `nginx -t` success. The hardening state was not changed by
Stage 9.

### Failure tests

#### 9B — Linux file permission drift

- **Precondition:** `/var/www/lab/index.html` was `0644 www-data:www-data`; 8081 returned 200.
- **Drift:** changed the mode to `0666` with `ansible.builtin.file`.
- **Observed:** `stat` reported `mode=666`; 8081 still returned 200 because the file remained readable.
- **Detection:** `nginx : Deploy the custom index page` reported `changed`.
- **Recovery:** the template task restored `0644 www-data:www-data`.
- **Postcondition:** mode `0644`; 8081 returned 200.
- **Counts:** `linux-node-1 changed=1`, `linux-node-2 changed=0`; second run `changed=0`.

No handler was needed: the index page is static content, and its comment states
that changing it does not require an Nginx reload.

#### 9C — Nginx configuration drift

- **Precondition:** config checksum `89d82fdd…`; active headers `1.0.2` / `lab`.
- **Drift:** changed the valid header value to `stage9-drift` with `sed`, ran `nginx -t`, and reloaded Nginx. The syntax stayed valid.
- **Observed:** `X-Lab-Version: stage9-drift`; 8081 returned 200.
- **Detection:** `nginx : Deploy the site configuration` reported `changed`.
- **Recovery:** the handler chain ran `nginx : Validate Nginx before reload` and then `nginx : Reload Nginx`.
- **Postcondition:** the original checksum `89d82fdd…` was restored; headers returned to `1.0.2` / `lab`; 8081 returned 200.
- **Counts:** `changed=2` (config + reload) on node-1, node-2 `changed=0`; second run `changed=0`.

#### 9D — Nginx process failure

- **Precondition:** 3 Nginx processes; 8082 returned 200.
- **Drift:** used `pkill -TERM -x nginx` (no `systemctl`, no `service`). The container does not run systemd.
- **Observed:** `processes=0`, no listener on port 80, 8082 returned `000`.
- **Detection:** `nginx : Start Nginx if it is not running` reported `changed`.
- **Recovery:** the role ran `nginx`, which started a new master and workers.
- **Postcondition:** 3 Nginx processes; 8082 returned 200.
- **Counts:** node-2 `changed=1`, node-1 `changed=0`; second run `changed=0`.

This is reconciliation at playbook runtime, not continuous supervision. The
role only checks `pgrep -x nginx` when the playbook runs.

#### 9E — Docker container stopped

- **Precondition:** container `8492c81e…` running and `healthy`; 8080 returned 200.
- **Drift:** `docker stop ansible-managed-nginx`.
- **Observed:** `Status=exited`, `Running=false`; 8080 returned `000`.
- **Detection:** `docker_management : Reconcile the managed Nginx container` reported `changed`.
- **Recovery:** `state: started` restarted the existing container; the health handler waited for `healthy`.
- **Postcondition:** the **same container ID** was running and healthy; 8080 returned 200.
- **Counts:** `changed=1`; second run `changed=0`.

Docker's `unless-stopped` policy does not override a manual `docker stop`;
Ansible only restores the container when the playbook is run again.

#### 9F — Docker network drift

- **Precondition:** `ansible-managed-nginx` attached to `ansible-lab-net`; 8080 returned 200.
- **Drift:** `docker network disconnect -f ansible-lab-net ansible-managed-nginx`.
- **Observed:** `NetworkSettings.Networks` was `{}`; the loopback health check still reported `healthy`, but 8080 returned `000` because the published port had no container network address.
- **Detection:** `docker_management : Reconcile the managed Nginx container` reported `changed`.
- **Recovery:** Ansible reconnected the existing container to `ansible-lab-net` in place.
- **Postcondition:** the **same container ID** was running, attached to the expected network, and 8080 returned 200.
- **Counts:** `changed=1`; second run `changed=0`.

The module updates the running container's network attachment rather than
recreating the container. The network resource itself was not deleted, so no
network recreation was needed.

#### 9G — Missing managed file

- **Precondition:** `/var/www/lab/index.html` existed at `0644`, hash `ddf11ed1…`; 8082 returned 200.
- **Drift:** deleted the file with `ansible.builtin.file: state=absent`.
- **Observed:** the site root was empty; 8082 returned 403.
- **Detection:** `nginx : Deploy the custom index page` reported `changed`.
- **Recovery:** the template recreated the file.
- **Postcondition:** mode `0644`, owner `www-data:www-data`, the original hash `ddf11ed1…` was restored, 8082 returned 200, and the page contained `Linux Node 2`.
- **Counts:** node-2 `changed=1`, node-1 `changed=0`; second run `changed=0`.

#### 9H — Invalid configuration validation

The invalid value was supplied only as temporary extra-vars; it was not
committed:

```yaml
lab_app_version: '1.0.2"; bogus_directive on; #'
```

The rendered line became:

```text
add_header X-Lab-Version "1.0.2"; bogus_directive on; #" always;
```

- **Precondition:** config checksum `89d82fdd…`; `nginx -t` succeeded; 8081 returned 200 with headers `1.0.2` / `lab`.
- **Drift:** ran `ansible-playbook playbooks/site.yml --limit linux-node-1 -e @/tmp/stage9-invalid-vars.yml`.
- **Detection:** `nginx : Validate the assembled Nginx configuration` failed with `unknown directive "bogus_directive"` at `lab.conf:14`. The run ended `failed=1`, `changed=2` (index page and config), and **no handler ran**.
- **Observed:** the invalid config was on disk and `nginx -t` failed, but the running master (PID 843) and its workers were still serving. 8081 returned 200 with the original headers, because Nginx had not been reloaded.
- **Recovery:** reran the playbook without the invalid extra-var. The template restored the index page and config, validation passed, the handler chain validated and reloaded Nginx.
- **Postcondition:** config checksum `89d82fdd…` restored; `nginx -t` succeeded; 8081 returned 200 with `1.0.2` / `lab`; the next run was `changed=0`.
- **Correction counts:** `changed=3` (index page, config, reload).

The role's explicit `Validate the assembled Nginx configuration` task runs
before `meta: flush_handlers`. When it failed, the notify was still pending and
the reload handler never ran. The working master kept its old in-memory
configuration.

### Failure test matrix

| Test | Drift/failure | Detection | Recovery | Final state |
|---|---|---|---|---|
| Linux file permission | `index.html` mode `0644 → 0666` | `nginx : Deploy the custom index page` | Template reset `0644 www-data:www-data` | Restored; 8081 200; `changed=1 → 0` |
| Nginx configuration | Valid header changed to `stage9-drift` | `nginx : Deploy the site configuration` | Template restore; handler validate + reload | Checksum restored; headers `1.0.2`/`lab`; 8081 200; `changed=2 → 0` |
| Nginx process | `pkill -TERM -x nginx` | `nginx : Start Nginx if it is not running` | Ran `nginx` | 3 processes; 8082 200; `changed=1 → 0` |
| Docker container stopped | `docker stop ansible-managed-nginx` | `docker_management : Reconcile the managed Nginx container` | `state: started`; health handler | Same container ID; healthy; 8080 200; `changed=1 → 0` |
| Docker network drift | Container disconnected from `ansible-lab-net` | `docker_management : Reconcile the managed Nginx container` | Reconnected in place | Same container ID; network attached; 8080 200; `changed=1 → 0` |
| Managed file deleted | `/var/www/lab/index.html` removed | `nginx : Deploy the custom index page` | Template recreated file | Original hash/mode; 8082 200; `changed=1 → 0` |
| Invalid configuration | `bogus_directive` from temporary extra-var | `nginx : Validate the assembled Nginx configuration` | Fixed extra-var; template restored; handler reloaded | `failed=1`, no handler; correction `changed=3`; final `changed=0`; 8081 200 |

### Final convergence

After all seven tests:

```text
site.yml run 1: linux-node-1/2 ok=43 changed=0 skipped=1
site.yml run 2: linux-node-1/2 ok=43 changed=0 skipped=1
docker.yml run 1: localhost ok=17 changed=0 skipped=4
docker.yml run 2: localhost ok=17 changed=0 skipped=4
```

Final verification:

- `ansible -m ping all` → both nodes `SUCCESS` / `"ping": "pong"`
- 8080, 8081, and 8082 all returned 200
- node headers were `X-Lab-Version: 1.0.2` and `X-Lab-Environment: lab`
- `ansible-managed-nginx` was running, attached to `ansible-lab-net`, `healthy`, with `unless-stopped`
- Stage 7 hardening remained active

### Ansible's limitations

Ansible is **not** a continuous monitoring system. It does not watch processes,
ports, files, or containers between runs. It is **not** systemd, and it is
**not** Kubernetes. There is no controller loop that notices a process dying or
a container stopping and automatically repairs it.

The reconciliation model demonstrated here is:

```text
drift/failure occurs
→ an operator or scheduler runs the playbook
→ Ansible compares declared desired state with observed actual state
→ Ansible changes only what is necessary
→ verification confirms recovery
```

Important consequences:

- Nginx was restored only because `site.yml` ran after it was killed. Without
  another invocation, it would have stayed down.
- The Docker container was restarted only because `docker.yml` ran. Docker's
  restart policy does not override a deliberate `docker stop`.
- Drift detection is playbook-driven; there is no alerting or background
  watcher.
- Handlers run only after their notifying task changes and after ordered
  validation. A failed play does not flush pending handlers.
- The invalid-config test exposed a real limitation: the role writes the
  rendered config to `sites-available` before running `nginx -t`. Validation
  prevented activation and reload, and the running Nginx kept serving the old
  configuration, but the invalid file remained on disk until the corrective
  run. A production design should validate the candidate before replacing the
  live file (for example, `validate: nginx -t -c %s` on the template task, or a
  staged file plus atomic move).
- Ansible does not provide automatic self-healing, high availability, or
  continuous enforcement. Those require a supervisor, a scheduler, a
  monitoring/alerting system, or an orchestrator — none of which were added in
  this stage.
- These tests are controlled lab exercises, not a production chaos-engineering
  framework.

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
- [x] Docker management with Ansible
- [x] Idempotency and failure testing
- [x] Idempotency evidence and full documentation
