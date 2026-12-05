# Ansible Linux Administration Lab

A hands-on Linux and Ansible lab built on Windows 11, WSL2, and Docker Desktop.
Two Ubuntu 24.04 containers are configured over SSH by Ansible, while a separate
Nginx workload is managed through the Docker API with `community.docker`. The
project covers inventory and variables, role-based playbooks, Jinja2 templates,
handlers, Linux and SSH hardening, idempotent convergence, and controlled
drift/failure recovery.

It is intentionally a local lab. It demonstrates practical configuration
management and two different Ansible management patterns; it is not a
production platform, a Kubernetes replacement, or a high-availability design.

## What This Project Demonstrates

- Linux administration on Ubuntu 24.04: packages, users, groups, directories,
  ownership, and file modes.
- SSH administration and hardening: key-only authentication, restricted users,
  sudo separation, validated sshd configuration, and enforced file permissions.
- Ansible inventory, `group_vars`, `host_vars`, playbooks, and reusable roles.
- Jinja2 templates for an Nginx virtual host and a rendered page.
- Handler-driven validation and reload, including safe handling of invalid
  Nginx configuration.
- Declarative Docker management through `community.docker`: network, pinned
  image, container, health checks, and low-privilege runtime settings.
- Idempotent configuration: repeated `site.yml` and `docker.yml` runs converge
  to `changed=0`.
- Controlled drift and failure testing across files, configuration, processes,
  containers, and Docker networks.
- Honest operational limits: no systemd, no continuous supervisor, no
  monitoring stack, and no automatic self-healing.

## Architecture

```text
Windows 11 Pro
│
├── Docker Desktop (WSL2 backend)
│   ├── linux-node-1        Ubuntu 24.04 · sshd PID 1 · nginx 1.24
│   │   ├── SSH  22 -> host 2221
│   │   └── HTTP 80 -> host 8081
│   ├── linux-node-2        Ubuntu 24.04 · sshd PID 1 · nginx 1.24
│   │   ├── SSH  22 -> host 2222
│   │   └── HTTP 80 -> host 8082
│   └── ansible-managed-nginx   nginx:1.31.10-alpine
│       └── HTTP 80 -> host 8080
│
└── WSL2 Ubuntu 26.04.1 LTS
    └── Ansible control node (ansible-core 2.20.1)
        ├── SSH (key-based) -> 127.0.0.1:2221 / 127.0.0.1:2222
        └── Docker API (unix:///var/run/docker.sock) -> Docker Desktop
```

There are two distinct management paths. They deliberately do not share an
inventory or a transport.

### SSH-managed Linux nodes

`linux-node-1` and `linux-node-2` are the `web` inventory group. They are real
SSH targets running `sshd` as PID 1. `playbooks/site.yml` connects with the
`ansible` user and a key, escalates with sudo, and applies three roles:

```text
base -> hardening -> nginx
```

Ansible manages their packages, users, sudo policy, directories, SSH
configuration, and Nginx deployment.

### Docker API-managed workload

`ansible-managed-nginx` is **not** an SSH target and is **not** in the `web`
inventory. It is a disposable workload whose network, image, and container are
declared in `playbooks/docker.yml`. That playbook targets `localhost` with
`connection: local` and talks to the Docker Engine over
`unix:///var/run/docker.sock`.

It has no SSH service, no users, no host-level hardening role, and no persistent
volume. It is managed as a Docker resource, not as a Linux node.

| Path | Target | Playbook | Transport | Managed state |
|---|---|---|---|---|
| SSH-managed Linux nodes | `linux-node-1`, `linux-node-2` | `playbooks/site.yml` | SSH | packages, users, sudo, directories, SSH hardening, Nginx |
| Docker API-managed workload | `ansible-managed-nginx` | `playbooks/docker.yml` | Docker Engine API | network, image, container |

| Host endpoint | Purpose |
|---|---|
| `127.0.0.1:2221` / `127.0.0.1:2222` | SSH to the two Linux nodes |
| `127.0.0.1:8081` / `127.0.0.1:8082` | Nginx pages on the two Linux nodes |
| `127.0.0.1:8080` | Docker API-managed Nginx workload |

The node Nginx configuration also exposes `/healthz`, which returns `ok`.

## Technology Stack

