# syntax=docker/dockerfile:1
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# Minimal target: SSH server, Python (Ansible), sudo for privilege escalation.
# Nginx is deliberately NOT installed here - Ansible will deploy it later.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      iproute2 \
      openssh-server \
      procps \
      python3 \
      sudo \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /run/sshd \
 && useradd --create-home --shell /bin/bash --groups sudo ansible \
 && printf '%s\n' 'ansible ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ansible \
 && chmod 0440 /etc/sudoers.d/ansible \
 && rm -f /etc/ssh/ssh_host_*

# Key-only SSH, no root login. This is the image's baseline hardening;
# Ansible will layer the rest on top.
RUN printf '%s\n' \
      'Port 22' \
      'PermitRootLogin no' \
      'PasswordAuthentication no' \
      'KbdInteractiveAuthentication no' \
      'PubkeyAuthentication yes' \
      'UsePAM yes' \
      'X11Forwarding no' \
      'AllowUsers ansible' \
      > /etc/ssh/sshd_config.d/10-lab.conf

# Only the PUBLIC key is injected. The private key never leaves the control node.
ARG SSH_PUBKEY
RUN test -n "$SSH_PUBKEY" \
 && install -d -m 700 -o ansible -g ansible /home/ansible/.ssh \
 && printf '%s\n' "$SSH_PUBKEY" > /home/ansible/.ssh/authorized_keys \
 && chown ansible:ansible /home/ansible/.ssh/authorized_keys \
 && chmod 600 /home/ansible/.ssh/authorized_keys

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 755 /usr/local/bin/entrypoint.sh

EXPOSE 22
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
