# WeTTY Extensions, password-less sign-in for WeTTY: the part that must run as root (DSM 7 does not let packages run anything as root).
# It puts this package's PAM module into DSM's /etc/pam.d/sshd, so that DSM's own sshd, and the OpenSSH package's sshd when its PAM
# can use DSM's modules (it reads the same file), accept the proof of a signed-in DSM session from the WeTTY window instead
# of a password. Run as root from the root-owned copy only, by wetty-exts-task.sh: the boot-up and shutdown tasks that the install and
# upgrade wizards create (spksrc's SCHEDULED_TASK_BOOTUP / _SHUTDOWN), which also make and check the copies. Before 1.0-6 the task
# was made by hand, with the command
#   [ -x /usr/local/lib/wetty-exts/seamless.sh ] || /var/packages/wetty-exts/target/share/seamless.sh install; /usr/local/lib/wetty-exts/seamless.sh start
# which still works (start refreshes the copies after an upgrade), but its first run executes the package's own file as root.
#
# Why a root-owned copy: the package's own files, and its var folder, belong to this package's user (sc-wetty-exts), not to root.
# sshd, as root, loads the PAM module on every SSH login, and Task Scheduler runs this script as root, so if they stayed in the
# package folder, anyone who could write there as the package user could get root. For the same reason this script never writes,
# as root, to a name in a folder the package user can write: its working files are in a private folder of its own (mktemp -d). So the module and this script are copied to
# /usr/local/lib/wetty-exts (root-owned, nobody else can write), the PAM line and the task point only there, and the copies are
# refreshed only when the package version in DSM's own root-owned INFO file changes (an upgrade by an administrator), and only
# with files whose SHA-256 matches what that INFO lists (see ROOT_FILES).
#   seamless.sh install       copy the module and this script to the root-owned folder (first time; "start" does upgrades)
#   seamless.sh start         (re)apply: refresh the copies after an upgrade, put the PAM line in place, restart WeTTY if needed
#   seamless.sh stop          take the line out (and the optional sshd_config block of sshd-local-password.sh), delete the copies, restart WeTTY if needed
#   seamless.sh status        0 when the line is in place

ROOT_DIR="${SEAMLESS_ROOT_DIR:-/usr/local/lib/wetty-exts}"
PKG="${WETTY_EXTS_PKG:-/var/packages/wetty-exts-edge}"   # this package: the files to copy, its root-owned INFO, its var folder
WETTY_PKG="${WETTY_PKG:-/var/packages/wetty-edge}"       # the WeTTY package: only its ssh-target file is read, and it is restarted
PKG_VAR="${PKG}/var"
PAM_MODULE="${ROOT_DIR}/pam_dsm_session.so"
PAM_FILE="${PAM_SSHD_FILE:-/etc/pam.d/sshd}"
PAM_BACKUP="${PKG_VAR}/pam-sshd.orig"     # the file as it was before the first change, for a human; never restored by a script
TMP_PARENT="${TMPDIR:-/tmp}"
SYNOPKG="${SYNOPKG:-/usr/syno/bin/synopkg}"
MARK="pam_dsm_session.so"
IS_ROOT=0; [ "$(id -u)" = 0 ] && IS_ROOT=1
[ "${IS_ROOT}" = 1 ] || [ -n "${WETTY_SEAMLESS_TEST}" ] || { echo "must run as root" >&2; exit 1; }

package_version() { sed -n 's/^version="\(.*\)"$/\1/p' "${PKG}/INFO" 2>/dev/null | head -n 1; }
installed_version() { cat "${ROOT_DIR}/VERSION" 2>/dev/null; }

# The files root copies, as "<path in the package>:<name in ROOT_DIR>". Each must match the SHA-256 that INFO lists for it: DSM
# writes /var/packages/wetty-exts/INFO itself, root-owned, from the package an administrator installed or upgraded, so the
# package user can change the files but not the checksums. A file changed after the upgrade does not match and is not copied.
ROOT_FILES="lib/security/pam_dsm_session.so:pam_dsm_session.so share/seamless.sh:seamless.sh share/sshd-local-password.sh:sshd-local-password.sh"
info_sums() { sed -n 's/^wetty_exts_sha256="\(.*\)"$/\1/p' "${PKG}/INFO" 2>/dev/null | head -n 1; }