| Technology | Version or detail | Purpose |
|---|---|---|
| Windows 11 Pro | 8 GB local machine | Host operating system |
| Docker Desktop | Docker Engine 29.2.1, API 1.53 | Linux containers and Docker Engine |
| WSL2 Ubuntu | 26.04.1 LTS | Ansible control node |
| Ansible | `ansible-core` 2.20.1 | Configuration management |
| Ubuntu | 24.04 | Linux target nodes |
| OpenSSH | 9.6p1 on the targets | Remote administration |
| Nginx | 1.24.0 on the nodes; `nginx:1.31.10-alpine` workload | Web workload |
| Jinja2 | Bundled with Ansible | Configuration and page templating |
| `community.docker` | 5.0.4 | Docker API management |
| Python Docker SDK | 7.1.0 (`python3-docker`); `requests` 2.32.5 | Docker module dependency |
| Docker Compose | `compose.yaml` | Two-node target stack |
| Git | One focused commit per stage | Version control and history |

Versions are listed where they are useful for reproducing or reviewing the lab.
The project does not pin every transitive dependency in this document.

## Repository Structure

```text
ansible-linux-lab/
├── ansible.cfg                 # inventory/roles paths, SSH and pipelining settings
├── compose.yaml                # two-node Ubuntu target stack
├── .env.example                # public-key placeholder for local .env
├── docker/
│   ├── Dockerfile              # ubuntu:24.04 + openssh-server + python3 + sudo
│   └── entrypoint.sh           # generates host keys, runs sshd in the foreground
├── inventory/
│   ├── hosts.yml               # group `web`, connection variables
│   ├── group_vars/
│   │   └── web.yml             # environment-level app version
│   └── host_vars/
│       ├── linux-node-1.yml    # site name, accent, published port
│       └── linux-node-2.yml
├── playbooks/
│   ├── site.yml                # base -> hardening -> nginx over SSH
│   └── docker.yml              # Docker API workload, localhost only
├── roles/
│   ├── base/                   # packages, group, user, sudo, directories
│   ├── hardening/              # SSH, accounts, sudo, file permissions
│   ├── nginx/                  # install, templates, validation, reload, HTTP checks
│   └── docker_management/      # network, pinned image, container, health checks
├── scripts/
│   ├── audit-linux.sh          # read-only Linux baseline audit
│   └── verify-stage7.sh        # read-only hardening evidence
└── README.md
```

`.env` is a local, gitignored file created from `.env.example`. It holds only the
control node's **public** key. The private key stays in `~/.ssh/` on the control
node and is never committed.

## Stage History

| Stage | Focus | Outcome |
|---|---|---|
| 1 | Control node | WSL2 Ubuntu environment with Ansible installed |
| 2 | Linux target nodes | Docker-based Ubuntu 24.04 nodes with SSH |
| 3 | Inventory and connectivity | `web` inventory, key-based SSH, successful ping |
| 4 | Baseline configuration | Packages, group, user, sudo, directories, permissions |
| 5 | Nginx | Installation, Jinja2 templates, validation, handlers, HTTP checks |
| 6 | Roles | `base` and `nginx` extracted into reusable roles |
| 7 | Linux hardening | `hardening` role added; SSH, sudo, account, and file-permission hardening |
| 8 | Docker management | `community.docker` manages network, image, and container through the API |
| 9 | Idempotency and failure testing | Controlled drift/failure tests and recovery, final `changed=0` |
| 10 | Troubleshooting | **Deferred. Not implemented and not claimed complete.** |
| 11 | Documentation and portfolio | This README and repository presentation pass |

Stages 1–9 are complete and validated. Stage 10 is intentionally deferred; the
repository does not contain a Stage 10 exercise set or results.

## Key Technical Design Decisions

### Why Docker containers instead of VirtualBox VMs?

The lab is designed to run comfortably on a single 8 GB Windows laptop.
Lightweight Ubuntu containers start quickly, rebuild predictably, and still
provide realistic SSH and Linux administration targets. Each node is limited to
256 MB of memory and 0.50 CPU in `compose.yaml`.

Containers are not equivalent to full virtual machines. They share the host
kernel, do not run systemd, and cannot represent host-level controls such as
kernel tuning or a real boot process. Those gaps are documented rather than
hidden.

### Why WSL2?

WSL2 provides the Linux environment for the Ansible control node while keeping
the workflow integrated with Windows and Docker Desktop. The control node uses
the Docker Desktop socket for the Docker API path and reaches published
container ports through `127.0.0.1`.

This is a local development topology, not a production control plane.

