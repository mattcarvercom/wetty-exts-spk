#!/bin/sh
# Tests for sshd-local-password.sh: a fake sshd_config, a fake sshd that rejects a marked file, and (when this machine has
# one) the real sshd checking the result with -t.
here=$(cd "$(dirname "$0")" && pwd)
S="$here/../recipe/spk/wetty-exts-edge/src/sshd-local-password.sh"
t=$(mktemp -d) || exit 1
trap 'rm -rf "$t"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
cat > "$t/fakesshd" <<'SH'
#!/bin/sh
# fake "sshd -t -f FILE": refuses a file with the word REJECTME in it
[ "$1" = -t ] && ! grep -q REJECTME "$3"
SH
chmod +x "$t/fakesshd"
orig() { printf 'PasswordAuthentication no\nUsePAM yes\nSubsystem\tsftp\t/usr/lib/openssh/sftp-server\nMatch User root\n\tAllowTcpForwarding yes\n' > "$t/conf"; }
run() { SSHD_CONFIG="$t/conf" SSHD_BIN="${SSHD_BIN:-$t/fakesshd}" SSHD_PIDFILE="$t/pid" WETTY_SEAMLESS_TEST=1 sh "$S" "$@"; }

orig; cp "$t/conf" "$t/before"
out=$(run on 2>&1); [ $? -eq 0 ] && ok "on: succeeds" || bad "on: $out"
run status >/dev/null && ok "status: in place after on" || bad "status after on"
[ "$(tail -4 "$t/conf" | head -1)" = "# BEGIN WeTTY Extensions: password authentication for this NAS only" ] && tail -3 "$t/conf" | grep -q "^Match Address 127.0.0.1,::1$" && ok "on: the block is at the very end" || bad "block position: $(tail -5 "$t/conf")"
head -5 "$t/conf" | cmp -s - "$t/before" && ok "on: everything before the block is untouched" || bad "original changed"
cmp -s "$t/conf.wetty-exts.bak" "$t/before" && ok "on: the old file is kept as .bak" || bad "no backup"
out=$(run on 2>&1); [ "$(grep -c BEGIN "$t/conf")" = 1 ] && ok "on twice: still one block" || bad "on twice: $out"
run off >/dev/null 2>&1; cmp -s "$t/conf" "$t/before" && ok "off: the file is exactly as before" || bad "off: $(diff "$t/before" "$t/conf")"
run status >/dev/null 2>&1; [ $? -eq 3 ] && ok "status: 3 when not in place" || bad "status not in place"

# no newline at the end of the file
printf 'UsePAM yes' > "$t/conf"; run on >/dev/null 2>&1
grep -qx "UsePAM yes" "$t/conf" && grep -qx "# BEGIN WeTTY Extensions: password authentication for this NAS only" "$t/conf" && ok "on: a file without a final newline keeps its last line intact" || bad "newline: $(cat "$t/conf")"

# sshd refuses the result: nothing changes
printf 'REJECTME\n' > "$t/conf"; cp "$t/conf" "$t/before"
out=$(run on 2>&1); [ $? -ne 0 ] && cmp -s "$t/conf" "$t/before" && ls "$t" | grep -qv 'conf.wetty-exts\.[0-9]' && ok "refused by sshd -t: nothing is changed" || bad "refused case: $out"
[ -z "$(ls "$t" | grep 'conf\.wetty-exts\.[0-9]')" ] && ok "refused: no temporary file left" || bad "temp file left"

# reload: SIGHUP only to a process that runs this sshd's binary (a small program that sleeps stands in: it ends on SIGHUP)
printf '#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n' > "$t/sshdbin.c"
cc -o "$t/sshdbin" "$t/sshdbin.c" || { echo "FAIL cannot build the stand-in sshd (needs cc)"; exit 1; }
orig; printf 'Port 22022\n' > "$t/oconf"; "$t/sshdbin" 30 & p=$!; echo $p > "$t/opid"; sleep 0.2
out=$(OPENSSH_CONFIG="$t/oconf" OPENSSH_SSHD="$t/sshdbin" OPENSSH_PIDFILE="$t/opid" run on openssh 2>&1); sleep 0.3
! kill -0 $p 2>/dev/null && echo "$out" | grep -q "sshd reloaded" && ok "on: the sshd named in the pid file is reloaded (SIGHUP) when it runs that sshd's binary" || bad "no reload: $out"
wait $p 2>/dev/null
# the OpenSSH package moved its pid file (var/sshd.pid -> var/etc/sshd.pid): either place works, and with no pid file the listener is found by its binary
orig; printf 'Port 22022\n' > "$t/oconf"; "$t/sshdbin" 30 & p=$!; echo $p > "$t/opid2"; sleep 0.2
out=$(OPENSSH_CONFIG="$t/oconf" OPENSSH_SSHD="$t/sshdbin" OPENSSH_PIDFILE="$t/missing-old $t/opid2" run on openssh 2>&1); sleep 0.3
! kill -0 $p 2>/dev/null && echo "$out" | grep -q "sshd reloaded" && ok "on: the pid file may be at either of two places" || bad "second pid file place: $out"
wait $p 2>/dev/null
orig; printf 'Port 22022\n' > "$t/oconf"; "$t/sshdbin" 30 & p=$!; sleep 0.2
out=$(OPENSSH_CONFIG="$t/oconf" OPENSSH_SSHD="$t/sshdbin" OPENSSH_PIDFILE="$t/no-pid-1 $t/no-pid-2" run on openssh 2>&1); sleep 0.3
! kill -0 $p 2>/dev/null && echo "$out" | grep -q "sshd reloaded" && ok "on: no pid file at all: the listener is found by running the sshd binary" || bad "no pid file: $out"
wait $p 2>/dev/null
orig; sh -c 'trap "echo hup > '"$t"'/got" HUP; while :; do sleep 0.1; done' & p=$!; echo $p > "$t/pid"; sleep 0.3
out=$(run on 2>&1); sleep 0.3
[ ! -f "$t/got" ] && echo "$out" | grep -q "was not signaled" && ok "on: a pid file naming some other process: it is not signaled, and the reason is printed" || bad "signaled a stranger: $out"
kill $p 2>/dev/null; wait $p 2>/dev/null
orig; printf '1; touch %s/x\n' "$t" > "$t/pid"; out=$(run on 2>&1); [ ! -e "$t/x" ] && echo "$out" | grep -q "not running" && ok "on: a pid file with junk in it is not used" || bad "junk pid: $out"

