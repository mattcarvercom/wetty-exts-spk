#!/bin/sh
# WeTTY Extensions: the two Task Scheduler tasks (user root) that the install and upgrade wizards create through spksrc's
# SCHEDULED_TASK_BOOTUP / SCHEDULED_TASK_SHUTDOWN (see the Makefile). The framework puts "set -- <arguments>" ahead of this text,
# and the whole text is the task's command, kept by DSM's Task Scheduler: root never runs a file that the package user can change.
#   start <version>   boot-up task: at every boot, and once from the install or upgrade wizard (before that package is in place)
#   stop              shutdown task: at every shutdown, and once from the uninstall wizard (not awaited, as the package goes)
#
# start copies the PAM module and the two root scripts from the package folder to the root-owned folder /usr/local/lib/wetty-exts,
# each only if the copy matches the SHA-256 that DSM's own root-owned INFO lists for it, then runs the root-owned seamless.sh start
# (puts the PAM line in place, restarts WeTTY when it needs to). Nothing in the package folder is ever executed by root.
# stop runs the root-owned seamless.sh stop (takes the PAM line out, deletes the copies) only when the package is being uninstalled:
# it waits, detached, for the uninstall to remove /var/packages/wetty-exts-edge. At a NAS shutdown the package stays, the wait ends with
# the shutdown and nothing changes, so the PAM file is not rewritten twice per reboot. (DSM runs shutdown tasks while systemd still
# reports the system as running, so systemd cannot tell the two apart.)
# Both also delete the boot-up task that versions before 1.0-6 had the administrator create by hand, if its command is exactly the
# documented one (LEGACY_COMMAND): its first part would run the package's own seamless.sh as root whenever the copies are missing.
#
# Written for /bin/sh, without a percent sign anywhere: DSM refuses one in a task command.

PKG="${WETTY_EXTS_PKG:-/var/packages/wetty-exts-edge}"
ROOT_DIR="${SEAMLESS_ROOT_DIR:-/usr/local/lib/wetty-exts}"
LOG="${WETTY_EXTS_TASK_LOG:-/var/log/packages/wetty-exts-edge.log}"
LOCK="${WETTY_EXTS_TASK_LOCK:-/run/wetty-exts-task.lock}"
SYNOWEBAPI="${SYNOWEBAPI:-/usr/syno/bin/synowebapi}"
JQ="${JQ:-jq}"
# The command of the Task Scheduler task that versions before 1.0-6 had the administrator create by hand. Its first part runs the
# package's own seamless.sh as root whenever the root-owned copy is missing, so a task with exactly this command is deleted.
LEGACY_COMMAND='[ -x /usr/local/lib/wetty-exts/seamless.sh ] || /var/packages/wetty-exts/target/share/seamless.sh install; /usr/local/lib/wetty-exts/seamless.sh start'
WAIT_STEPS="${WETTY_EXTS_TASK_WAIT:-120}"   # 5 s each: how long start waits for the package (10 minutes)
SLEEP="${WETTY_EXTS_TASK_SLEEP:-5}"
STOP_STEPS="${WETTY_EXTS_TASK_STOP_WAIT:-24}"   # SLEEP each: how long stop waits for an uninstall to remove the package (2 minutes)
WETTY_STEPS="${WETTY_EXTS_TASK_WETTY_WAIT:-60}" # SLEEP each: how long start waits at boot for DSM to start WeTTY (5 minutes)
SYNOPKG="${SYNOPKG:-/usr/syno/bin/synopkg}"
ROOT_FILES="lib/security/pam_dsm_session.so:pam_dsm_session.so share/seamless.sh:seamless.sh share/sshd-local-password.sh:sshd-local-password.sh"
IS_ROOT=0; [ "$(id -u)" = 0 ] && IS_ROOT=1
[ "${IS_ROOT}" = 1 ] || [ -n "${WETTY_SEAMLESS_TEST}" ] || { echo "must run as root" >&2; exit 1; }

log() { mkdir -p "$(dirname "${LOG}")" 2>/dev/null; echo "$(date) wetty-exts task: $*" >> "${LOG}"; }

wetty_running() { "${SYNOPKG}" status wetty-edge 2>/dev/null | grep -q '"status":"running"'; }
package_version() { sed -n 's/^version="\(.*\)"$/\1/p' "${PKG}/INFO" 2>/dev/null | head -n 1; }
info_sums() { sed -n 's/^wetty_exts_sha256="\(.*\)"$/\1/p' "${PKG}/INFO" 2>/dev/null | head -n 1; }
installed_version() { cat "${ROOT_DIR}/VERSION" 2>/dev/null; }