### Why no systemd?

The target image starts `sshd -D` as PID 1, so there is no systemd, `systemctl`,
or `service` manager inside the containers. The roles handle services in a way
that is appropriate for the container:

- Nginx is started as a normal process with `nginx` when `pgrep` shows it is not
  running.
- Configuration is validated with `nginx -t`.
- Reloads use `nginx -s reload`.
- The SSH daemon is reloaded with `kill -HUP 1` after `sshd -t` succeeds.

The absence of systemd is a deliberate container constraint, not an oversight.

### Why no firewall, fail2ban, auditd, SELinux, or AppArmor?

These controls were intentionally excluded because they do not provide
meaningful or representative behavior in this unprivileged container lab:

| Control | Why it is excluded here |
|---|---|
| UFW / iptables / firewalld | Docker publishes ports at the host layer; container rules do not control host exposure and can conflict with Docker |
| fail2ban | Key-only authentication for a single account, no public internet exposure, and no systemd/journald for log-driven banning |
| auditd | No auditd/systemd; kernel audit is host-scoped |
| SELinux / AppArmor | Not enabled in these containers |
| Kernel `sysctl` hardening | The container shares the host kernel; many knobs are namespaced or read-only, and changes can affect the host |
| systemd hardening | No systemd in these containers |

These are not implemented and are not claimed. They belong on a real host, VM,
or managed platform with the appropriate control plane.

### Why separate SSH management from Docker API management?

The two paths demonstrate different Ansible integration patterns:

- SSH management configures the operating system of the Linux nodes.
- Docker API management configures Docker resources on the engine.

Keeping them separate avoids conflating a managed Linux host with a disposable
workload. `ansible-managed-nginx` is not an SSH node, and `linux-node-1` /
`linux-node-2` are not Docker API-managed workloads. The separation also makes
the security boundary clear: Docker API access is highly privileged, while SSH
access is restricted to the `ansible` user.

### Why roles, defaults, and vars?

Each role keeps its public knobs in `defaults/main.yml` and its internal
paths/constants in `vars/main.yml`. That prevents inventory data from
accidentally redirecting a role to the wrong file or relaxing a security mode.
`playbooks/site.yml` applies the roles in dependency order: accounts and
directories first, hardening second, application deployment last.

### Why a pinned image tag?

The Docker workload uses `nginx:1.31.10-alpine`, not `latest`. A mutable tag
makes a deployment less reproducible because the same playbook can silently
deploy different bytes. This lab pins a tag rather than a digest; a stricter
production policy would pin the digest as well.

## Security

### SSH and account controls

The `hardening` role manages an sshd drop-in rather than replacing
`/etc/ssh/sshd_config`. It validates the candidate with `sshd -t -f %s` before
installation, then asserts the effective configuration with `sshd -T`.

| Control | Implemented state | Evidence |
|---|---|---|
| SSH authentication | Public key required; password and keyboard-interactive disabled | `sshd -T` |
| Root login | Disabled | `sshd -T` |
| Allowed users | `AllowUsers ansible` | `sshd -T` |
| `MaxAuthTries` | `3` | `sshd -T` |
| `LoginGraceTime` | `30` seconds | `sshd -T` |
| Idle connections | `ClientAliveInterval 300`, `ClientAliveCountMax 2` | `sshd -T` |
| TCP forwarding | Disabled | `sshd -T` |
| Agent forwarding | Disabled | `sshd -T` |
| X11 forwarding | Disabled | `sshd -T` |
| Empty passwords | Disabled | `sshd -T` |
| Host-key file protection | SSH host private keys are root-owned, mode `0600` | `stat` |
| sshd configuration | Root-owned; drop-in mode `0644`; candidate validated before use | `sshd -t`, `stat` |
| Sudo | Explicit `NOPASSWD` rule for `ansible` in `/etc/sudoers.d/ansible` (mode `0440`) | `visudo -cf`, `sudo -n true` |
| Broad sudo group | `ansible` removed from `%sudo`; the validated drop-in is the single grant | `getent group sudo` |
| Lab user | `labuser` has no sudo access | `sudo -u labuser sudo -n true` fails |
| Unused base account | `ubuntu` removed from all supplementary groups, including `sudo` | `id ubuntu`, `getent group sudo` |
| Root password | Locked | `passwd -S root` |
| `/etc/sudoers.d` | Mode `0750 root:root` | `stat` |
| Account databases | `/etc/passwd` `0644`; `/etc/shadow` `0640`; `/etc/group` `0644`; `/etc/gshadow` `0640` | `stat` |
| Lab directories | `/opt/lab`, `/opt/lab/scripts`, `/opt/lab/data` owned by `labuser:labteam`, mode `0750` | `stat` |

