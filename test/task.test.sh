#!/bin/bash
# Tests for recipe/spk/wetty-exts/src/wetty-exts-task.sh (the text of the boot-up and shutdown Task Scheduler tasks that the wizards
# create) against fakes: no NAS, no root needed. Run from anywhere:   bash test/task.test.sh
here=$(cd "$(dirname "$0")" && pwd)
SRC="$here/../recipe/spk/wetty-exts/src"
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
stop) rm -f "$d/state/$2"; [ "$2" = wetty ] && rm -f "$d/state/wetty-exts" ;;
esac
SH
    printf '#!/bin/sh\ncat "%s/sysstate" 2>/dev/null || echo running\n' "$r" > "$r/bin/systemctl"
    chmod +x "$r/synopkg" "$r/bin/systemctl"; : > "$r/calls"; : > "$r/state/wetty"
}
task() { # runs the task text the way the framework builds its command: "set -- <args>" ahead of the script, through /bin/sh
    { printf 'set --'; for a in "$@"; do printf " '%s'" "$a"; done; echo; cat "$TASK"; } > "$r/cmd"
    PATH="$r/bin:$PATH" TMPDIR="$r/tmp" WETTY_SEAMLESS_TEST=1 WETTY_EXTS_TASK_FOREGROUND=1 WETTY_EXTS_TASK_SLEEP=0.05 \
    WETTY_EXTS_TASK_WAIT="${WAIT:-40}" WETTY_EXTS_TASK_LOG="$r/log" WETTY_EXTS_TASK_LOCK="$r/lock" \
    SEAMLESS_ROOT_DIR="$rd" WETTY_EXTS_PKG="$r/pkg" WETTY_PKG="$r/pkg" PAM_SSHD_FILE="$r/pam_sshd" SYNOPKG="$r/synopkg" sh "$r/cmd"; }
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
[ -f "$r/state/wetty-exts" ] && ok "boot: the package is started again after WeTTY restarted" || bad "boot: package left stopped"
[ ! -e "$r/lock" ] && ok "boot: the lock is released" || bad "boot: lock left"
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
echo stopping > "$r/sysstate"; cp "$r/pam_sshd" "$r/before"; : > "$r/calls"; task stop; rc=$?
[ $rc -eq 0 ] && cmp -s "$r/before" "$r/pam_sshd" && [ -f "$rd/seamless.sh" ] && [ ! -s "$r/calls" ] && ok "stop at a NAS shutdown: nothing changes" || bad "shutdown stop changed things: rc=$rc"
rm -f "$r/sysstate"; echo "22 dsm seamless" > "$r/pkg/var/ssh-target"; : > "$r/calls"; task stop; rc=$?
[ $rc -eq 0 ] && [ "$(ours)" = 0 ] && [ ! -e "$rd" ] && ok "stop from the uninstall wizard: the PAM line and the copies are gone" || bad "uninstall stop: rc=$rc lines=$(ours)"
grep -vF pam_dsm_session "$DSM_PAM" | cmp -s - "$r/pam_sshd" && ok "stop: DSM's PAM file is byte for byte as it shipped" || bad "stop: PAM file differs"
! grep -q '^start wetty-exts' "$r/calls" && ok "stop: the package being uninstalled is not started again" || bad "stop: started the package"
grep -q '^start wetty$' "$r/calls" && ok "stop: WeTTY is restarted so it asks for the password again" || bad "stop: WeTTY not restarted"
task stop; [ $? -eq 0 ] && ok "stop with nothing set up: does nothing" || bad "stop twice failed"

# ---- the lock --------------------------------------------------------------------------------------------------------------
mkroot; mkpkg 1.0-6; mkdir "$r/lock"; echo 999999 > "$r/lock/pid"; task start 1.0-6
[ "$(ours)" = 1 ] && ok "a lock left by a run that died is taken over" || bad "stale lock blocked the run"

# ---- detached: returns at once ----------------------------------------------------------------------------------------------
mkroot; { echo "set -- start 1.0-6"; cat "$TASK"; } > "$r/cmd"
s=$(date +%s); PATH="$r/bin:$PATH" WETTY_SEAMLESS_TEST=1 WETTY_EXTS_TASK_SLEEP=0.2 WETTY_EXTS_TASK_WAIT=10 WETTY_EXTS_TASK_LOG="$r/log" \
  WETTY_EXTS_TASK_LOCK="$r/lock" SEAMLESS_ROOT_DIR="$rd" WETTY_EXTS_PKG="$r/pkg" WETTY_PKG="$r/pkg" PAM_SSHD_FILE="$r/pam_sshd" SYNOPKG="$r/synopkg" sh "$r/cmd"
[ $(( $(date +%s) - s )) -le 1 ] && ok "start detaches: the wizard and Task Scheduler do not wait" || bad "start did not detach"
sleep 2.5

[ $fail -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