# copy one file to a temporary name in the root-owned folder, and check the copy (not the source, which the package user could
# still change) against INFO; $1 = source, $2 = name in ROOT_DIR, $3 = the checksums from INFO
stage_root_file() {
    [ -f "$1" ] || { echo "missing $1" >&2; return 1; }
    want=$(printf '%s\n' $3 | awk -F: -v n="$2" '$1 == n { print $2; exit }')
    [ -n "${want}" ] || { echo "INFO lists no checksum for $2: nothing copied" >&2; return 1; }
    tmp="${ROOT_DIR}/.$2.$$"
    cat "$1" > "${tmp}" || { rm -f "${tmp}"; return 1; }
    got=$(sha256sum "${tmp}" | cut -d' ' -f1)
    [ "${got}" = "${want}" ] || { rm -f "${tmp}"; echo "$1 does not match the checksum in INFO: nothing copied (was the package folder changed after the upgrade?)" >&2; return 1; }
    chmod 755 "${tmp}"
    [ "${IS_ROOT}" = 1 ] && chown root:root "${tmp}"
    return 0
}

# all files or none: each is copied and checked under a temporary name, and only when every one matches are they renamed into place
copy_files() {
    mkdir -p "${ROOT_DIR}" || return 1
    chmod 755 "${ROOT_DIR}"; [ "${IS_ROOT}" = 1 ] && chown root:root "${ROOT_DIR}"
    command -v sha256sum >/dev/null 2>&1 || { echo "sha256sum is missing, so the files cannot be checked: nothing copied" >&2; return 1; }
    sums=$(info_sums)
    [ -n "${sums}" ] || { echo "${PKG}/INFO lists no checksums for the files: nothing copied" >&2; return 1; }
    for f in ${ROOT_FILES}; do
        stage_root_file "${PKG}/target/${f%%:*}" "${f#*:}" "${sums}" && continue
        for g in ${ROOT_FILES}; do rm -f "${ROOT_DIR}/.${g#*:}.$$"; done
        return 1
    done
    for f in ${ROOT_FILES}; do mv "${ROOT_DIR}/.${f#*:}.$$" "${ROOT_DIR}/${f#*:}" || return 1; done
    v=$(package_version)
    printf '%s\n' "${v}" > "${ROOT_DIR}/VERSION.new" && mv "${ROOT_DIR}/VERSION.new" "${ROOT_DIR}/VERSION"
}

# The module the PAM line names must be ours, in the root-owned folder, and not writable by anyone else
module_ok() {
    [ -f "${PAM_MODULE}" ] && [ ! -L "${PAM_MODULE}" ] || return 1
    [ "${IS_ROOT}" = 1 ] || return 0
    [ "$(stat -c %u "${PAM_MODULE}")" = 0 ] && [ "$(stat -c %u "${ROOT_DIR}")" = 0 ] && [ -z "$(find "${PAM_MODULE}" "${ROOT_DIR}" -maxdepth 0 -perm /022)" ]
}

# The line goes at the first rule of DSM's own sign-in checks that have a skip count (pam_syno_support, else pam_unix): placed
# after such a rule, that rule's jump would land one rule too early. "-auth" so that a missing module is skipped, not an error;
# on success it jumps over the rest of the auth rules up to DSM's own success logging (pam_syno_log_success), so DSM's checks
# that come before it (auto-block, smart block, IP block list) still apply and its success record is still written. N counts
# the rules to jump over: it is worked out from the file, because DSM may change its stack.
make_line() { # $1 = the file without our line; prints the line, or nothing when the stack is not as expected
    awk -v mod="${PAM_MODULE}" '
        function isauth(t) { return t == "auth" || t == "-auth" }
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        isauth($1) {
            if ($0 ~ /pam_syno_support|pam_unix\.so/ && !at && !found) { at = 1 }
            if (at && $0 ~ /pam_syno_log_success/) { found = 1; at = 0 }
            if (at) { n++ }
        }
        END { if (found && n > 0) { printf "-auth   [success=%d default=ignore]    %s\n", n, mod } else { exit 1 } }' "$1"
}

strip_ours() { grep -vF "${MARK}" "$1"; }

