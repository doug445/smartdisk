#!/bin/sh
# Full installer test. Run as root in a throwaway container with the repo at /src:
#   podman run --rm --security-opt label=disable -v "$PWD:/src:ro" debian:12 sh /src/tests/in-container.sh
set -eu
[ -e /run/.containerenv ] || [ -e /.dockerenv ] || { echo "only run this in a container"; exit 1; }
step() { echo "=== $*"; }

# shellcheck disable=SC1091
step "prepare $(. /etc/os-release; echo "$PRETTY_NAME") on $(uname -m)"
{
    if command -v apt-get;        then apt-get update && apt-get install -y sudo zsh fish
    elif command -v dnf;          then dnf install -y sudo zsh fish
    elif command -v pacman;       then pacman -Syu --noconfirm sudo zsh fish
    elif command -v zypper;       then zypper -n install sudo zsh fish
    elif command -v apk;          then apk add sudo zsh fish
    elif command -v xbps-install; then xbps-install -Syu xbps && xbps-install -Sy sudo zsh fish-shell
    fi
} > /tmp/prep.log 2>&1 || { tail -20 /tmp/prep.log; exit 1; }
useradd -m tester 2>/dev/null || adduser -D tester
echo 'tester ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/tester
printf '# my bashrc\nexport KEEP=1\n' > /home/tester/.bashrc
printf '# my zshrc\n' > /home/tester/.zshrc
chown tester /home/tester/.bashrc /home/tester/.zshrc
[ -e /root/.bashrc ] || : > /root/.bashrc
cp /home/tester/.bashrc /tmp/user.orig; cp /root/.bashrc /tmp/root.orig
as_user() { sudo -u tester -H env SHELL=/bin/bash "$@"; }

same() { [ "$(cksum < "$1")" = "$(cksum < "$2")" ] || { echo "FAIL: $1 differs from $2"; exit 1; }; }

step "install as a normal user"
as_user sh /src/install.sh > /tmp/install.log 2>&1 || { tail -30 /tmp/install.log; exit 1; }
grep -E '^(/|packages|Done|warning)' /tmp/install.log

step "function loads in every shell"
as_user bash -ic 'type smartdisk; smartdisk --help' 2>/dev/null | grep -q '^Usage: smartdisk'
as_user zsh -ic 'smartdisk --help' | grep -q '^Usage: smartdisk'
as_user fish -c 'smartdisk --help' | grep -q '^Usage: smartdisk'
HOME=/root bash -ic 'smartdisk --help' 2>/dev/null | grep -q '^Usage: smartdisk'
[ "$(stat -c '%U %a' /usr/local/lib/smartdisk/smartdisk.sh)" = "root 644" ]
[ "$(stat -c %U /home/tester/.bashrc)" = tester ]

step "real smartctl and jq run"
as_user bash -ic 'smartdisk -l' > /tmp/list.log 2>&1 || true
grep -E 'DRIVE|No SMART data|no drives' /tmp/list.log

step "second run, through sudo, changes nothing"
sum() { cat /home/tester/.bashrc /home/tester/.zshrc /root/.bashrc /home/tester/.config/fish/functions/smartdisk.fish | cksum; }
before=$(sum)
as_user sudo sh /src/install.sh | grep -c 'already set up' | grep -qx 3
[ "$before" = "$(sum)" ]

step "test suite"
bash /src/tests/test.sh

step "uninstall restores the files"
as_user sh /src/install.sh --uninstall
same /home/tester/.bashrc /tmp/user.orig
same /root/.bashrc /tmp/root.orig
[ ! -e /usr/local/lib/smartdisk ]
[ ! -e /home/tester/.config/fish/functions/smartdisk.fish ]

step "someone else's smartdisk is left alone"
echo "alias smartdisk='echo mine'" >> /home/tester/.bashrc
cp /home/tester/.bashrc /tmp/alias.orig
as_user sh /src/install.sh | grep -q 'already defines its own'
same /home/tester/.bashrc /tmp/alias.orig
echo "ALL OK"
