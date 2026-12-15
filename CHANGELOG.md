# Changelog

## 1.0-1

First edge release, as the package `wetty-exts-edge`: password-less sign-in for WeTTY Edge (`wetty-edge`), through DSM's sshd or the SynoCommunity OpenSSH package. It replaces the earlier WeTTY Extensions, whose releases are no longer published (Package Center refuses to install both). The version numbers below belong to the earlier package.

## Before wetty-exts-edge (the package `wetty-exts`)

### 1.0-7

- `sshd-local-password.sh` finds the OpenSSH package's sshd again. The newer package keeps its pid file in `var/etc/sshd.pid` (it was `var/sshd.pid`); the script now tries both and, when neither names a running sshd, finds the listener by its binary. Before, it wrote the block but said "sshd is not running" and did not reload, so the local password sign-in kept failing until sshd was restarted by hand. The reload never ends open sessions.

### 1.0-6

- The install and upgrade wizards create the root tasks themselves, with SynoCommunity's spksrc framework for scheduled tasks ([#7899](https://github.com/SynoCommunity/spksrc/pull/7899)): `wetty-exts-bootup` and `wetty-exts-shutdown`, with the DSM password typed once. The four manual Task Scheduler steps are gone. Untick the box and the next page shows how to create them by hand.
- Root no longer runs any file from the package folder. Each task's command is the script's own text (`wetty-exts-task.sh`), kept by Task Scheduler. It copies the files only if they match the checksums in DSM's root-owned `INFO`, then runs the root-owned copy.
- Upgrades apply at once: the upgrade wizard updates the tasks and runs the boot-up task, which waits for the new version to be installed.
- Uninstalling undoes the setup: the uninstall wizard runs the shutdown task (removes the PAM line, the copies and the sshd block of `sshd-local-password.sh`), then deletes both tasks. At a normal NAS shutdown that task changes nothing: it waits for the uninstall to remove the package before it undoes anything.
- At boot, when the boot-up task runs before DSM has started WeTTY, it waits for WeTTY and then starts WeTTY Extensions, which DSM does not start by itself.
- The tasks log to `/var/log/packages/wetty-exts.log`.
- From 1.0-5 or earlier: the boot-up task created by hand is deleted automatically, under any name, if its command is exactly the documented one. A changed one is kept and the log says so; delete it yourself.
- WeTTY is restarted only once, not at every boot, when the sshd it signs in to cannot take the DSM session (the OpenSSH package's sshd built without PAM).
- The tasks run one at a time (`flock`), and the docs keep the manual steps and commands, including what to run after installing the OpenSSH package later.

### 1.0-5

Security hardening from a review. None of these could be reached from the network.

- The root task copies the module and its scripts only if each matches the SHA-256 listed in the package's `INFO`, which DSM keeps root-owned and replaces on upgrade. Before, a file changed in the package folder between an upgrade and the task's next run would have been copied and run as root. The first upgrade to 1.0-5 is still copied by the 1.0-4 script, which has no check.
- The root task no longer writes its working files in the package's var folder, which the package user can write: they are in a private `mktemp` folder, and the backup of `/etc/pam.d/sshd` is renamed into place so a symlink at its name is never written through.
- `sshd-local-password.sh` no longer runs the OpenSSH package's `sshd` as root (that binary belongs to the package's user): for that sshd it checks that only its block changed. It reloads an sshd only when the process in the pid file is really that sshd.
- A session proof the PAM module refuses goes on to the rest of DSM's sign-in stack as `DSM1|denied`, so `pam_winbind` and `pam_ldap` never send the DSM session cookie and token to a directory server as a wrong password. The failed login is still recorded.
- The PAM module closes every inherited descriptor before it runs `authenticate.cgi`, not only those below 64.
- Documentation: what the loopback-only rule does and does not protect against, and the proof format of WeTTY 4.2.1-5 (the session cookie only; older WeTTY versions keep working).

### 1.0-4

- Fixed: when an upgrade adds a file (1.0-3 added the sshd helper), it now reaches the root-owned folder. The copy that was running before the upgrade copied only the files it knew of, so the helper was missing after upgrading from 1.0-1 or 1.0-2. Fresh installs were not affected.
- `sshd-local-password.sh` now covers both sshds: DSM's and the SynoCommunity OpenSSH package's (`on`, `off`, `status`, with `dsm` or `openssh` to pick one; without a name every sshd it finds). It checks the result with that sshd's own `sshd -t` and keeps the owner and mode of the file. Tested with DSM 7.4.1's sshd and the OpenSSH package 10.6p2 built from SynoCommunity/spksrc#7872.
- Documentation corrected: saving the SSH settings in DSM's Control Panel does not remove the sshd block (DSM edits its `sshd_config` in place; checked by switching SSH off and on and by saving the cipher list). The OpenSSH section now says what that package does and does not provide yet.
- The install and uninstall wizards mention the helper, in all nine languages.

### 1.0-3

- New helper `sshd-local-password.sh` (on, off, status): for sshd set to `PasswordAuthentication no`, allows password authentication for connections from the NAS itself only, so the password-less sign-in works while password login stays off for everyone else. Tested with password login off on DSM 7.4.1. Uninstalling removes what it added.

### 1.0-2

- Fixed: now and then the sign-in fell back to the password prompt. The helper that types the session proof waits briefly for the WeTTY gate to answer, and a window resize arriving in that moment cut the wait short, so it looked as if the gate had said nothing. The wait is now resumed after such an interruption.
- Package Center shows the package as running after WeTTY restarts. DSM stops the packages that depend on WeTTY whenever WeTTY stops and does not start them again, so the package showed as stopped after the setup task restarted WeTTY (the sign-in itself was never affected: WeTTY only looks for this package's files). The task now starts the package again, and so does every later run of it, including the one at boot. If you stop and start WeTTY yourself in Package Center, the package stays stopped until the task runs again (the next boot, or select the task and click Run).

### 1.0-1

First release. Password-less sign-in for the [WeTTY](https://github.com/mattcarvercom/wetty-spk) package (4.2.1-3 or newer): the WeTTY window opens your shell with the DSM session you already have, without asking for your password again.

- A PAM module (`lib/security/pam_dsm_session.so`) accepts the proof of a signed-in DSM session as the SSH login: only from 127.0.0.1 or ::1, only for the user that DSM's own `authenticate.cgi` confirms for that session. WeTTY's gate hands the proof to an `sshpass` stand-in (`bin/sshpass`) on a private socket, only for a session DSM confirms is signed in right now and that has a terminal open.
- One Task Scheduler task (boot-up, user root; the install wizard shows it) adds one line to DSM's `/etc/pam.d/sshd` (before DSM's own rules, with a computed jump to DSM's success record; nothing is changed if the file does not look like DSM's) and re-applies it at every boot. DSM asks the administrator for their password when a root task is saved; nothing in this package can do that for you.
- Hardening: root only loads and runs root-owned copies in `/usr/local/lib/wetty-exts`, refreshed only when the package version in DSM's own `INFO` changes. A file changed in the package folder later is never copied and never run as root.
- Works with DSM's own sshd; with the OpenSSH package's sshd when its PAM can use DSM's modules. Without the setup, nothing changes: WeTTY asks for the password.
- Install and uninstall wizards in 9 languages (machine-translated), documentation with recovery steps, and tests: 27 PAM module checks, 14 stand-in checks and 37 root-script checks (run in CI).
