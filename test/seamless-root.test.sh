#!/bin/bash
# Tests for recipe/spk/wetty-exts/src/seamless.sh (the root script of the WeTTY Extensions package) against fakes:
# no NAS, no root needed. Run from anywhere:   bash test/seamless-root.test.sh
here=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$here/../recipe/spk/wetty-exts/src/seamless.sh"
SSHDPW="$here/../recipe/spk/wetty-exts/src/sshd-local-password.sh"
DSM_PAM="$here/fixture-dsm-sshd.pam"      # DSM 7.4's /etc/pam.d/sshd as it ships
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

mkroot() { # a fresh package folder (INFO, module, script), a copy of DSM's PAM file, a fake synopkg that logs its calls
    r="$t/root"; rm -rf "$r"; mkdir -p "$r/pkg/target/lib/security" "$r/pkg/target/share" "$r/pkg/var" "$r/state"
    echo 'package="wetty"' > "$r/pkg/INFO"; echo 'version="4.2.1-4"' >> "$r/pkg/INFO"
    echo "module v1" > "$r/pkg/target/lib/security/pam_dsm_session.so"
    cp "$SCRIPT" "$r/pkg/target/share/seamless.sh"
    cp "$SSHDPW" "$r/pkg/target/share/sshd-local-password.sh"
    cp "$DSM_PAM" "$r/pam_sshd"; chmod 644 "$r/pam_sshd"
    sign
    cat > "$r/synopkg" <<'SH'
#!/bin/sh
# fake synopkg: "status <pkg>" prints running when state/<pkg> exists; "start <pkg>" creates it; "stop <pkg>" removes it
d=$(dirname "$0"); echo "$1 $2" >> "$d/calls"
case "$1" in
status) [ -f "$d/state/$2" ] && echo '{"status":"running"}' || echo '{"status":"stop"}' ;;
start) : > "$d/state/$2" ;;
stop) rm -f "$d/state/$2"; [ "$2" = wetty ] && rm -f "$d/state/wetty-exts" ;;   # DSM stops what depends on WeTTY
esac
SH
    chmod +x "$r/synopkg"; : > "$r/calls"
    rd="$r/rootdir"   # stands for /usr/local/lib/wetty-exts
}
sign() { # write the checksums of the package's files into its INFO, as the build does (DSM's root-owned copy of INFO)
    sed -i '/^wetty_exts_sha256=/d' "$r/pkg/INFO"
    l=""; for f in lib/security/pam_dsm_session.so share/seamless.sh share/sshd-local-password.sh; do
        l="$l ${f##*/}:$(sha256sum "$r/pkg/target/$f" | cut -d' ' -f1)"; done
    echo "wetty_exts_sha256=\"${l# }\"" >> "$r/pkg/INFO"; }
# $1 = which copy of the script to run: pkg (the package's) or root (the root-owned copy)
ctl_from() { src="$1"; shift
    [ "$src" = root ] && s="$rd/seamless.sh" || s="$r/pkg/target/share/seamless.sh"
    mkdir -p "$t/tmp"; TMPDIR="$t/tmp" WETTY_SEAMLESS_TEST=1 SEAMLESS_ROOT_DIR="$rd" WETTY_EXTS_PKG="$r/pkg" WETTY_PKG="$r/pkg" PAM_SSHD_FILE="$r/pam_sshd" SYNOPKG="$r/synopkg" sh "$s" "$@"; }
ctl() { ctl_from root "$@"; }
boot() { # the Task Scheduler command: bootstrap when there is no root copy, then start from the root copy
    [ -x "$rd/seamless.sh" ] || ctl_from pkg install >/dev/null 2>&1; ctl_from root start; }
calls() { grep -c "^$1 $2\$" "$r/calls"; }
ours() { grep -c pam_dsm_session "$r/pam_sshd"; }

