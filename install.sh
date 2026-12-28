#!/bin/sh
#
# smartdisk - SMART reports for every drive in a Linux machine
# https://github.com/doug445/smartdisk
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# Install the smartdisk function for bash, zsh and fish, for you and for root's bash.
# Works on any Linux with one of the package managers below; nothing in it depends on
# the CPU, so x86_64 and aarch64 are the same.
#
#   sh install.sh               install or update (safe to run again)
#   sh install.sh --uninstall   remove it (keeps smartmontools, jq and bash)
set -eu

LIB_DIR=/usr/local/lib/smartdisk
LIB=$LIB_DIR/smartdisk.sh
MAN_DIR=/usr/local/share/man
MAN_PAGES='man8/smartdisk.8 man7/smartdisk-health.7'
BEGIN='# >>> smartdisk >>>'
END='# <<< smartdisk <<<'
SRC=$(cd "$(dirname "$0")" && pwd)

say()  { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

[ $# -le 1 ] || die "one option at most (try --help)"
mode=install
case ${1-} in
    '') ;;
    --uninstall) mode=uninstall ;;
    -h|--help) sed -n '/^# Install the smartdisk/,/^set /s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) die "unknown option $1 (try --help)" ;;
esac
[ "$(uname -s)" = Linux ] || die "this installer is for Linux only"

# Started with "sudo sh install.sh": go back to the real user, so their own files are
# edited as them. Root is then only used for the steps that need it.
if [ "$(id -u)" = 0 ]; then
    if [ -n "${SUDO_USER-}" ] && [ "$SUDO_USER" != root ]; then
        exec sudo -u "$SUDO_USER" -H sh "$SRC/install.sh" "$@"
    elif [ -n "${DOAS_USER-}" ] && [ "$DOAS_USER" != root ]; then
        exec doas -u "$DOAS_USER" env HOME="$(eval "echo ~$DOAS_USER")" DOAS_USER= sh "$SRC/install.sh" "$@"
    fi
    as_root=
elif command -v sudo >/dev/null 2>&1; then as_root=sudo
elif command -v doas >/dev/null 2>&1; then as_root=doas
else die "needs sudo or doas, or run it as root"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# --- packages ---------------------------------------------------------------

# smartctl often lives in sbin, which normal users don't have in PATH
PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin
has() { command -v "$1" >/dev/null 2>&1; }

install_packages() {
    pkgs=
    has smartctl || pkgs="$pkgs smartmontools"
    has jq       || pkgs="$pkgs jq"
    has bash     || pkgs="$pkgs bash"
    [ -n "$pkgs" ] || { say "packages: already installed"; return 0; }
    say "packages: installing$pkgs"

    if [ -e /etc/NIXOS ]; then
        die "on NixOS add these to environment.systemPackages, then run this again:$pkgs"
    elif [ -e /run/ostree-booted ] && has rpm-ostree; then
        die "this system has a read-only base. Run: sudo rpm-ostree install$pkgs, reboot, then run this again"
    elif has transactional-update; then
        die "this system has a read-only base. Run: sudo transactional-update pkg install$pkgs, reboot, then run this again"
    fi

    # shellcheck disable=SC2086  # $pkgs and $as_root are meant to split
    if has apt-get; then
        $as_root apt-get update || warn "apt-get update failed, trying with the package lists already here"
        # smartmontools recommends a mail server; skip that
        $as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $pkgs
    elif has dnf;          then $as_root dnf install -y $pkgs
    elif has yum;          then $as_root yum install -y $pkgs
    elif has pacman; then
        # No -y here: refreshing without a full upgrade can break Arch and Manjaro
        $as_root pacman -S --needed --noconfirm $pkgs || die "pacman failed. Do a full update (pacman -Syu), then run this again"
    elif has zypper;       then $as_root zypper --non-interactive install --no-recommends $pkgs
    elif has apk;          then $as_root apk add $pkgs
    elif has xbps-install; then $as_root xbps-install -Sy $pkgs
    elif has eopkg;        then $as_root eopkg install -y $pkgs
    elif has emerge; then
        gentoo=
        for p in $pkgs; do
            case $p in
                smartmontools) gentoo="$gentoo sys-apps/smartmontools" ;;
                jq)            gentoo="$gentoo app-misc/jq" ;;
                bash)          gentoo="$gentoo app-shells/bash" ;;
            esac
        done
        $as_root emerge --noreplace $gentoo
    else
        die "no supported package manager found. Install these yourself, then run this again:$pkgs"
    fi
}

check_versions() {
    for t in smartctl jq bash; do has "$t" || die "$t is still missing after installing packages"; done
    v=$(smartctl --version | sed -n '1s/^smartctl \([0-9]*\)\..*/\1/p')
    [ "${v:-0}" -ge 7 ] || die "smartctl 7.0 or newer is needed (for JSON output); this system has an older one"
    [ "$(echo 1.5 | jq round 2>/dev/null)" = 2 ] || die "jq 1.6 or newer is needed; this system has $(jq --version)"
}

# --- shell setup ------------------------------------------------------------