### Nginx controls

- The vhost and page are rendered from Jinja2 templates.
- The vhost is validated with `nginx -t` before the reload handler runs.
- Static content is owned by `www-data:www-data`; the index is mode `0644`.
- The vhost is root-owned and mode `0644`.
- The default site is removed; only the lab site is enabled.
- An invalid candidate must fail validation before any reload. The Stage 9
  invalid-configuration test confirmed that the running Nginx kept its previous
  in-memory configuration.

One limitation remains: the role writes the rendered candidate to
`sites-available` before running `nginx -t`. Validation prevents activation and
reload, but an invalid file remains on disk until a corrective run. A production
implementation should validate the candidate before replacing the live file,
for example with a staged file plus atomic move or a `validate` expression on the
template task.

### Docker workload controls

| Control | Implemented state |
|---|---|
| Privileged mode | `false` |
| Host networking | No; uses `ansible-lab-net` |
| Docker socket mount | No |
| Host bind mounts | None |
| Published port | Only `8080:80/tcp` |
| Capabilities | Drop `ALL`; add only `CHOWN`, `KILL`, `NET_BIND_SERVICE`, `SETGID`, `SETUID` |
| Privilege escalation | `no-new-privileges:true` |
| Health check | Local HTTP request inside the container |
| Ownership labels | `com.ansible.managed`, `com.ansible.role`, `com.ansible.stage`, `com.ansible.workload` |

The official `nginx:alpine` image is not fully rootless. The master process runs
as root inside the container so it can bind port 80 and drop its workers; worker
processes run as UID 101 (`nginx`). A fully rootless design would require a
different image, a custom configuration, and an unprivileged listening port.

### Important security limitations

- **Docker Engine API access is root-equivalent.** Anyone who can reach the
  Docker socket can create privileged containers, mount host paths, or
  otherwise affect the host. Membership in the `docker` group is effectively
  root-equivalent. The socket is not exposed over the network by this lab.
- **Host-key verification is disabled.** `ansible.cfg` sets
  `host_key_checking = False` because the target containers are disposable and
  regenerate host keys when they are rebuilt. A production inventory would
  manage `known_hosts` and keep strict host-key checking enabled.
- **HTTP is not secured with TLS.** The lab serves plain HTTP on localhost.
- **No secrets management system is used.** The repository's only local
  secret-adjacent file is `.env`, which is gitignored and contains a public key,
  not a private key.
- **The workload is not hardened like a host.** The container controls above are
  Docker-level controls; the workload does not receive the Stage 7 SSH or
  account hardening because it is not an SSH-managed Linux node.

## Idempotency

The principle is straightforward:

> Running configuration management repeatedly should converge the system to the
> same desired state without producing unnecessary changes.

Measured results from this lab:

| Playbook | Stable result | Notes |
|---|---|---|
| `site.yml` | `linux-node-1` and `linux-node-2`: `ok=43 changed=0 skipped=1` | Two consecutive runs after convergence |
| `docker.yml` | `localhost`: `ok=17 changed=0 skipped=4` | Two consecutive runs after convergence |
| `docker.yml` first run after teardown | `localhost`: `ok=18 changed=3 skipped=4` | Network, image pull, and container creation |
| Stage 8 capability tightening | `changed=1` once, then `changed=0` | Container recreated once to apply the new runtime settings |
| Stage 9 final convergence | `site.yml` twice and `docker.yml` twice, all `changed=0` | After all seven failure/drift tests |

The skipped task in `site.yml` is the guarded Nginx start: Nginx is already
running. The Docker playbook's skipped tasks are cleanup tasks that only apply
when `docker_management_state=absent`.

No `changed_when: false` is used to hide real Docker changes. Only read-only
inspection and verification tasks are marked unchanged.

One practical nuance: `base : Refresh the apt cache` uses
`cache_valid_time: 3600`. A run made after the one-hour cache window can report
`changed=1` per node even when packages and configuration are already
converged; the immediately following run returns to `changed=0`. The Stage 9
records were taken on immediate repeat runs.