# root-owned, not a symlink, nobody else can write: the folder, and each copy in it
root_owned() {
    [ -e "$1" ] && [ ! -L "$1" ] || return 1
    [ "${IS_ROOT}" = 1 ] || return 0
    [ -n "$(find "$1" -maxdepth 0 -user 0)" ] && [ -z "$(find "$1" -maxdepth 0 -perm /022)" ]
}
copies_ok() {
    root_owned "${ROOT_DIR}" || return 1
    for f in ${ROOT_FILES}; do root_owned "${ROOT_DIR}/${f#*:}" || return 1; done
}

# Copy one file to a temporary name in the root-owned folder and check the copy (not the source, which the package user could
# still change) against INFO. $1 = source, $2 = name in ROOT_DIR, $3 = the checksums from INFO ("name:sha256 name:sha256 ...")
stage_root_file() {
    [ -f "$1" ] || { log "missing $1"; return 1; }
    want=$(echo "$3" | tr ' ' '\n' | awk -F: -v n="$2" '$1 == n { print $2; exit }')
    [ -n "${want}" ] || { log "INFO lists no checksum for $2: nothing copied"; return 1; }
    tmp="${ROOT_DIR}/.$2.$$"
    cat "$1" > "${tmp}" || { rm -f "${tmp}"; return 1; }
    got=$(sha256sum "${tmp}" | cut -d' ' -f1)
    [ "${got}" = "${want}" ] || { rm -f "${tmp}"; log "$1 does not match the checksum in INFO: nothing copied"; return 1; }
    chmod 755 "${tmp}"
    [ "${IS_ROOT}" = 1 ] && chown root:root "${tmp}"
    return 0
}

# All files or none: each is copied and checked under a temporary name, and only when every one matches are they renamed into place
copy_files() {
    if [ -L "${ROOT_DIR}" ]; then log "${ROOT_DIR} is a symlink: nothing copied"; return 1; fi
    mkdir -p "${ROOT_DIR}" || return 1
    chmod 755 "${ROOT_DIR}"; [ "${IS_ROOT}" = 1 ] && chown root:root "${ROOT_DIR}"
    command -v sha256sum >/dev/null 2>&1 || { log "sha256sum is missing: nothing copied"; return 1; }
    sums=$(info_sums)
    [ -n "${sums}" ] || { log "${PKG}/INFO lists no checksums: nothing copied"; return 1; }
    for f in ${ROOT_FILES}; do
        stage_root_file "${PKG}/target/$(echo "$f" | cut -d: -f1)" "${f#*:}" "${sums}" && continue
        for g in ${ROOT_FILES}; do rm -f "${ROOT_DIR}/.${g#*:}.$$"; done
        return 1
    done
    for f in ${ROOT_FILES}; do mv "${ROOT_DIR}/.${f#*:}.$$" "${ROOT_DIR}/${f#*:}" || return 1; done
    echo "$(package_version)" > "${ROOT_DIR}/VERSION.new" && mv "${ROOT_DIR}/VERSION.new" "${ROOT_DIR}/VERSION"
}

# One run at a time (a boot, the wizard, and a task made by hand before 1.0-6 may overlap): flock on a file in /run (root only,
# emptied at boot). The kernel drops the lock when the run ends, however it ends, so no lock is ever left behind. Descriptor 9 is
# closed for every command started while it is held, so nothing that outlives this run (WeTTY restarted by seamless.sh) keeps it.
lock() {
    if [ -L "${LOCK}" ]; then log "${LOCK} is a symlink: not running"; return 1; fi
    exec 9>>"${LOCK}" || return 1
    flock -w 120 9 || { log "another run holds ${LOCK}: giving up"; exec 9>&-; return 1; }
}
unlock() { exec 9>&-; }

