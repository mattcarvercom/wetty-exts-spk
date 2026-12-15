#!/bin/bash
# Tests for recipe/spk/wetty-exts-edge/src/wetty-exts-task.sh (the text of the boot-up and shutdown Task Scheduler tasks that the wizards
# create) against fakes: no NAS, no root needed. Run from anywhere:   bash test/task.test.sh
here=$(cd "$(dirname "$0")" && pwd)
SRC="$here/../recipe/spk/wetty-exts-edge/src"
TASK="$SRC/wetty-exts-task.sh"
DSM_PAM="$here/fixture-dsm-sshd.pam"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

# a package folder as DSM installs it (INFO with the checksums, the files), DSM's PAM file, fake synopkg and systemctl
mkpkg() { # $1 = version
    rm -rf "$r/pkg"; mkdir -p "$r/pkg/target/lib/security" "$r/pkg/target/share" "$r/pkg/var"
    echo "module $1" > "$r/pkg/target/lib/security/pam_dsm_session.so"
    cp "$SRC/seamless.sh" "$SRC/sshd-local-password.sh" "$r/pkg/target/share/"
    l=""; for f in lib/security/pam_dsm_session.so share/seamless.sh share/sshd-local-password.sh; do
        l="$l ${f##*/}:$(sha256sum "$r/pkg/target/$f" | cut -d' ' -f1)"; done
    printf 'package="wetty-exts"\nversion="%s"\nwetty_exts_sha256="%s"\n' "$1" "${l# }" > "$r/pkg/INFO.new"
    mv "$r/pkg/INFO.new" "$r/pkg/INFO"
}
mkroot() {
    r="$t/root"; rm -rf "$r"; mkdir -p "$r/state" "$r/bin" "$r/tmp"; rd="$r/rootdir"
    cp "$DSM_PAM" "$r/pam_sshd"; chmod 644 "$r/pam_sshd"
    cat > "$r/synopkg" <<'SH'
#!/bin/sh
d=$(dirname "$0"); echo "$1 $2" >> "$d/calls"
case "$1" in
status) [ -f "$d/state/$2" ] && echo '{"status":"running"}' || echo '{"status":"stop"}' ;;
start) : > "$d/state/$2" ;;
stop) rm -f "$d/state/$2"; [ "$2" = wetty-edge ] && rm -f "$d/state/wetty-exts-edge" ;;
esac
SH
    printf '#!/bin/sh\ncat "%s/sysstate" 2>/dev/null || echo running\n' "$r" > "$r/bin/systemctl"
    cat > "$r/synowebapi" <<'SH'
#!/bin/sh
# fake synowebapi: SYNO.Core.EventScheduler list / delete over tasks.json; logs deletes
d=$(dirname "$0"); api=""; method=""; name=""
for a in "$@"; do case "$a" in api=*) api=${a#api=} ;; method=*) method=${a#method=} ;; task_name=*) name=${a#task_name=} ;; esac; done
echo "[Line 295] Exec WebAPI: api=$api method=$method" >&2
[ "$api" = SYNO.Core.EventScheduler ] || exit 1
case "$method" in
list) jq '{data: ., success: true}' "$d/tasks.json" ;;
delete) n=$(printf '%s' "$name" | jq -r .); echo "delete $n" >> "$d/webapi"
        jq --arg n "$n" 'map(select(.task_name != $n))' "$d/tasks.json" > "$d/tasks.new" && mv "$d/tasks.new" "$d/tasks.json"
        echo '{ "success" : true }' ;;