Idempotency is demonstrated for these playbooks and these tasks. It is not a
claim that every possible external change is detected or that every future task
will be idempotent.

## Failure and Drift Testing

Stage 9 was a controlled test campaign, not a new deployment. No new roles,
workloads, networks, or infrastructure were added. Every injection was
reversible, and the repository finishes in the declared desired state.

| Test | Fault introduced | Detection and reconciliation | Result |
|---|---|---|---|
| Linux file permission drift | `/var/www/lab/index.html` mode `0644 → 0666` on `linux-node-1` | `nginx : Deploy the custom index page` restored the mode | `linux-node-1 changed=1`, `linux-node-2 changed=0`; 8081 returned 200; next run `changed=0` |
| Nginx configuration drift | Valid `X-Lab-Version` header changed to `stage9-drift`, then Nginx reloaded | `nginx : Deploy the site configuration` restored the template; handlers validated and reloaded | `changed=2` on node-1; original checksum restored; headers `1.0.2` / `lab`; 8081 returned 200; next run `changed=0` |
| Nginx process termination | `pkill -TERM -x nginx` on `linux-node-2`; no listener and 8082 returned `000` | `nginx : Start Nginx if it is not running` started Nginx | `changed=1`; 3 processes; 8082 returned 200; next run `changed=0` |
| Docker container stopped | `docker stop ansible-managed-nginx`; 8080 returned `000` | `docker_management : Reconcile the managed Nginx container` started the existing container; health handler waited for `healthy` | `changed=1`; same container ID; healthy; 8080 returned 200; next run `changed=0` |
| Docker network drift | Container disconnected from `ansible-lab-net`; `Networks={}` and 8080 returned `000` | The same reconcile task reattached the container in place | `changed=1`; same container ID; network attached; 8080 returned 200; next run `changed=0` |
| Missing managed file | `/var/www/lab/index.html` deleted on `linux-node-2`; 8082 returned 403 | `nginx : Deploy the custom index page` recreated the template output | `changed=1`; original hash and mode restored; 8082 returned 200; next run `changed=0` |
| Invalid Nginx configuration | Temporary extra-var rendered `bogus_directive` into `lab.conf` | `nginx : Validate the assembled Nginx configuration` failed; no handler ran | `failed=1`, `changed=2` on the failed run; running Nginx kept serving the old configuration; correction run `changed=3`; final run `changed=0`; 8081 returned 200 |

### Invalid configuration details

The invalid value was supplied only as temporary extra-vars and was not
committed. The temporary file contained:

```yaml
---
lab_app_version: '1.0.2"; bogus_directive on; #'
```

The test was run with:

```bash
ansible-playbook playbooks/site.yml \
  --limit linux-node-1 \
  -e @/tmp/stage9-invalid-vars.yml
```

The rendered line became:

```text
add_header X-Lab-Version "1.0.2"; bogus_directive on; #" always;
```

`nginx -t` rejected it with `unknown directive "bogus_directive"` at
`lab.conf:14`. Because validation runs before `meta: flush_handlers`, the reload
handler did not run. The running Nginx master kept its old in-memory
configuration and continued serving 200 with the original headers.

A corrective run without the invalid extra-var restored the template output,
validated it, reloaded Nginx, and converged at `changed=0`. The temporary
extra-vars file is not part of the repository; a reader can recreate it from the
YAML above to repeat the test.

### What this testing does and does not prove

The tests prove that the declared tasks detect and reconcile the specific drift
scenarios listed above when the playbook is invoked. They do **not** prove
continuous monitoring, automatic self-healing, high availability, or
orchestration. Ansible only compares desired and actual state when it runs.

## Limitations

This section is intentionally explicit. The lab is useful precisely because its
boundaries are clear.

- **Local Docker Desktop environment.** The lab runs on one Windows machine and
  one Docker engine. It is not a multi-host or cloud deployment.
- **Only two Linux target containers.** The `web` inventory contains
  `linux-node-1` and `linux-node-2`; there is no fleet, autoscaling, or
  scheduling layer.
- **No production high availability.** There is no load balancer, failover,
  clustering, or replicated control plane.
- **No Kubernetes.** Docker resources are managed through the Docker API, not a
  container orchestrator.
- **No cloud deployment.** There are no cloud resources, Terraform, or remote
  infrastructure providers.
- **No continuous monitoring.** There is no Prometheus, Grafana, Loki, alerting,
  or metrics stack.
