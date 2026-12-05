#!/usr/bin/env bash
# Post-hardening verification for the Ansible lab nodes.
# Read-only: every check inspects state or exercises a permission path.
set -u

section() { printf '\n===== %s =====\n' "$1"; }

section "Effective SSH policy"
sshd -T | grep -E '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|permitemptypasswords|allowusers|maxauthtries|logingracetime|clientaliveinterval|clientalivecountmax|allowtcpforwarding|allowagentforwarding|x11forwarding|authenticationmethods|usepam) '

section "Sensitive file permissions"
stat -c '%A %a %U:%G %n' \
  /etc/ssh/sshd_config \
  /etc/ssh/sshd_config.d \
  /etc/ssh/sshd_config.d/10-lab.conf \
  /etc/ssh/ssh_host_*_key \
  /etc/sudoers \
  /etc/sudoers.d \
  /etc/sudoers.d/ansible \
  /etc/passwd /etc/shadow /etc/group /etc/gshadow

section "Account posture"
id ansible
id labuser
id ubuntu 2>/dev/null || echo "ubuntu: not present"
getent group sudo
passwd -S root
passwd -S ansible
passwd -S labuser

section "Sudo capability"
visudo -cf /etc/sudoers
visudo -cf /etc/sudoers.d/ansible
if sudo -u ansible sudo -n true 2>/dev/null; then
  echo "ansible: passwordless sudo OK"
else
  echo "ansible: passwordless sudo FAILED"
fi
if sudo -u labuser sudo -n true 2>/dev/null; then
  echo "labuser: UNEXPECTED sudo access"
else
  echo "labuser: sudo denied"
fi

section "Listening sockets"
ss -lntup

section "Nginx"
nginx -v 2>&1
nginx -t 2>&1
printf 'nginx processes: %s\n' "$(pgrep -c nginx)"

section "Project files and ownership"
ls -ld /opt/lab /opt/lab/scripts /opt/lab/data