esac
SH
    echo '[]' > "$r/tasks.json"; : > "$r/webapi"
    chmod +x "$r/synopkg" "$r/bin/systemctl" "$r/synowebapi"; : > "$r/calls"; : > "$r/state/wetty-edge"
}
task() { # runs the task text the way the framework builds its command: "set -- <args>" ahead of the script, through /bin/sh
    { printf 'set --'; for a in "$@"; do printf " '%s'" "$a"; done; echo; cat "$TASK"; } > "$r/cmd"
    PATH="$r/bin:$PATH" TMPDIR="$r/tmp" WETTY_SEAMLESS_TEST=1 WETTY_EXTS_TASK_FOREGROUND=1 WETTY_EXTS_TASK_SLEEP=0.05 \
    WETTY_EXTS_TASK_WAIT="${WAIT:-40}" WETTY_EXTS_TASK_STOP_WAIT="${STOPWAIT:-40}" WETTY_EXTS_TASK_WETTY_WAIT="${WETTYWAIT:-40}" WETTY_EXTS_TASK_LOG="$r/log" WETTY_EXTS_TASK_LOCK="$r/lock" \
    SYNOWEBAPI="$r/synowebapi" SEAMLESS_ROOT_DIR="$rd" WETTY_EXTS_PKG="$r/pkg" WETTY_PKG="$r/pkg" PAM_SSHD_FILE="$r/pam_sshd" SYNOPKG="$r/synopkg" sh "$r/cmd"; }
legacy_task() { # $1 = name, $2 = command, $3 = owner: a task in the fake Task Scheduler
    jq --arg n "$1" --arg c "$2" --arg o "${3:-root}" '. + [{task_name: $n, event: "bootup", operation_type: "script", owner: {"0": $o}, operation: $c}]' "$r/tasks.json" > "$r/tasks.new" && mv "$r/tasks.new" "$r/tasks.json"; }
LEGACY='[ -x /usr/local/lib/wetty-exts/seamless.sh ] || /var/packages/wetty-exts/target/share/seamless.sh install; /usr/local/lib/wetty-exts/seamless.sh start'
tasks() { jq -r '.[].task_name' "$r/tasks.json" | sort | tr '\n' ','; }
ours() { grep -c pam_dsm_session "$r/pam_sshd"; }

# ---- the text itself ------------------------------------------------------------------------------------------------------
grep -q '%' "$TASK" && bad "the task text has a percent sign (DSM refuses it in a task command)" || ok "no percent sign in the task text"
sh -n "$TASK" && ok "the task text parses as /bin/sh" || bad "sh -n failed"
grep -nE '(^|[;&|] *)(sh|\.|exec|source) +"?\$\{?PKG' "$TASK" && bad "the task runs a file from the package folder" || ok "the task never runs a file from the package folder"

# ---- boot: package installed, nothing copied yet ---------------------------------------------------------------------------
mkroot; mkpkg 1.0-6; task start 1.0-6; rc=$?
[ $rc -eq 0 ] && [ "$(ours)" = 1 ] && ok "boot: copies the files and adds the PAM line" || bad "boot: rc=$rc lines=$(ours)"
cmp -s "$rd/seamless.sh" "$SRC/seamless.sh" && [ "$(cat "$rd/VERSION")" = 1.0-6 ] && ok "boot: root copies made, VERSION from INFO" || bad "boot: copies"
grep -q "$rd/pam_dsm_session.so" "$r/pam_sshd" && ok "boot: the PAM line names the root-owned module" || bad "boot: line"
[ -f "$r/state/wetty-exts-edge" ] && ok "boot: the package is started again after WeTTY restarted" || bad "boot: package left stopped"
flock -n "$r/lock" true && ok "boot: the lock is released" || bad "boot: lock still held"
echo "22 dsm seamless" > "$r/pkg/var/ssh-target"   # what WeTTY writes once it signs in without a password
cp "$r/pam_sshd" "$r/before"; : > "$r/calls"; task start 1.0-6
cmp -s "$r/before" "$r/pam_sshd" && ! grep -q '^stop wetty' "$r/calls" && ok "boot again: nothing changes, WeTTY not restarted" || bad "boot again: changed"

# ---- install wizard: the task runs before the package exists ---------------------------------------------------------------
mkroot; ( sleep 0.4; mkpkg 1.0-6 ) & task start 1.0-6; rc=$?; wait
[ $rc -eq 0 ] && [ "$(ours)" = 1 ] && ok "install wizard: waits for the package, then sets up" || bad "install wizard: rc=$rc lines=$(ours)"
mkroot; WAIT=3 task start 1.0-6; rc=$?
[ $rc -eq 0 ] && [ ! -d "$rd" ] && [ "$(ours)" = 0 ] && ok "install wizard, package never installed: gives up quietly, nothing changed" || bad "never installed: rc=$rc"