- **No background self-healing.** Ansible only reconciles state when a playbook
  is executed. Docker's `unless-stopped` policy does not override a deliberate
  `docker stop`.
- **Containers are not full VMs.** They share the host kernel and do not run
  systemd. Kernel, firewall, audit, and MAC controls are intentionally excluded.
- **Docker Engine API access is highly privileged.** The socket is effectively
  root-equivalent and is not safe to expose to untrusted users.
- **No persistent application data.** The Docker workload has no volume and
  serves the upstream Nginx page; the node Nginx page is rendered static
  content.
- **No production TLS.** All lab endpoints use plain HTTP on localhost.
- **Nginx image and configuration limits.** The Docker workload uses the
  upstream image with its default page and no custom vhost. The node Nginx
  version is the Ubuntu 24.04 package (`1.24.0`).
- **Tag pinning is not digest pinning.** The workload pins
  `nginx:1.31.10-alpine`; a publisher could still republish that tag.
- **Host-key checking is disabled** for the disposable nodes, as described in
  the security section.
- **Check mode is not a clean verification gate.** The hardening role asserts on
  live `sshd -T` output and the Docker verification asserts on registered HTTP
  results. In check mode those read-only tasks are skipped, so the assertions
  fail even when the live system is correct. A normal playbook run is the
  supported verification path.
- **Stage 10 troubleshooting is deferred.** No Stage 10 exercises, results, or
  claims are included.
- **Stage 9 is controlled lab testing**, not a production chaos-engineering
  framework.

## How to Run

### Prerequisites

- Windows 11 with WSL2 and Docker Desktop, with WSL integration enabled for the
  Ubuntu distribution.
- The project checked out inside the WSL Ubuntu filesystem.
- Ansible installed in WSL.
- An SSH key pair for the `ansible` user.
- Python Docker SDK and the `community.docker` collection for the Docker API
  workload.

### Quick start

```bash
# 1. Start Docker Desktop, then open the WSL2 Ubuntu shell.
cd ~/projects/ansible-linux-lab

# 2. Create a lab key once. The private key stays on the control node.
ssh-keygen -t ed25519 -C ansible-linux-lab -f ~/.ssh/lab_ed25519

# 3. Create the local .env and paste the PUBLIC key.
cp .env.example .env
$EDITOR .env        # SSH_PUBKEY=ssh-ed25519 AAAA... ansible-linux-lab

# 4. Build and start the two Linux nodes.
docker compose up -d --build

# 5. Install the Docker module prerequisites if they are missing.
sudo apt-get install -y python3-docker
ansible-galaxy collection install community.docker

# 6. Confirm inventory and SSH connectivity.
ansible all -m ping

# 7. Configure both Linux nodes over SSH.
ansible-playbook playbooks/site.yml

# 8. Manage the separate Docker workload through the Docker API.
ansible-playbook playbooks/docker.yml

# 9. Verify the three HTTP endpoints.
curl -s -o /dev/null -w '8081 -> %{http_code}\n' http://127.0.0.1:8081/
curl -s -o /dev/null -w '8082 -> %{http_code}\n' http://127.0.0.1:8082/
curl -s -o /dev/null -w '8080 -> %{http_code}\n' http://127.0.0.1:8080/
docker ps
```

The inventory expects the key at `~/.ssh/lab_ed25519`. If you use a different
key path, update `inventory/hosts.yml`. The `.env` file must contain only the
public key line; never put the private key in it.

### Optional Docker workload cleanup

```bash
ansible-playbook playbooks/docker.yml -e docker_management_state=absent
```

This removes the managed container, the `ansible-lab-net` network, and the
pinned image by default. It never targets `linux-node-1` or `linux-node-2`.

## Verification

### Connectivity and convergence

```bash
ansible all -m ping
ansible-playbook playbooks/site.yml
ansible-playbook playbooks/docker.yml
```

Expected:

- Both hosts return `SUCCESS` with `"ping": "pong"`.
- A converged `site.yml` run reports `changed=0` for both nodes on an immediate
  repeat. The one-hour apt cache refresh can produce `changed=1` after the cache
  window expires.
- A converged `docker.yml` run reports `changed=0` for `localhost`.

### HTTP and headers

```bash
for port in 8080 8081 8082; do
  curl -s -o /dev/null -w "$port -> %{http_code}\n" "http://127.0.0.1:$port/"
done

curl -s http://127.0.0.1:8081/healthz
curl -sI http://127.0.0.1:8081/ | grep -Ei '^(HTTP/|X-Lab-)'
curl -sI http://127.0.0.1:8082/ | grep -Ei '^(HTTP/|X-Lab-)'
```