block() {
    cat <<EOF
$BEGIN
if [ -r $LIB ]; then . $LIB; fi
$END
EOF
}

# edit_rc FILE [root]: add our block to FILE, or take it out with --uninstall.
# Everything else in the file is left exactly as it was.
edit_rc() {
    f=$1; run=; [ "${2-}" = root ] && run=$as_root
    if $run test -e "$f"; then
        $run cat "$f" > "$tmp/old"
    else
        [ $mode = install ] || return 0
        : > "$tmp/old"
    fi
    if [ "$(grep -cxF "$BEGIN" "$tmp/old")" != "$(grep -cxF "$END" "$tmp/old")" ]; then
        warn "$f: the smartdisk markers don't match up, leaving the file alone"; return 0
    fi
    # Only sed and grep here: minimal systems may lack awk, cmp and diff
    sed "/^$BEGIN\$/,/^$END\$/d" "$tmp/old" > "$tmp/new"

    if [ $mode = install ]; then
        if grep -Eq '^[[:space:]]*(alias[[:space:]]+smartdisk=|smartdisk[[:space:]]*\(\)|function[[:space:]]+smartdisk)' "$tmp/new"; then
            say "$f: already defines its own smartdisk, left alone"; return 0
        fi
        if grep -qxF "$BEGIN" "$tmp/old"; then
            [ "$(sed "/^$BEGIN\$/,/^$END\$/!d" "$tmp/old")" = "$(block)" ] && { say "$f: already set up"; return 0; }
        fi
        # Don't glue our block onto a last line that has no newline
        if [ -n "$(tail -c 1 "$tmp/new")" ]; then echo >> "$tmp/new"; fi
        block >> "$tmp/new"
    elif ! grep -qxF "$BEGIN" "$tmp/old"; then
        return 0
    fi
    # One backup, from before the first change. tee keeps the owner, mode and any symlink.
    if $run test -s "$f" && ! $run test -e "$f.before-smartdisk"; then
        $run cp -p "$f" "$f.before-smartdisk"
    fi
    $run tee "$f" < "$tmp/new" >/dev/null
    say "$f: $([ $mode = install ] && echo 'added smartdisk' || echo 'removed smartdisk')"
}

edit_fish() {
    f=${XDG_CONFIG_HOME:-$HOME/.config}/fish/functions/smartdisk.fish
    if [ -e "$f" ] && ! grep -qF "$LIB" "$f"; then
        say "$f: not from this installer, left alone"; return 0
    fi
    if [ $mode = uninstall ]; then
        if [ -e "$f" ]; then rm -f "$f"; say "$f: removed"; fi
        return 0
    fi
    has fish || [ -d "${f%/functions/*}" ] || return 0
    mkdir -p "${f%/*}"
    cat > "$f" <<EOF
# Added by the smartdisk installer. The code is shared with bash and zsh.
function smartdisk --description 'SMART reports for every drive'
    command bash $LIB \$argv
end
EOF
    say "$f: added smartdisk"
}

if [ $mode = install ]; then
    [ -r "$SRC/smartdisk.sh" ] || die "smartdisk.sh must be next to install.sh"
    for p in $MAN_PAGES; do [ -r "$SRC/man/${p#*/}" ] || die "man/${p#*/} must be next to install.sh"; done
    install_packages
    check_versions
    # Owned by root, because root's .bashrc loads it
    $as_root mkdir -p "$LIB_DIR"
    $as_root cp "$SRC/smartdisk.sh" "$LIB"
    $as_root chown -R root:root "$LIB_DIR"
    $as_root chmod 755 "$LIB_DIR"
    $as_root chmod 644 "$LIB"
    say "$LIB: installed"
    for p in $MAN_PAGES; do
        $as_root sh -c "umask 022; mkdir -p '$MAN_DIR/${p%/*}'"
        $as_root cp "$SRC/man/${p#*/}" "$MAN_DIR/$p"
        $as_root chown root:root "$MAN_DIR/$p"
        $as_root chmod 644 "$MAN_DIR/$p"
        say "$MAN_DIR/$p: installed"
    done
fi

if [ "$(id -u)" != 0 ]; then
    case ${SHELL-} in */bash) uses_bash=1 ;; *) uses_bash= ;; esac
    if [ -e "$HOME/.bashrc" ] || [ -n "$uses_bash" ]; then edit_rc "$HOME/.bashrc"; fi
    if [ -e "${ZDOTDIR:-$HOME}/.zshrc" ]; then edit_rc "${ZDOTDIR:-$HOME}/.zshrc"; fi
    edit_fish
fi
edit_rc ~root/.bashrc root

if [ $mode = uninstall ]; then
    $as_root rm -f "$LIB"
    if [ -d "$LIB_DIR" ]; then $as_root rmdir "$LIB_DIR" 2>/dev/null || true; fi
    for p in $MAN_PAGES; do $as_root rm -f "$MAN_DIR/$p"; done
    say "Done. Open a new terminal to finish."
else
    say "Done. Open a new terminal, then try: smartdisk -p"
fi