# the OpenSSH package's sshd binary is never run (it belongs to that package's user); its change is checked instead
cat > "$t/osshd" <<SH
#!/bin/sh
: > "$t/osshd-ran"
SH
chmod +x "$t/osshd"
orig; printf 'Port 22022\nPasswordAuthentication no\n' > "$t/oconf"; cp "$t/oconf" "$t/obefore"
ossh() { OPENSSH_CONFIG="$t/oconf" OPENSSH_SSHD="$t/osshd" OPENSSH_PIDFILE="$t/nopid" run "$@"; }
out=$(ossh on openssh 2>&1); rc=$?
[ $rc -eq 0 ] && [ ! -e "$t/osshd-ran" ] && grep -q "BEGIN WeTTY" "$t/oconf" && ok "on openssh: the block is added without running that package's sshd" || bad "on openssh: rc=$rc ran=$([ -e "$t/osshd-ran" ] && echo yes) $out"
ossh off openssh >/dev/null 2>&1; [ ! -e "$t/osshd-ran" ] && cmp -s "$t/oconf" "$t/obefore" && ok "off openssh: taken out exactly, without running that package's sshd" || bad "off openssh"

# two sshds: DSM's and the OpenSSH package's, each with its own file, binary and pid file
orig; printf 'Port 22022\nPasswordAuthentication no\nKexAlgorithms mlkem768x25519-sha256\n' > "$t/oconf"; chmod 640 "$t/oconf"
cp "$t/conf" "$t/before"; cp "$t/oconf" "$t/obefore"
both() { OPENSSH_CONFIG="$t/oconf" OPENSSH_SSHD="$t/fakesshd" OPENSSH_PIDFILE="$t/opid" run "$@"; }
out=$(both on 2>&1); [ $? -eq 0 ] && grep -q "BEGIN WeTTY" "$t/conf" && grep -q "BEGIN WeTTY" "$t/oconf" && ok "on, no name: both sshd configurations get the block" || bad "both: $out"
[ "$(stat -c %a "$t/oconf")" = 640 ] && ok "the mode of the file is kept" || bad "mode: $(stat -c %a "$t/oconf")"
both status >/dev/null && ok "status, no name: 0 when both have it" || bad "status both"
both off openssh >/dev/null 2>&1; grep -q "BEGIN WeTTY" "$t/conf" && ! grep -q "BEGIN WeTTY" "$t/oconf" && cmp -s "$t/oconf" "$t/obefore" && ok "off openssh: only that one is taken out, and it is exactly as before" || bad "off openssh"
both status >/dev/null 2>&1; [ $? -eq 3 ] && ok "status, no name: 3 when one is missing" || bad "status one missing"
both off dsm >/dev/null 2>&1; cmp -s "$t/conf" "$t/before" && ok "off dsm: DSM's is exactly as before" || bad "off dsm"
both on openssh >/dev/null 2>&1; grep -q "BEGIN WeTTY" "$t/oconf" && ! grep -q "BEGIN WeTTY" "$t/conf" && ok "on openssh: only the OpenSSH package's" || bad "on openssh"
both off >/dev/null 2>&1
rm -f "$t/oconf"; out=$(both on openssh 2>&1); rc=$?; [ $rc -ne 0 ] && echo "$out" | grep -q "no sshd configuration" && ok "a named sshd without a configuration: says so, nothing is made up" || bad "missing config: $rc $out"
out=$(both on 2>&1); [ $? -eq 0 ] && grep -q "BEGIN WeTTY" "$t/conf" && ok "no name, OpenSSH package has no configuration yet: DSM's only, no error" || bad "no name, no openssh: $out"
out=$(run on nonsense 2>&1); [ $? -eq 2 ] && ok "an unknown name gives usage" || bad "unknown name: $out"

# the real sshd, when there is one
real=$(command -v sshd || ls /usr/sbin/sshd 2>/dev/null)
if [ -n "$real" ]; then
    printf 'PasswordAuthentication no\nUsePAM no\nMatch User root\n\tAllowTcpForwarding yes\n' > "$t/conf"
    SSHD_BIN="$real" run on >/dev/null 2>&1; rc=$?
    # sshd -t needs a host key; without one it fails on the unchanged file as well, so only judge when the plain file passes
    if "$real" -t -f "$t/before" 2>/dev/null; then [ $rc -eq 0 ] && ok "the real sshd accepts the result" || bad "real sshd refused"; else echo "skip real sshd (-t needs host keys here)"; fi
fi
exit $fail