Expected: all three endpoints return `200`; `/healthz` returns `ok`; the node
headers include `X-Lab-Version: 1.0.2` and `X-Lab-Environment: lab`.

### Docker workload

```bash
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
docker inspect ansible-managed-nginx \
  --format 'status={{.State.Status}} health={{.State.Health.Status}} restart={{.HostConfig.RestartPolicy.Name}}'
```

Expected: `ansible-managed-nginx` is running and `healthy`, with restart policy
`unless-stopped`; `linux-node-1` and `linux-node-2` are still running.

### Hardening evidence

```bash
ansible web -b -m ansible.builtin.script -a scripts/verify-stage7.sh
```

This is read-only and reports the effective SSH policy, sensitive file modes,
account posture, sudo capability, listening sockets, and Nginx status.

### Check-mode caveat

`ansible-playbook playbooks/site.yml --check` and
`ansible-playbook playbooks/docker.yml --check` are safe read-only operations,
but they are not clean pass/fail gates for this lab. In check mode, the
read-only `command` tasks used for hardening assertions and the HTTP `uri`
verification tasks are skipped, so later assertions lack their registered
results. Use a normal playbook run for verification; it is idempotent when the
system is already converged.

## Interview Talking Points

1. **Why WSL2 plus Docker containers?** WSL2 gives a real Linux shell for
   Ansible while Docker keeps the two targets lightweight and reproducible on a
   single Windows laptop. The trade-off is that containers are not full VMs.
2. **How does Ansible connect to the targets?** It uses the `web` inventory,
   key-based SSH as `ansible`, ports `2221` and `2222`, and sudo for privilege
   escalation. No agent is installed on the targets.
3. **Why are SSH and Docker API management separate?** They manage different
   things: the Linux operating system versus Docker resources. Keeping them
   separate avoids treating a disposable workload as an SSH-managed host and
   makes the security boundary explicit.
4. **How do roles improve organization?** `base`, `hardening`, `nginx`, and
   `docker_management` each own a focused responsibility. Defaults expose safe
   knobs; vars protect internal paths and constants; the playbook fixes the
   order.
5. **How do Jinja2 templates and handlers work here?** The Nginx vhost and page
   are rendered from inventory data. Configuration changes notify handlers that
   validate the assembled configuration before reloading Nginx.
6. **How was SSH hardened?** A validated drop-in disables root and password
   login, requires public keys, restricts `AllowUsers`, reduces `MaxAuthTries`,
   tightens `LoginGraceTime` and idle settings, disables forwarding, and is
   checked with `sshd -T`. Sudo is separated from the broad `%sudo` group.
7. **Why were firewall, fail2ban, auditd, SELinux, and AppArmor excluded?**
   They are host-level or systemd-dependent controls that do not behave
   representatively in these unprivileged containers. They are documented as
   excluded rather than pretended.
8. **How was idempotency tested?** Repeated `site.yml` and `docker.yml` runs were
   required to reach `changed=0`. Drift was then introduced and reconciled, and
   the playbooks returned to `changed=0`.
9. **How were failures introduced and recovered?** Controlled changes covered
   file modes, valid Nginx configuration drift, process termination, a stopped
   container, a detached Docker network, a deleted managed file, and an invalid
   Nginx configuration. Each had a precondition, observation, reconciliation,
   and postcondition.
10. **Why is Ansible not a continuous process supervisor?** It has no background
    loop. It reconciles only when invoked. Nginx and the Docker container stayed
    down until the relevant playbook ran again.
11. **What are the biggest limitations?** One local Docker engine, two target
    containers, no HA, no monitoring, no TLS, no persistence, and a
    root-equivalent Docker socket.
12. **What would change in production or cloud?** Managed hosts or VMs, strict
    `known_hosts`, a secrets manager, TLS, monitoring and alerting, image digest
    pinning, backups, network policy, and a real scheduler or orchestrator where
    appropriate.

## Current Status

- Stages 1–9: complete and validated.
- Stage 10: deferred and not implemented.
- Stage 11: documentation and portfolio presentation pass.
- The working lab ends in the declared desired state: both SSH-managed nodes are
  healthy, the Docker workload is healthy, and the three HTTP endpoints return
  `200`.
