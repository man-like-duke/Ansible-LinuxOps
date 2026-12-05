# Ansible Linux Lab

A hands-on Linux administration and Ansible lab that runs on **WSL2 + Docker**,
with no virtual machines. Built to practise real infrastructure workflows on an
8 GB laptop.

## Architecture

```
Windows 11
├── Docker Desktop (WSL2 backend)
│   ├── linux-node-1   Ubuntu 24.04 + sshd + python3   :2221 -> 22
│   └── linux-node-2   Ubuntu 24.04 + sshd + python3   :2222 -> 22
│
└── WSL2 Ubuntu 26.04  (Ansible control node)
    └── SSH (key-based) -> 127.0.0.1:2221 / 127.0.0.1:2222
```

Ansible is agentless: the control node connects over SSH and runs Python modules
on the targets. The containers are managed nodes, not VMs.

## Layout

```
.
├── ansible.cfg          # inventory/roles paths, SSH behaviour
├── compose.yaml         # two target nodes, 256 MB / 0.5 CPU each
├── docker/
│   ├── Dockerfile       # ubuntu:24.04 + openssh-server + python3 + sudo
│   └── entrypoint.sh    # generates unique host keys, runs sshd in foreground
├── inventory/hosts.yml  # group `web`, connection variables
└── .env                 # local public key (gitignored)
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

## Status

- [x] WSL2 control node with Ansible
- [x] Two Docker-managed Linux nodes over SSH
- [x] Inventory and Ansible connectivity
- [x] Baseline playbook and variables
- [ ] Handlers and templates
- [ ] Roles
- [ ] User and permission management
- [ ] Nginx deployment
- [ ] Linux hardening
- [ ] Docker management with Ansible
- [ ] Idempotency evidence and full documentation