# Write $1 over the PAM file in one step, with the same owner and mode
replace_file() {
    tmp="${PAM_FILE}.wetty.$$"
    cp -p "${PAM_FILE}" "${tmp}" 2>/dev/null || cat "${PAM_FILE}" > "${tmp}" || return 1
    cat "$1" > "${tmp}" || { rm -f "${tmp}"; return 1; }
    mv "${tmp}" "${PAM_FILE}" || { rm -f "${tmp}"; return 1; }
}

has_line() { grep -qF "${MARK}" "${PAM_FILE}" 2>/dev/null; }

# A private working folder (mode 700, a name nobody can guess). The package user can write to its own var folder, so a fixed or
# guessable name there could be a symlink to any file, or be swapped between the check below and the copy into the PAM file.
make_work() { work=$(mktemp -d "${TMP_PARENT}/wetty-exts.XXXXXXXX") || { echo "cannot create a working folder in ${TMP_PARENT}" >&2; return 1; }; }
drop_work() { case "${work}" in "${TMP_PARENT}"/wetty-exts.?*) rm -rf -- "${work}" ;; esac; work=""; }

# The backup goes to the package's var folder (a human reads it there), so it is written under a fresh name in that folder and
# renamed over the final name: a rename replaces whatever is at that name, a symlink included, and never writes through it.
keep_backup() {
    if [ -e "${PAM_BACKUP}" ] || [ -L "${PAM_BACKUP}" ] || has_line; then return 0; fi
    b=$(mktemp "${PKG_VAR}/.pam-sshd.orig.XXXXXXXX") || return 0
    cat "${PAM_FILE}" > "${b}" && chmod 644 "${b}" && mv -f "${b}" "${PAM_BACKUP}" || rm -f "${b}"
}

pam_apply() {
    module_ok || { echo "the PAM module is missing or not safe: ${PAM_MODULE} (run: seamless.sh install)" >&2; return 1; }
    [ -f "${PAM_FILE}" ] || { echo "${PAM_FILE} does not exist: is SSH set up on this DSM?" >&2; return 1; }
    make_work || return 1
    strip_ours "${PAM_FILE}" > "${work}/base" || true
    line=$(make_line "${work}/base") || { drop_work; echo "${PAM_FILE} has no pam_unix (or pam_syno_support) and pam_syno_log_success rules in its auth part: not changing it (a different DSM version?)" >&2; return 1; }
    # the new file: the base with the line before the first of those rules
    awk -v l="${line}" '!done && ($1 == "auth" || $1 == "-auth") && /pam_syno_support|pam_unix\.so/ { print l; done = 1 } { print }' "${work}/base" > "${work}/new"
    if cmp -s "${work}/new" "${PAM_FILE}"; then drop_work; echo "already in place"; return 0; fi
    # sanity before replacing: exactly one line of ours, and nothing else lost
    [ "$(grep -cF "${MARK}" "${work}/new")" = 1 ] && [ "$(wc -l < "${work}/new")" = "$(( $(wc -l < "${work}/base") + 1 ))" ] || { drop_work; echo "internal check failed, ${PAM_FILE} not changed" >&2; return 1; }
    mkdir -p "${PKG_VAR}" && keep_backup
    replace_file "${work}/new" || { drop_work; echo "could not write ${PAM_FILE}" >&2; return 1; }
    drop_work
    echo "added the PAM module to ${PAM_FILE}"
}

pam_remove() {
    has_line || { echo "not in ${PAM_FILE}"; return 0; }
    make_work || return 1
    strip_ours "${PAM_FILE}" > "${work}/base"
    replace_file "${work}/base" || { drop_work; echo "could not write ${PAM_FILE}" >&2; return 1; }
    drop_work
    echo "removed the PAM module from ${PAM_FILE}"
}

# WeTTY chooses how it signs in only when it starts (ssh-target: "<port> <dsm|openssh> [seamless]"), so restart it when that
# changes (only if it is running; open WeTTY windows end, which is the point). $1 = on (want seamless) or off.
WETTY_TARGET_FILE="${WETTY_TARGET_FILE:-${WETTY_PKG}/var/ssh-target}"
wetty_running() { "${SYNOPKG}" status wetty-edge 2>/dev/null | grep -q '"status":"running"'; }

