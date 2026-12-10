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
# It is appended at the end because a Match block holds everything after it, up to the next Match. Before the new file replaces
# the old one it is checked: for DSM's sshd with DSM's own "sshd -t" (root-owned, part of DSM); for the OpenSSH package's sshd
# by checking that the only difference is our block, at the very end (that package's sshd binary belongs to its package user,
# and this script, run as root, does not run it). The old file is kept next to it as <file>.wetty-exts.bak, and sshd is only
# reloaded (running sessions, yours included, stay connected), and only when the process really is that sshd (found by its pid
# file, or, for the OpenSSH package whose pid file has moved between versions, by running that sshd's binary).
# The owner and mode of the file are kept.
# DSM changes its sshd_config in place when you save the SSH settings in Control Panel (it adds or edits single lines), so the
# block stays; a DSM update that puts back the default file would remove it: run "on" again.
# Run as root, from the root-owned copy: sudo /usr/local/lib/wetty-exts/sshd-local-password.sh on

BEGIN="# BEGIN WeTTY Extensions: password authentication for this NAS only"
END="# END WeTTY Extensions"
IS_ROOT=0; [ "$(id -u)" = 0 ] && IS_ROOT=1
[ "${IS_ROOT}" = 1 ] || [ -n "${WETTY_SEAMLESS_TEST}" ] || { echo "must run as root" >&2; exit 1; }

OPENSSH_VAR="${OPENSSH_VAR:-/var/packages/openssh/var}"
# a "target" is one sshd: name, configuration file, its sshd binary (for -t, and to recognise its process), its pid file (for the reload)
set_target() {
    TARGET="$1"
    case "$1" in
    dsm)
        CONF="${SSHD_CONFIG:-/etc/ssh/sshd_config}"; SSHD="${SSHD_BIN:-/usr/bin/sshd}"; PIDFILE="${SSHD_PIDFILE:-/run/sshd.pid}" ;;
    openssh)
        CONF="${OPENSSH_CONFIG:-${OPENSSH_VAR}/etc/sshd_config}"; SSHD="${OPENSSH_SSHD:-/var/packages/openssh/target/sbin/sshd}"
        # the pid file is in etc/ since the package starts sshd from its scheduled task, and was in var/ before: try both
        PIDFILE="${OPENSSH_PIDFILE:-${OPENSSH_VAR}/etc/sshd.pid ${OPENSSH_VAR}/sshd.pid}" ;;
    esac
}
target_exists() { set_target "$1"; [ -f "${CONF}" ]; }

present() { grep -qxF "${BEGIN}" "${CONF}" 2>/dev/null; }

without_block() { # the configuration with our block (if any) taken out
    awk -v b="${BEGIN}" -v e="${END}" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }' "${CONF}"
}

block_lines() { printf '%s\n' "${BEGIN}" "Match Address 127.0.0.1,::1" "    PasswordAuthentication yes" "${END}"; }

# The new file must be the current one with exactly our block added at the end ($2 = on), or with it taken out ($2 = off)
only_our_block() {
    case "$2" in
    on) [ "$(tail -n 4 "$1")" = "$(block_lines)" ] && [ "$(head -n -4 "$1")" = "$(cat "${CONF}")" ] && [ "$(grep -cxF "${BEGIN}" "$1")" = 1 ] ;;
    off) ! grep -qxF "${BEGIN}" "$1" && ! grep -qxF "${END}" "$1" && [ "$(without_block)" = "$(cat "$1")" ] ;;
    *) return 1 ;;
    esac
}

# SIGHUP makes sshd re-read its configuration. Only to a process running this sshd's binary: the OpenSSH package's pid file is in
# a folder its package user can write, so a pid from it is only believed after its /proc/<pid>/exe is checked. If no pid file
# names a running sshd of ours (a pid file that moved, or is gone), the listener is looked for by its binary: only the listener
# runs sbin/sshd (the per-connection processes are sshd-session).
reload() {
    want="$(readlink -f "${SSHD}" 2>/dev/null)"; pid=""; other=""
    for f in ${PIDFILE}; do
        c="$(cat "${f}" 2>/dev/null)"
        case "${c}" in ''|*[!0-9]*) continue ;; esac
        kill -0 "${c}" 2>/dev/null || continue
        exe="$(readlink "/proc/${c}/exe" 2>/dev/null)"
        if [ -n "${exe}" ] && [ "${exe}" = "${want}" ]; then pid="${c}"; break; fi
        other="${c} (from ${f})"
    done
    if [ -z "${pid}" ] && [ -z "${other}" ] && [ -n "${want}" ]; then
        for d in /proc/[0-9]*; do
            [ "$(readlink "${d}/exe" 2>/dev/null)" = "${want}" ] && { pid="${d#/proc/}"; break; }
        done
    fi
    if [ -n "${pid}" ]; then kill -HUP "${pid}"; echo "  sshd reloaded"
    elif [ -n "${other}" ]; then echo "  process ${other} is not ${SSHD}, so it was not signaled: restart that sshd to use the change"
    else echo "  sshd is not running: it will use the change when it starts"; fi
}

apply() { # $1 = the new file, $2 = on|off; check it, keep the old one, replace, reload
    if [ "${TARGET}" = openssh ]; then
        only_our_block "$1" "$2" || { echo "  the new configuration is not the old one with only our block changed, nothing was changed" >&2; rm -f "$1"; return 1; }
    else
        "${SSHD}" -t -f "$1" 2>/dev/null || { echo "  sshd does not accept the new configuration, nothing was changed" >&2; rm -f "$1"; return 1; }
    fi
    cp -p "${CONF}" "${CONF}.wetty-exts.bak" || { rm -f "$1"; return 1; }
    chmod --reference="${CONF}" "$1" 2>/dev/null; chown --reference="${CONF}" "$1" 2>/dev/null
    mv "$1" "${CONF}" || return 1
    reload
}

do_on() {
    present && { echo "  already in place"; return 0; }
    tmp="${CONF}.wetty-exts.$$"
    { cat "${CONF}"; [ -z "$(tail -c1 "${CONF}")" ] || echo; block_lines; } > "${tmp}" || { rm -f "${tmp}"; return 1; }
    apply "${tmp}" on || return 1
    echo "  password authentication is now offered to connections from this NAS itself only"
}
do_off() {
    present || { echo "  not in place"; return 0; }
    tmp="${CONF}.wetty-exts.$$"
    without_block > "${tmp}" || { rm -f "${tmp}"; return 1; }
    apply "${tmp}" off || return 1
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