# Delete the root boot-up task made by hand for a version before 1.0-6, only if its command is exactly the documented one (any
# change and it is left alone, and logged). This package's own tasks hold this text, LEGACY_COMMAND included, and are skipped.
# Through DSM's own WebAPI, run by root here as Task Scheduler itself does.
remove_legacy_tasks() {
    [ -x "${SYNOWEBAPI}" ] || return 0
    command -v "${JQ}" >/dev/null 2>&1 || { log "jq is missing: did not look for a task made by hand before 1.0-6"; return 0; }
    tmpl=$(mktemp) || return 0
    "${SYNOWEBAPI}" --exec api=SYNO.Core.EventScheduler method=list version=1 2>/dev/null 9>&- > "${tmpl}" || { rm -f "${tmpl}"; return 0; }
    "${JQ}" -r --arg cmd "${LEGACY_COMMAND}" '.data[]? | select(.operation_type == "script" and .event == "bootup")
        | select((.operation // "") | test("seamless\\.sh install"))
        | select((.operation | contains("LEGACY_COMMAND=")) | not)
        | (if ((.operation | gsub("^[[:space:]]+|[[:space:]]+$"; "")) == $cmd) and (.owner["0"] == "root") then "delete" else "keep" end) + " " + (.task_name | tojson)' \
        "${tmpl}" 2>/dev/null 9>&- | while read -r what name; do
        if [ "${what}" = delete ]; then
            if "${SYNOWEBAPI}" --exec api=SYNO.Core.EventScheduler method=delete version=1 task_name="${name}" 2>/dev/null 9>&- | grep -q '"success" *: *true'; then
                log "deleted the task ${name} made by hand for a version before 1.0-6 (this package's tasks replace it)"
            else
                log "could not delete the task ${name} made by hand for a version before 1.0-6: delete it in Task Scheduler"
            fi
        else
            log "kept the task ${name}: it looks like the one made by hand before 1.0-6 but its command was changed; delete it in Task Scheduler if it is"
        fi
    done
    rm -f "${tmpl}"
}

do_start() {
    want="$1"
    # From the install wizard the package is not there yet, and from the upgrade wizard the old version still is: wait for INFO
    # with this task's version. At boot it is there at once. After the wait, go on with whatever is installed.
    waited=0; n=0
    while [ ! -f "${PKG}/INFO" ] || { [ -n "${want}" ] && [ "$(package_version)" != "${want}" ]; }; do
        n=$((n + 1)); [ "${n}" -gt "${WAIT_STEPS}" ] && break
        waited=1; sleep "${SLEEP}"
    done
    [ -f "${PKG}/INFO" ] || { log "start: the package is not installed, nothing done"; return 0; }
    lock || return 1
    remove_legacy_tasks
    if [ "$(installed_version)" != "$(package_version)" ] || ! copies_ok; then
        # the installer may still be writing the files: retry until the copies match INFO
        n=0
        until copy_files; do
            n=$((n + 1)); [ "${n}" -gt 24 ] && { log "start: the files never matched INFO, nothing changed"; unlock; return 1; }
            sleep "${SLEEP}"
        done
        # a new version may sign in where the last one could not: let seamless.sh restart WeTTY once more
        rm -f "${ROOT_DIR}/wetty-target-seen"
        log "start: copied version $(installed_version) to ${ROOT_DIR}"
    fi
    # let the installer finish before seamless.sh restarts WeTTY and starts this package
    [ "${waited}" = 1 ] && sleep "${SLEEP}"
    sh "${ROOT_DIR}/seamless.sh" start >> "${LOG}" 2>&1 9>&-; rc=$?
    log "start: seamless.sh start exited ${rc}"
    unlock
    [ "${rc}" = 0 ] || return "${rc}"
    # At boot this task can run before DSM has started WeTTY: seamless.sh then neither restarts WeTTY nor starts this package (DSM
    # does not start it by itself, it depends on WeTTY). Wait for WeTTY, then let seamless.sh do that part.
    wetty_running && return 0
    n=0
    until wetty_running; do
        n=$((n + 1)); [ "${n}" -gt "${WETTY_STEPS}" ] && { log "start: WeTTY did not start, nothing more to do"; return 0; }
        sleep "${SLEEP}"
    done
    lock || return 1
    sh "${ROOT_DIR}/seamless.sh" start >> "${LOG}" 2>&1 9>&-; rc=$?
    log "start: WeTTY is up, seamless.sh start exited ${rc}"
    unlock
    return "${rc}"
}

do_stop() {
    # undo only once the uninstall has removed the package; at a shutdown it stays, and this wait ends with the shutdown
    n=0
    while [ -e "${PKG}/INFO" ]; do
        n=$((n + 1)); [ "${n}" -gt "${STOP_STEPS}" ] && return 0
        sleep "${SLEEP}"
    done
    lock || return 1
    remove_legacy_tasks
    copies_ok || { log "stop: no root-owned copy, nothing to undo"; unlock; return 0; }
    # the package is going away: seamless.sh must not start it again after it restarts WeTTY
    SEAMLESS_NO_SELF=1 sh "${ROOT_DIR}/seamless.sh" stop >> "${LOG}" 2>&1 9>&-; rc=$?
    log "stop: seamless.sh stop exited ${rc}"
    unlock
    return "${rc}"
}

case "$1" in
start)
    # detached, immune to hangups: neither the wizard nor Task Scheduler waits for the package
    if [ -n "${WETTY_EXTS_TASK_FOREGROUND}" ]; then do_start "$2"; exit $?; fi
    ( trap '' HUP; do_start "$2" ) </dev/null >/dev/null 2>&1 &
    ;;
stop)
    # detached too: at uninstall DSM removes the package after this task is started, and this waits for that
    if [ -n "${WETTY_EXTS_TASK_FOREGROUND}" ]; then do_stop; exit $?; fi
    ( trap '' HUP; do_stop ) </dev/null >/dev/null 2>&1 &
    ;;
*)
    echo "usage: $0 start <version> | stop" >&2; exit 2
    ;;
esac
exit 0