# DSM stops the packages that depend on WeTTY (this one) whenever WeTTY stops, and does not start them again, so Package Center
# would show this package as stopped after every restart of WeTTY. Start it again, once WeTTY is up. Nothing here depends on
# this package running (WeTTY only looks for its files); this only keeps its status honest.
start_self() {
    [ -z "${SEAMLESS_NO_SELF}" ] || return 0   # the uninstall wizard's stop: the package is going away
    wetty_running || return 0
    "${SYNOPKG}" status wetty-exts-edge 2>/dev/null | grep -q '"status":"running"' && return 0
    "${SYNOPKG}" start wetty-exts-edge >/dev/null 2>&1
}

# What WeTTY chose the last time this script restarted it to turn the sign-in on (root-owned). When WeTTY still chooses the same
# without "seamless", it cannot sign in without a password to that sshd (the OpenSSH package's sshd built without PAM), and
# restarting it again would change nothing: so it is restarted once, not at every run of the task.
SEEN_FILE="${ROOT_DIR}/wetty-target-seen"
sync_wetty() {
    wetty_running || return 0
    target=$(cat "${WETTY_TARGET_FILE}" 2>/dev/null)
    case "${target}" in *seamless*) cur=on ;; *) cur=off ;; esac
    [ "${cur}" = "$1" ] && return 0
    if [ "$1" = on ] && [ -n "${target}" ] && [ "${target}" = "$(cat "${SEEN_FILE}" 2>/dev/null)" ]; then
        echo "WeTTY signs in to an sshd that cannot take the DSM session (${target}): not restarting it again"
        return 0
    fi
    "${SYNOPKG}" stop wetty-edge >/dev/null 2>&1
    "${SYNOPKG}" start wetty-edge >/dev/null 2>&1
    n=0; while ! wetty_running && [ "${n}" -lt 20 ]; do n=$((n + 1)); sleep 1; done
    [ "$1" = on ] || return 0
    case "$(cat "${WETTY_TARGET_FILE}" 2>/dev/null)" in
    *seamless*) rm -f "${SEEN_FILE}" ;;
    ?*) cat "${WETTY_TARGET_FILE}" > "${SEEN_FILE}.new" 2>/dev/null && mv -f "${SEEN_FILE}.new" "${SEEN_FILE}" ;;
    esac
}

case "$1" in
install)
    copy_files || exit 1
    echo "copied to ${ROOT_DIR}"
    ;;
start)
    # a different package version than the copies: an upgrade, so take the new files (the files a root-owned INFO says are
    # installed), then carry on with the new script
    if [ -n "${SEAMLESS_REEXEC}" ]; then
        # the copy that was running before the upgrade copied only the files it knew of; this is the new script, so it
        # completes the copy (a file added by the upgrade would otherwise never get to the root-owned folder)
        copy_files || exit 1
    elif [ "$(installed_version)" != "$(package_version)" ] || ! module_ok; then
        copy_files || exit 1
        if [ -x "${ROOT_DIR}/seamless.sh" ]; then
            SEAMLESS_REEXEC=1 exec sh "${ROOT_DIR}/seamless.sh" start
        fi
    fi
    pam_apply || exit 1
    sync_wetty on
    start_self
    ;;
stop)
    pam_remove || exit 1
    sync_wetty off
    start_self
    # what the optional sshd helper added to sshd_config goes too (it is ours, between marker lines)
    [ -f "${ROOT_DIR}/sshd-local-password.sh" ] && sh "${ROOT_DIR}/sshd-local-password.sh" off >/dev/null 2>&1
    rm -f "${ROOT_DIR}/sshd-local-password.sh"
    # last: this script may be the copy being deleted (it is already read into memory, so that is fine)
    rm -f "${ROOT_DIR}/pam_dsm_session.so" "${ROOT_DIR}/seamless.sh" "${ROOT_DIR}/VERSION" "${ROOT_DIR}/VERSION.new" "${SEEN_FILE}" "${SEEN_FILE}.new"
    rmdir "${ROOT_DIR}" 2>/dev/null
    ;;
status)
    has_line && module_ok && echo "in place: ${PAM_MODULE} is in ${PAM_FILE}" || { echo "not in place"; exit 3; }
    ;;
*)
    echo "usage: $0 install|start|stop|status" >&2; exit 2
    ;;
esac
