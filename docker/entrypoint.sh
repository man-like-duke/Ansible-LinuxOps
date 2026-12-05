#!/bin/sh
set -eu

# The image ships without host keys, so every container gets unique ones.
ssh-keygen -A

# Fail loudly if no bootstrap key was injected at build time.
test -s /home/ansible/.ssh/authorized_keys

exec /usr/sbin/sshd -D -e