# ---- install and the root-owned copy -----------------------------------------------------------------------------------
mkroot; ctl_from pkg install >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] && cmp -s "$rd/pam_dsm_session.so" "$r/pkg/target/lib/security/pam_dsm_session.so" && cmp -s "$rd/seamless.sh" "$SCRIPT" && ok "install: the module and this script are copied to the root folder" || bad "install: rc=$rc"
[ -x "$rd/sshd-local-password.sh" ] && ok "install: the sshd helper is copied to the root-owned folder too" || bad "install: no sshd helper"
[ "$(cat "$rd/VERSION")" = "4.2.1-4" ] && ok "install: the version of the copies comes from the package's INFO" || bad "install: version '$(cat "$rd/VERSION")'"
[ "$(stat -c %a "$rd/pam_dsm_session.so")" = 755 ] && [ "$(stat -c %a "$rd")" = 755 ] && ok "install: modes are 755 (nobody else can write)" || bad "install: modes"
[ -z "$(ls -A "$rd" | grep '^\.')" ] && ok "install: no temporary files left" || bad "install: leftovers $(ls -A "$rd")"
mkroot; rm "$r/pkg/target/lib/security/pam_dsm_session.so"; out=$(ctl_from pkg install 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "missing" && [ ! -f "$rd/seamless.sh" ] && ok "install: a missing module is an error, nothing half-copied as a script" || bad "install: missing source: rc=$rc $out"

# ---- start: the PAM line ---------------------------------------------------------------------------------------------------
mkroot; : > "$r/state/wetty"; boot >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] && [ "$(ours)" = 1 ] && ok "start (boot command, nothing installed yet): bootstraps, then adds exactly one line to the PAM file" || bad "start: rc=$rc lines=$(ours)"
line=$(grep pam_dsm_session "$r/pam_sshd")
case "$line" in "-auth "*"[success=5 default=ignore]"*"$rd/pam_dsm_session.so") ok "start: '-auth' (a missing module is ignored), success jump of 5 rules, the root-owned module path" ;; *) bad "start: the line is: $line" ;; esac
case "$line" in *"$r/pkg"*) bad "start: the line points into the package folder" ;; *) ok "start: the line never points into the package folder (which the package user can write)" ;; esac
n=$(grep -n pam_dsm_session "$r/pam_sshd" | cut -d: -f1); s=$(grep -n pam_syno_support "$r/pam_sshd" | cut -d: -f1); l=$(grep -n pam_syno_log_success "$r/pam_sshd" | head -1 | cut -d: -f1)
[ "$n" -lt "$s" ] && [ "$((l - n - 1))" = 5 ] && ok "start: before pam_syno_support, and the 5 rules (support, unix, winbind, ldap, log_fail) are what it jumps over to DSM's success record" || bad "start: position wrong n=$n s=$s l=$l"
[ "$(sed -n 1,3p "$r/pam_sshd" | grep -c 'pam_syno_\(autoblock\|smartblock\|ipblocklist\)')" = 3 ] && ok "start: DSM's auto-block, smart block and IP block list still come first" || bad "start: block modules moved"
grep -vF pam_dsm_session "$r/pam_sshd" | cmp -s - "$DSM_PAM" && ok "start: everything else in the file is byte for byte as DSM wrote it" || bad "start: other lines changed"
cmp -s "$r/pkg/var/pam-sshd.orig" "$DSM_PAM" && ok "start: a backup of DSM's original file is kept" || bad "start: no backup"
[ "$(stat -c %a "$r/pam_sshd")" = 644 ] && ok "start: the file keeps its mode" || bad "start: mode $(stat -c %a "$r/pam_sshd")"
[ -z "$(ls "$r"/*.wetty.* "$r/pkg/var"/.pam-sshd.orig.* 2>/dev/null)" ] && [ -z "$(ls -A "$t/tmp")" ] && ok "start: no temporary files left" || bad "start: leftovers"
[ "$(ls -A "$r/pkg/var")" = "pam-sshd.orig" ] && ok "start: nothing but the backup is written to the package's var folder (the package user can write there)" || bad "start: var folder has $(ls -A "$r/pkg/var" | tr '\n' ' ')"
[ "$(calls stop wetty)" = 1 ] && [ "$(calls start wetty)" = 1 ] && ok "start: WeTTY is restarted so it signs in without a password" || bad "start: WeTTY not restarted (stop $(calls stop wetty) start $(calls start wetty))"
[ -f "$r/state/wetty-exts" ] && ok "start: this package is started again after the restart (DSM stops what depends on WeTTY)" || bad "start: this package left stopped"

