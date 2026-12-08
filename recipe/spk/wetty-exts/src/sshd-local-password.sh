# WeTTY Extensions: let DSM's sshd offer password authentication to connections from this NAS itself (127.0.0.1 and ::1) only.
# Why: the password-less sign-in types the proof of your DSM session at the password prompt of the SSH client, so sshd has to
# offer password authentication to that local connection. If you switched password login off in sshd (a good habit),
# add this and the rest of the world still cannot use a password: only a program on the NAS itself can, and the "password"
# it can use is only good as the proof of a DSM session that is signed in and has a WeTTY window open right now.
#
#   sshd-local-password.sh on       add the block below at the end of the sshd configuration, check it, reload sshd
#   sshd-local-password.sh off      take it out again
#   sshd-local-password.sh status   0 when the block is there
#
# The block (between two marker lines, nothing outside them is touched):
#   Match Address 127.0.0.1,::1
#       PasswordAuthentication yes
# It is appended at the end because a Match block holds everything after it, up to the next Match. The new file is checked
# with "sshd -t" before it replaces the old one, the old one is kept next to it as sshd_config.wetty-exts.bak, and sshd is
# only reloaded (running sessions, yours included, stay connected). DSM rewrites sshd_config when you change the SSH settings
# in Control Panel, and that removes the block: run "on" again afterwards.
# Run as root, from the root-owned copy: sudo /usr/local/lib/wetty-exts/sshd-local-password.sh on

CONF="${SSHD_CONFIG:-/etc/ssh/sshd_config}"
SSHD="${SSHD_BIN:-/usr/bin/sshd}"
PIDFILE="${SSHD_PIDFILE:-/run/sshd.pid}"
BEGIN="# BEGIN WeTTY Extensions: password authentication for this NAS only"
END="# END WeTTY Extensions"
IS_ROOT=0; [ "$(id -u)" = 0 ] && IS_ROOT=1
[ "${IS_ROOT}" = 1 ] || [ -n "${WETTY_SEAMLESS_TEST}" ] || { echo "must run as root" >&2; exit 1; }

present() { grep -qxF "${BEGIN}" "${CONF}" 2>/dev/null; }

without_block() { # the configuration with our block (if any) taken out
    awk -v b="${BEGIN}" -v e="${END}" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }' "${CONF}"
}

apply() { # $1 = the new file; check it, keep the old one, replace, reload
    "${SSHD}" -t -f "$1" 2>/dev/null || { echo "sshd does not accept the new configuration, nothing was changed" >&2; rm -f "$1"; return 1; }
    cp -p "${CONF}" "${CONF}.wetty-exts.bak" || { rm -f "$1"; return 1; }
    chmod --reference="${CONF}" "$1" 2>/dev/null; [ "${IS_ROOT}" = 1 ] && chown root:root "$1"
    mv "$1" "${CONF}" || return 1
    pid="$(cat "${PIDFILE}" 2>/dev/null)"
    if [ -n "${pid}" ] && kill -0 "${pid}" 2>/dev/null; then kill -HUP "${pid}"; echo "sshd reloaded"; else echo "sshd is not running: it will use the change when it starts"; fi
}

case "$1" in
on)
    present && { echo "already in place"; exit 0; }
    tmp="${CONF}.wetty-exts.$$"
    { cat "${CONF}"; [ -z "$(tail -c1 "${CONF}")" ] || echo; printf '%s\n' "${BEGIN}" "Match Address 127.0.0.1,::1" "    PasswordAuthentication yes" "${END}"; } > "${tmp}" || { rm -f "${tmp}"; exit 1; }
    apply "${tmp}" || exit 1
    echo "password authentication is now offered to connections from this NAS itself only"
    ;;
off)
    present || { echo "not in place"; exit 0; }
    tmp="${CONF}.wetty-exts.$$"
    without_block > "${tmp}" || { rm -f "${tmp}"; exit 1; }
    apply "${tmp}" || exit 1
    echo "removed"
    ;;
status)
    present && { echo "in place"; exit 0; }
    echo "not in place"; exit 3
    ;;
*)
    echo "usage: $0 on|off|status" >&2; exit 2
    ;;
esac