# ---- upgrade wizard: the old version is still installed when the task runs --------------------------------------------------
mkroot; mkpkg 1.0-5; task start 1.0-5 >/dev/null; echo "old copy" >> "$rd/seamless.sh"   # marks the old root copy
( sleep 0.4; mkpkg 1.0-6 ) & task start 1.0-6; rc=$?; wait
[ $rc -eq 0 ] && [ "$(cat "$rd/VERSION")" = 1.0-6 ] && cmp -s "$rd/seamless.sh" "$SRC/seamless.sh" && ok "upgrade wizard: waits for the new version's INFO, then takes its files" || bad "upgrade: rc=$rc version=$(cat "$rd/VERSION")"
[ "$(ours)" = 1 ] && ok "upgrade: still exactly one PAM line" || bad "upgrade: lines=$(ours)"
mkroot; mkpkg 1.0-5; WAIT=3 task start 1.0-6; rc=$?
[ $rc -eq 0 ] && [ "$(cat "$rd/VERSION")" = 1.0-5 ] && ok "boot with a task older or newer than the package: goes on with what is installed after the wait" || bad "version mismatch: rc=$rc"

# ---- the checksums ---------------------------------------------------------------------------------------------------------
mkroot; mkpkg 1.0-6; echo "tampered" >> "$r/pkg/target/lib/security/pam_dsm_session.so"; WAIT=1 task start 1.0-6 2>/dev/null; rc=$?
[ $rc -ne 0 ] && [ ! -f "$rd/pam_dsm_session.so" ] && [ "$(ours)" = 0 ] && grep -q "does not match" "$r/log" && ok "a module that does not match INFO is never copied, the PAM file untouched" || bad "tampered: rc=$rc"
[ -z "$(ls -A "$rd" 2>/dev/null | grep '^\.')" ] && ok "no temporary copies left" || bad "leftovers: $(ls -A "$rd")"
mkroot; mkpkg 1.0-6; task start 1.0-6 >/dev/null; echo "evil" >> "$r/pkg/target/share/seamless.sh"; : > "$r/calls"; task start 1.0-6
! grep -q evil "$rd/seamless.sh" && ok "a script changed in the package folder after setup is not copied (version unchanged, copies intact)" || bad "changed script copied"
rm "$rd/seamless.sh"; task start 1.0-6 2>/dev/null
[ ! -f "$rd/seamless.sh" ] && grep -q "never matched" "$r/log" && ok "a missing root copy is restored only from files that match INFO" || bad "restored from a changed file"
mkroot; mkpkg 1.0-6; mkdir -p "$r/elsewhere"; ln -s "$r/elsewhere" "$rd"; WAIT=1 task start 1.0-6 2>/dev/null
[ -z "$(ls -A "$r/elsewhere")" ] && ok "a symlink in place of the root folder is not written through" || bad "wrote through a symlinked root folder"

# ---- stop ------------------------------------------------------------------------------------------------------------------
mkroot; mkpkg 1.0-6; task start 1.0-6 >/dev/null
cp "$r/pam_sshd" "$r/before"; : > "$r/calls"; STOPWAIT=4 task stop; rc=$?
[ $rc -eq 0 ] && cmp -s "$r/before" "$r/pam_sshd" && [ -f "$rd/seamless.sh" ] && [ ! -s "$r/calls" ] && ok "stop at a NAS shutdown (the package stays installed): nothing changes" || bad "shutdown stop changed things: rc=$rc"
echo "22 dsm seamless" > "$r/pkg/var/ssh-target"; : > "$r/calls"; ( sleep 0.3; rm -f "$r/pkg/INFO" ) & task stop; rc=$?; wait
[ $rc -eq 0 ] && [ "$(ours)" = 0 ] && [ ! -e "$rd" ] && ok "stop from the uninstall wizard: waits for DSM to remove the package, then the PAM line and the copies are gone" || bad "uninstall stop: rc=$rc lines=$(ours)"
grep -vF pam_dsm_session "$DSM_PAM" | cmp -s - "$r/pam_sshd" && ok "stop: DSM's PAM file is byte for byte as it shipped" || bad "stop: PAM file differs"
! grep -q '^start wetty-exts' "$r/calls" && ok "stop: the package being uninstalled is not started again" || bad "stop: started the package"
grep -q '^start wetty-edge$' "$r/calls" && ok "stop: WeTTY is restarted so it asks for the password again" || bad "stop: WeTTY not restarted"
task stop; [ $? -eq 0 ] && ok "stop with nothing set up: does nothing" || bad "stop twice failed"

