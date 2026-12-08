#!/bin/sh
# Tests for sshd-local-password.sh: a fake sshd_config, a fake sshd that rejects a marked file, and (when this machine has
# one) the real sshd checking the result with -t.
here=$(cd "$(dirname "$0")" && pwd)
S="$here/../recipe/spk/wetty-exts/src/sshd-local-password.sh"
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

# reload: a live process gets SIGHUP
orig; sh -c 'trap "echo hup > '"$t"'/got" HUP; while :; do sleep 0.1; done' & p=$!; echo $p > "$t/pid"; sleep 0.3
run on >/dev/null 2>&1; sleep 0.5; [ -f "$t/got" ] && ok "on: sshd is reloaded (SIGHUP)" || bad "no reload"
kill $p 2>/dev/null

# the real sshd, when there is one
real=$(command -v sshd || ls /usr/sbin/sshd 2>/dev/null)
if [ -n "$real" ]; then
    printf 'PasswordAuthentication no\nUsePAM no\nMatch User root\n\tAllowTcpForwarding yes\n' > "$t/conf"
    SSHD_BIN="$real" run on >/dev/null 2>&1; rc=$?
    # sshd -t needs a host key; without one it fails on the unchanged file as well, so only judge when the plain file passes
    if "$real" -t -f "$t/before" 2>/dev/null; then [ $rc -eq 0 ] && ok "the real sshd accepts the result" || bad "real sshd refused"; else echo "skip real sshd (-t needs host keys here)"; fi
fi
exit $fail
