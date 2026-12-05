#!/usr/bin/env bash
# Read-only baseline audit for the Ansible lab nodes.
# This script changes nothing; it only reads configuration and runtime state.
set -u

section() { printf '\n===== %s =====\n' "$1"; }

section "OS and PID 1"
. /etc/os-release
printf 'PRETTY_NAME=%s\n' "$PRETTY_NAME"
ps -p 1 -o pid,user,comm,args=

section "Users and groups"
getent passwd | awk -F: '$3 >= 1000 { printf "%s uid=%s gid=%s home=%s shell=%s\n", $1, $3, $4, $6, $7 }'
getent group sudo
getent group labteam
id ansible
id labuser
passwd -S root
passwd -S ansible
passwd -S labuser

section "Sudo configuration"
ls -ld /etc/sudoers /etc/sudoers.d
ls -l /etc/sudoers.d
printf '%s\n' '--- /etc/sudoers.d/ansible ---'
cat /etc/sudoers.d/ansible
visudo -cf /etc/sudoers
printf '%s\n' '--- sudo -l -U ansible ---'
sudo -l -U ansible
printf '%s\n' '--- sudo -l -U labuser ---'
sudo -l -U labuser

section "SSH effective configuration"
sshd -t && echo 'sshd -t: OK'
sshd -T | grep -E '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|permitemptypasswords|allowusers|x11forwarding|maxauthtries|logingracetime|clientaliveinterval|clientalivecountmax|allowagentforwarding|allowtcpforwarding|authenticationmethods|usepam) '

section "SSH files"
ls -l /etc/ssh/sshd_config /etc/ssh/sshd_config.d/
printf '%s\n' '--- drop-ins ---'
for f in /etc/ssh/sshd_config.d/*.conf; do
  echo "## $f"
  cat "$f"
done
grep -n '^Include' /etc/ssh/sshd_config
stat -c '%A %a %U:%G %n' /etc/ssh/sshd_config /etc/ssh/sshd_config.d /etc/ssh/sshd_config.d/*.conf
ls -l /etc/ssh/ssh_host_*_key

section "Account database permissions"
stat -c '%A %a %U:%G %n' /etc/passwd /etc/shadow /etc/group /etc/gshadow

section "Listening sockets"
ss -lntup

section "Processes"
ps -eo pid,ppid,user,comm,args --sort=pid

section "Package surface"
echo "manually marked: $(apt-mark showmanual | wc -l)"
apt-mark showmanual | sort
echo "total installed: $(dpkg-query -W -f='${binary:Package}\n' | wc -l)"
echo "project-installed candidates:"
for p in curl htop tree vim nginx openssh-server python3 sudo iproute2 procps ca-certificates; do
  if dpkg -s "$p" >/dev/null 2>&1; then
    echo "  $p: installed"
  else
    echo "  $p: absent"
  fi
done

section "Nginx"
nginx -v 2>&1
nginx -t 2>&1
ls -l /etc/nginx/sites-enabled

section "Lab directories"
ls -ld /opt/lab /opt/lab/scripts /opt/lab/data