# ---- the lock --------------------------------------------------------------------------------------------------------------
mkroot; mkpkg 1.0-6; : > "$r/lock"; task start 1.0-6
[ "$(ours)" = 1 ] && ok "a lock file left by an earlier run does not block (flock, released by the kernel)" || bad "leftover lock file blocked the run"
mkroot; mkpkg 1.0-6; ( flock 9; sleep 1 ) 9>>"$r/lock" & sleep 0.2; s=$(date +%s.%N); task start 1.0-6; wait
[ "$(ours)" = 1 ] && [ "$(echo "$(date +%s.%N) - $s >= 0.7" | bc)" = 1 ] && ok "a second run waits for the one holding the lock" || bad "did not wait for the lock"
mkroot; mkpkg 1.0-6; ln -s "$r/elsewhere-lock" "$r/lock"; task start 1.0-6 2>/dev/null
[ ! -e "$r/elsewhere-lock" ] && [ "$(ours)" = 0 ] && ok "a symlink in place of the lock file is not followed" || bad "followed a symlinked lock"

# ---- the task made by hand before 1.0-6 ----------------------------------------------------------------------------------
mkroot; mkpkg 1.0-6; legacy_task "WeTTY Extensions" "$LEGACY"; legacy_task "Pushover boot notice" /usr/local/bin/notify; task start 1.0-6
[ "$(tasks)" = "Pushover boot notice," ] && grep -q 'deleted the task "WeTTY Extensions"' "$r/log" && ok "start: the hand-made task with the documented command is deleted, other tasks left alone" || bad "legacy: tasks now $(tasks)"
mkroot; mkpkg 1.0-6; legacy_task "My WeTTY task" "$(printf '  %s\n' "$LEGACY")"; task start 1.0-6
[ "$(tasks)" = "" ] && ok "start: the same command with surrounding spaces or a trailing newline, under any name, is deleted too" || bad "legacy whitespace: tasks now $(tasks)"
mkroot; mkpkg 1.0-6; legacy_task "WeTTY Extensions" "$LEGACY; echo extra"; task start 1.0-6
[ "$(tasks)" = "WeTTY Extensions," ] && grep -q 'kept the task "WeTTY Extensions"' "$r/log" && ok "start: a hand-made task whose command was changed is kept, and logged" || bad "changed legacy deleted"
mkroot; mkpkg 1.0-6; legacy_task "WeTTY Extensions" "$LEGACY" admin; task start 1.0-6
[ "$(tasks)" = "WeTTY Extensions," ] && ok "start: a task with that command run by another user than root is kept" || bad "non-root legacy deleted"
mkroot; mkpkg 1.0-6; task start 1.0-6 >/dev/null; legacy_task "WeTTY Extensions" "$LEGACY"; rm -f "$r/pkg/INFO"; task stop
[ "$(tasks)" = "" ] && [ "$(ours)" = 0 ] && ok "stop (uninstall): deletes the hand-made task too, so it cannot run the package's script as root later" || bad "stop kept legacy: $(tasks)"
mkroot; mkpkg 1.0-6; legacy_task "wetty-exts-bootup" "$(printf 'set -- start 1.0-6\n'; cat "$TASK")"; legacy_task "WeTTY Extensions" "$LEGACY"; task start 1.0-6
[ "$(tasks)" = "wetty-exts-bootup," ] && ! grep -q 'kept the task' "$r/log" && ok "start: this package's own task (whose text holds the old command) is neither deleted nor reported" || bad "own task flagged: $(tasks) $(grep kept "$r/log")"
mkroot; mkpkg 1.0-6; legacy_task "WeTTY Extensions" "$LEGACY"; STOPWAIT=3 task stop
[ "$(tasks)" = "WeTTY Extensions," ] && ok "stop at a NAS shutdown: does not touch Task Scheduler either" || bad "shutdown touched tasks"
mkroot; mkpkg 1.0-6; legacy_task "WeTTY Extensions" "$LEGACY"; rm "$r/synowebapi"; task start 1.0-6
[ "$(ours)" = 1 ] && ok "without synowebapi: the setup still runs" || bad "no synowebapi broke start"