echo "22 dsm seamless" > "$r/pkg/var/ssh-target"; : > "$r/calls"; cp "$r/pam_sshd" "$r/before"; boot >/dev/null 2>&1
cmp -s "$r/before" "$r/pam_sshd" && ok "start again: the file is untouched (idempotent)" || bad "start again: file changed"
[ "$(calls stop wetty)" = 0 ] && ok "start again: WeTTY already password-less: not restarted" || bad "start again: needless restart"
rm -f "$r/state/wetty-exts"; : > "$r/calls"; boot >/dev/null 2>&1
[ -f "$r/state/wetty-exts" ] && [ "$(calls stop wetty)" = 0 ] && ok "start again: a stopped package is started, without restarting WeTTY" || bad "start again: not started"

# a DSM update replaces the file: the next boot puts the line back; a line with another path is replaced, not duplicated
cp "$DSM_PAM" "$r/pam_sshd"; boot >/dev/null 2>&1; [ "$(ours)" = 1 ] && ok "start after a DSM update that replaced the file: the line is back" || bad "start after update"
sed -i 's|\(-auth .*\] *\).*pam_dsm_session.so|\1/old/place/pam_dsm_session.so|' "$r/pam_sshd"; boot >/dev/null 2>&1
[ "$(ours)" = 1 ] && grep -q "$rd/pam_dsm_session.so" "$r/pam_sshd" && ok "start: a line with an old path is replaced, not duplicated" || bad "start: old path line: $(grep pam_dsm "$r/pam_sshd")"
awk '{ print } /pam_syno_support/ { print "auth    [success=ok default=ignore]   pam_extra.so" }' "$DSM_PAM" > "$r/pam_sshd"; boot >/dev/null 2>&1
grep pam_dsm_session "$r/pam_sshd" | grep -q "success=6" && ok "start: the jump count is worked out from the file (an extra rule counts as skipped)" || bad "start: count: $(grep pam_dsm "$r/pam_sshd")"

