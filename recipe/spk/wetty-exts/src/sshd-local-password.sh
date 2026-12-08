# WeTTY Extensions: let sshd offer password authentication to connections from this NAS itself (127.0.0.1 and ::1) only.
# Why: the password-less sign-in types the proof of your DSM session at the password prompt of the SSH client, so sshd has to
# offer password authentication to that local connection. If you switched password login off in sshd (a good habit, and the
# default of the SynoCommunity OpenSSH package), add this and the rest of the world still cannot use a password: only a program
# on the NAS itself can, and the "password" it can use is only good as the proof of a DSM session that is signed in and has a
# WeTTY window open right now.
#
#   sshd-local-password.sh on [dsm|openssh]       add the block below at the end of the sshd configuration, check it, reload sshd
#   sshd-local-password.sh off [dsm|openssh]      take it out again
#   sshd-local-password.sh status [dsm|openssh]   0 when the block is there (in every sshd looked at)
# Without a name it looks at every sshd that is there: DSM's (/etc/ssh/sshd_config) and the OpenSSH package's
# (/var/packages/openssh/var/etc/sshd_config, once that sshd has been started for the first time).
#
# The block (between two marker lines, nothing outside them is touched):
#   Match Address 127.0.0.1,::1
#       PasswordAuthentication yes
# It is appended at the end because a Match block holds everything after it, up to the next Match. The new file is checked
# with that sshd's own "sshd -t" before it replaces the old one, the old one is kept next to it as <file>.wetty-exts.bak, and
# sshd is only reloaded (running sessions, yours included, stay connected). The owner and mode of the file are kept.
# DSM changes its sshd_config in place when you save the SSH settings in Control Panel (it adds or edits single lines), so the
# block stays; a DSM update that puts back the default file would remove it: run "on" again.
# Run as root, from the root-owned copy: sudo /usr/local/lib/wetty-exts/sshd-local-password.sh on

BEGIN="# BEGIN WeTTY Extensions: password authentication for this NAS only"
END="# END WeTTY Extensions"
IS_ROOT=0; [ "$(id -u)" = 0 ] && IS_ROOT=1
[ "${IS_ROOT}" = 1 ] || [ -n "${WETTY_SEAMLESS_TEST}" ] || { echo "must run as root" >&2; exit 1; }

OPENSSH_VAR="${OPENSSH_VAR:-/var/packages/openssh/var}"
# a "target" is one sshd: name, configuration file, its sshd binary (for -t), its pid file (for the reload)
set_target() {
    case "$1" in
    dsm)
        CONF="${SSHD_CONFIG:-/etc/ssh/sshd_config}"; SSHD="${SSHD_BIN:-/usr/bin/sshd}"; PIDFILE="${SSHD_PIDFILE:-/run/sshd.pid}" ;;
    openssh)
        CONF="${OPENSSH_CONFIG:-${OPENSSH_VAR}/etc/sshd_config}"; SSHD="${OPENSSH_SSHD:-/var/packages/openssh/target/sbin/sshd}"
        PIDFILE="${OPENSSH_PIDFILE:-${OPENSSH_VAR}/sshd.pid}" ;;
    esac
}
target_exists() { set_target "$1"; [ -f "${CONF}" ]; }

present() { grep -qxF "${BEGIN}" "${CONF}" 2>/dev/null; }

without_block() { # the configuration with our block (if any) taken out
    awk -v b="${BEGIN}" -v e="${END}" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }' "${CONF}"
}

apply() { # $1 = the new file; check it, keep the old one, replace, reload
    "${SSHD}" -t -f "$1" 2>/dev/null || { echo "  sshd does not accept the new configuration, nothing was changed" >&2; rm -f "$1"; return 1; }
    cp -p "${CONF}" "${CONF}.wetty-exts.bak" || { rm -f "$1"; return 1; }
    chmod --reference="${CONF}" "$1" 2>/dev/null; chown --reference="${CONF}" "$1" 2>/dev/null
    mv "$1" "${CONF}" || return 1
    pid="$(cat "${PIDFILE}" 2>/dev/null)"
    if [ -n "${pid}" ] && kill -0 "${pid}" 2>/dev/null; then kill -HUP "${pid}"; echo "  sshd reloaded"; else echo "  sshd is not running: it will use the change when it starts"; fi
}

do_on() {
    present && { echo "  already in place"; return 0; }
    tmp="${CONF}.wetty-exts.$$"
    { cat "${CONF}"; [ -z "$(tail -c1 "${CONF}")" ] || echo; printf '%s\n' "${BEGIN}" "Match Address 127.0.0.1,::1" "    PasswordAuthentication yes" "${END}"; } > "${tmp}" || { rm -f "${tmp}"; return 1; }
    apply "${tmp}" || return 1
    echo "  password authentication is now offered to connections from this NAS itself only"
}
do_off() {
    present || { echo "  not in place"; return 0; }
    tmp="${CONF}.wetty-exts.$$"
    without_block > "${tmp}" || { rm -f "${tmp}"; return 1; }
    apply "${tmp}" || return 1
    echo "  removed"
}

cmd="$1"; want="$2"
case "${cmd}" in on|off|status) ;; *) echo "usage: $0 on|off|status [dsm|openssh]" >&2; exit 2 ;; esac
case "${want}" in ""|dsm|openssh) ;; *) echo "usage: $0 on|off|status [dsm|openssh]" >&2; exit 2 ;; esac
if [ -n "${want}" ]; then list="${want}"; else
    list="dsm"
    # the OpenSSH package's sshd only when it has a configuration (it is made the first time that sshd starts)
    if [ -n "${OPENSSH_CONFIG}" ] || [ -z "${WETTY_SEAMLESS_TEST}" ]; then target_exists openssh && list="dsm openssh"; fi
fi
rc=0
for t in ${list}; do
    if ! target_exists "${t}"; then
        echo "${t}: no sshd configuration at ${CONF} (has that sshd been started once?)"
        [ "${cmd}" = status ] && rc=3
        [ -n "${want}" ] && [ "${cmd}" != status ] && rc=1
        continue
    fi
    echo "${t}: ${CONF}"
    case "${cmd}" in
    on) do_on || rc=1 ;;
    off) do_off || rc=1 ;;
    status) if present; then echo "  in place"; else echo "  not in place"; rc=3; fi ;;
    esac
done
exit ${rc}