# ---- WeTTY on an sshd that cannot take the session: restarted once, not at every run ------------------------------------------
mkroot; mkpkg 1.0-6; echo "22022 openssh" > "$r/pkg/var/ssh-target"; task start 1.0-6
n1=$(grep -c '^stop wetty-edge$' "$r/calls"); : > "$r/calls"; task start 1.0-6; n2=$(grep -c '^stop wetty-edge$' "$r/calls")
[ "$n1" = 1 ] && [ "$n2" = 0 ] && grep -q "not restarting it again" "$r/log" && ok "WeTTY still without the sign-in after a restart (OpenSSH sshd without PAM): not restarted again" || bad "restart loop: first $n1 then $n2"
echo "22022 openssh seamless" > "$r/pkg/var/ssh-target"; task start 1.0-6; echo "22 dsm" > "$r/pkg/var/ssh-target"; : > "$r/calls"; task start 1.0-6
[ "$(grep -c '^stop wetty-edge$' "$r/calls")" = 1 ] && ok "a different target than the one remembered: restarted again" || bad "did not restart on a new target"
mkroot; mkpkg 1.0-5; echo "22022 openssh" > "$r/pkg/var/ssh-target"; task start 1.0-5; mkpkg 1.0-6; : > "$r/calls"; task start 1.0-6
[ "$(grep -c '^stop wetty-edge$' "$r/calls")" = 1 ] && ok "after an upgrade: restarted once more (the new version may sign in there)" || bad "no restart after upgrade"
rm -f "$r/pkg/INFO"; task stop; [ ! -e "$rd/wetty-target-seen" ] && ok "stop: the remembered target goes with the copies" || bad "stop left wetty-target-seen"

# ---- boot before DSM has started WeTTY --------------------------------------------------------------------------------------
mkroot; mkpkg 1.0-6; rm -f "$r/state/wetty-edge"; ( sleep 0.5; : > "$r/state/wetty-edge" ) & task start 1.0-6; rc=$?; wait
[ $rc -eq 0 ] && [ "$(ours)" = 1 ] && [ -f "$r/state/wetty-exts-edge" ] && grep -q "WeTTY is up" "$r/log" && ok "boot before WeTTY is up: the PAM line at once, then waits for WeTTY and starts this package" || bad "boot before WeTTY: rc=$rc exts=$(ls "$r/state")"
mkroot; mkpkg 1.0-6; rm -f "$r/state/wetty-edge"; WETTYWAIT=3 task start 1.0-6; rc=$?
[ $rc -eq 0 ] && [ "$(ours)" = 1 ] && grep -q "WeTTY did not start" "$r/log" && ok "WeTTY never starts: the setup is in place, and the wait ends" || bad "WeTTY never starts: rc=$rc"

# ---- detached: returns at once ----------------------------------------------------------------------------------------------
mkroot; { echo "set -- start 1.0-6"; cat "$TASK"; } > "$r/cmd"
s=$(date +%s); PATH="$r/bin:$PATH" WETTY_SEAMLESS_TEST=1 WETTY_EXTS_TASK_SLEEP=0.2 WETTY_EXTS_TASK_WAIT=10 WETTY_EXTS_TASK_LOG="$r/log" \
  WETTY_EXTS_TASK_LOCK="$r/lock" SYNOWEBAPI="$r/synowebapi" SEAMLESS_ROOT_DIR="$rd" WETTY_EXTS_PKG="$r/pkg" WETTY_PKG="$r/pkg" PAM_SSHD_FILE="$r/pam_sshd" SYNOPKG="$r/synopkg" sh "$r/cmd"
[ $(( $(date +%s) - s )) -le 1 ] && ok "start detaches: the wizard and Task Scheduler do not wait" || bad "start did not detach"
sleep 2.5

[ $fail -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