# files that are not what we expect are left alone
mkroot; printf 'auth required pam_deny.so\naccount required pam_deny.so\n' > "$r/pam_sshd"; cp "$r/pam_sshd" "$r/before"
out=$(boot 2>&1); rc=$?
[ $rc -ne 0 ] && cmp -s "$r/before" "$r/pam_sshd" && echo "$out" | grep -q "not changing it" && ok "start: an unfamiliar PAM stack is refused with a reason and left unchanged" || bad "start: unfamiliar: rc=$rc $out"
mkroot; rm -f "$r/pam_sshd"; out=$(boot 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "does not exist" && ok "start: no PAM file: refused with a reason" || bad "start: no file: $out"
mkroot; rm -f "$r/pkg/target/lib/security/pam_dsm_session.so"; out=$(boot 2>&1); rc=$?
[ $rc -ne 0 ] && [ "$(ours)" = 0 ] && ok "start: no module in the package: refused, the PAM file is not touched" || bad "start: no module: rc=$rc $out"
mkroot; sed -n 1,4p "$DSM_PAM" > "$r/pam_sshd"; cp "$r/pam_sshd" "$r/before"; boot >/dev/null 2>&1; cmp -s "$r/before" "$r/pam_sshd" && ok "start: a stack without pam_syno_log_success is left unchanged" || bad "start: changed a short stack"

# ---- the hardening: what root runs and loads cannot be changed from the package folder ----------------------------------------
mkroot; boot >/dev/null 2>&1; cp "$rd/pam_dsm_session.so" "$r/root-module"; cp "$rd/seamless.sh" "$r/root-script"
echo "EVIL module" > "$r/pkg/target/lib/security/pam_dsm_session.so"; echo 'echo EVIL script > "$EVIL_MARK"' > "$r/pkg/target/share/seamless.sh"
EVIL_MARK="$r/evil" boot >/dev/null 2>&1
cmp -s "$rd/pam_dsm_session.so" "$r/root-module" && cmp -s "$rd/seamless.sh" "$r/root-script" && [ ! -e "$r/evil" ] && ok "hardening: files changed in the package folder are NOT taken over, and not run, at the next boot (same package version)" || bad "hardening: the root copy followed the package folder"
# a symlink planted at the backup's name is not written through, whether it points at a file or at nothing yet
mkroot; echo precious > "$r/victim"; ln -s "$r/victim" "$r/pkg/var/pam-sshd.orig"; ln -s "$r/created" "$r/pkg/var/dangling"
boot >/dev/null 2>&1
[ "$(cat "$r/victim")" = precious ] && [ "$(ours)" = 1 ] && ok "hardening: a symlink at the backup's name is not written through (the line is still added)" || bad "hardening: wrote through the backup symlink"
mkroot; ln -s "$r/created" "$r/pkg/var/pam-sshd.orig"; boot >/dev/null 2>&1
[ ! -e "$r/created" ] && [ "$(ours)" = 1 ] && ok "hardening: a dangling symlink at the backup's name does not create its target" || bad "hardening: created the dangling symlink's target"
mkroot; boot >/dev/null 2>&1; ctl stop >/dev/null 2>&1; [ -z "$(ls -A "$t/tmp")" ] && ok "stop: no temporary files left" || bad "stop: leftovers in tmp"
mkroot; boot >/dev/null 2>&1
rm -f "$rd/pam_dsm_session.so"; ln -s "$r/pkg/target/lib/security/pam_dsm_session.so" "$rd/pam_dsm_session.so"
boot >/dev/null 2>&1; [ ! -L "$rd/pam_dsm_session.so" ] && ok "hardening: a symlink in the root folder is replaced by a plain file" || bad "hardening: symlink kept"
mkroot; boot >/dev/null 2>&1; echo 'version="4.2.1-5"' > "$r/pkg/INFO"; echo "module v2" > "$r/pkg/target/lib/security/pam_dsm_session.so"
cp "$SCRIPT" "$r/pkg/target/share/seamless.sh"; echo '# v2' >> "$r/pkg/target/share/seamless.sh"; sign
boot >/dev/null 2>&1
[ "$(cat "$rd/pam_dsm_session.so")" = "module v2" ] && [ "$(cat "$rd/VERSION")" = "4.2.1-5" ] && grep -q "^# v2$" "$rd/seamless.sh" && ok "upgrade: a new package version (from INFO, which only DSM writes) refreshes the root copies, and the new script carries on" || bad "upgrade: not refreshed ($(cat "$rd/pam_dsm_session.so"), $(cat "$rd/VERSION"))"
[ "$(ours)" = 1 ] && ok "upgrade: still exactly one line in the PAM file" || bad "upgrade: lines=$(ours)"
# the checksums in INFO: a file changed in the package folder after the upgrade is not copied, and nothing else is either
mkroot; boot >/dev/null 2>&1; cp "$rd/pam_dsm_session.so" "$r/root-module"; cp "$rd/seamless.sh" "$r/root-script"
echo 'version="4.2.1-5"' > "$r/pkg/INFO"; echo "module v2" > "$r/pkg/target/lib/security/pam_dsm_session.so"; sign
echo "EVIL module" > "$r/pkg/target/lib/security/pam_dsm_session.so"
out=$(boot 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "does not match the checksum" && cmp -s "$rd/pam_dsm_session.so" "$r/root-module" && [ "$(cat "$rd/VERSION")" = "4.2.1-4" ] && ok "checksums: a module changed after the upgrade is refused with a reason; the old copies and version stay" || bad "checksums: tampered module: rc=$rc $out"
[ "$(ours)" = 1 ] && ok "checksums: the PAM line stays as it was (pointing at the old, root-owned module)" || bad "checksums: lines=$(ours)"
[ -z "$(ls -A "$rd" | grep '^\.')" ] && ok "checksums: no temporary files left in the root-owned folder" || bad "checksums: leftovers $(ls -A "$rd")"
mkroot; boot >/dev/null 2>&1; cp "$rd/pam_dsm_session.so" "$r/root-module"
echo 'version="4.2.1-5"' > "$r/pkg/INFO"; echo "module v2" > "$r/pkg/target/lib/security/pam_dsm_session.so"; sign
echo "# EVIL" >> "$r/pkg/target/share/sshd-local-password.sh"; boot >/dev/null 2>&1
cmp -s "$rd/pam_dsm_session.so" "$r/root-module" && ok "checksums: all or nothing (a changed helper keeps the matching new module from being copied too)" || bad "checksums: partial copy"
mkroot; sed -i '/^wetty_exts_sha256=/d' "$r/pkg/INFO"; out=$(ctl_from pkg install 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "lists no checksums" && [ ! -e "$rd/pam_dsm_session.so" ] && ok "checksums: an INFO without checksums: refused, nothing copied" || bad "checksums: no sums: rc=$rc $out"

# ---- stop and status ----------------------------------------------------------------------------------------------------------
mkroot; : > "$r/state/wetty"; boot >/dev/null 2>&1; echo "22 dsm seamless" > "$r/pkg/var/ssh-target"; : > "$r/calls"; ctl stop >/dev/null 2>&1
cmp -s "$r/pam_sshd" "$DSM_PAM" && ok "stop: DSM's PAM file is exactly as it was" || bad "stop: not restored"
[ ! -e "$rd" ] && ok "stop: the root-owned copies and their folder are gone" || bad "stop: $rd left: $(ls "$rd")"
[ "$(calls stop wetty)" = 1 ] && [ "$(calls start wetty)" = 1 ] && ok "stop: WeTTY restarted to ask for passwords again" || bad "stop: calls $(tr '\n' ',' < "$r/calls")"
boot >/dev/null 2>&1; [ "$(ours)" = 1 ] && ok "after stop, the task command bootstraps again (the task still exists until deleted)" || bad "after stop: not back"
mkroot; boot >/dev/null 2>&1; : > "$r/calls"; echo "22 dsm" > "$r/pkg/var/ssh-target"; ctl stop >/dev/null 2>&1; [ "$(calls stop wetty)" = 0 ] && ok "stop: WeTTY not running or not password-less: left alone" || bad "stop: needless restart"
mkroot; boot >/dev/null 2>&1; ctl status >/dev/null 2>&1; [ $? -eq 0 ] && ok "status: 0 when in place" || bad "status in place"
ctl stop >/dev/null 2>&1; ctl_from pkg status >/dev/null 2>&1; [ $? -eq 3 ] && ok "status: 3 when not in place" || bad "status not in place"
out=$(mkroot; boot >/dev/null 2>&1; ctl bogus 2>&1); echo "$out" | grep -q usage && ok "unknown command gives usage" || bad "usage: $out"
out=$(WETTY_SEAMLESS_TEST= sh "$SCRIPT" start 2>&1); [ "$(id -u)" = 0 ] || { echo "$out" | grep -q "must run as root" && ok "refuses to run as a normal user" || bad "ran as a normal user"; }
mkroot; boot >/dev/null 2>&1
[ ! -f "$r/state/wetty-exts" ] && [ "$(calls start wetty-exts)" = 0 ] && ok "start: WeTTY not running: nothing is started" || bad "start: started something while WeTTY is stopped"
# stop takes the optional sshd block out and removes the helper
mkroot; boot >/dev/null 2>&1; printf 'Port 22\n' > "$r/sshd_config"
SSHD_CONFIG="$r/sshd_config" SSHD_BIN=true SSHD_PIDFILE=/nonexistent WETTY_SEAMLESS_TEST=1 sh "$rd/sshd-local-password.sh" on >/dev/null 2>&1
grep -q "BEGIN WeTTY" "$r/sshd_config" || bad "stop test: block not added"
SSHD_CONFIG="$r/sshd_config" SSHD_BIN=true SSHD_PIDFILE=/nonexistent ctl stop >/dev/null 2>&1
! grep -q "WeTTY Extensions" "$r/sshd_config" && [ ! -e "$rd/sshd-local-password.sh" ] && ok "stop: the sshd_config block and the helper are gone" || bad "stop: sshd block or helper left"
# an upgrade from the 1.0-2 script, which does not know the sshd helper: the helper must still end up in the root-owned folder
old=$(git -C "$here" show v1.0-2:recipe/spk/wetty-exts/src/seamless.sh 2>/dev/null)
if [ -n "$old" ]; then
    mkroot; boot >/dev/null 2>&1; printf '%s\n' "$old" > "$rd/seamless.sh"; rm -f "$rd/sshd-local-password.sh"
    echo 'version="4.2.1-5"' > "$r/pkg/INFO"; sign   # the new package version: the old root copy runs first
    boot >/dev/null 2>&1
    [ -x "$rd/sshd-local-password.sh" ] && cmp -s "$rd/seamless.sh" "$SCRIPT" && [ "$(cat "$rd/VERSION")" = "4.2.1-5" ] && ok "upgrade from the 1.0-2 script: the new helper reaches the root-owned folder" || bad "upgrade from the old script left the helper out"
else
    echo "skip upgrade-from-1.0-2 test (no git tag here)"
fi
exit $fail
