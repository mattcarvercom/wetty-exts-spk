# WeTTY Extensions

Optional extras for the [WeTTY](https://github.com/mattcarvercom/wetty-spk) package. This first release adds **password-less sign-in**: the WeTTY window opens your shell with the DSM session you already have, without asking for your password again.

!!! note "Package Information"
    - **Maintainer**: @mattcarvercom
    - **License**: MIT
    - **Needs**: the WeTTY package, version 4.2.1-3 or newer, and DSM 7.2 or newer

## Requirements

- The [WeTTY](https://github.com/mattcarvercom/wetty-spk) package (4.2.1-3 or newer) and DSM's SSH service (or the OpenSSH package's sshd, see below).
- An administrator who can create one Task Scheduler task (the install wizard shows the steps).
- Why a separate package: it adds a PAM module that DSM's SSH server loads as root, and a root task. Keeping that apart from the
  WeTTY package lets you leave it out; WeTTY itself is the same with or without it.

## What it does

With this package the WeTTY window opens your shell **without asking for your password again**. You are already signed in to DSM;
WeTTY proves that to the SSH server instead of typing a password into it. It is off until you do one setup step (below), and
until then nothing changes: WeTTY asks for your password as before.

It works with **DSM's own SSH service** (the default WeTTY uses). It also works with the **OpenSSH package's sshd** when that
sshd's PAM can use DSM's modules (see *The OpenSSH package* below); if it cannot, WeTTY asks for the password there. Passwords, keys, LDAP and domain accounts keep working exactly as before.

### Setup (once)

The install wizard shows these steps (its translations are machine-translated; corrections by pull request are welcome). DSM 7
does not let a package change DSM's own files, and `/etc/pam.d/sshd` is one of them, so this takes one Task Scheduler task:

1. Open **Control Panel > Task Scheduler > Create > Triggered Task > User-defined script**.
2. **General** tab: name it *WeTTY Extensions*, user **root**, event **Boot-up**.
3. **Task Settings** tab, *Run command* (one line):

    ```
    [ -x /usr/local/lib/wetty-exts/seamless.sh ] || /var/packages/wetty-exts/target/share/seamless.sh install; /usr/local/lib/wetty-exts/seamless.sh start
    ```

4. Save, then select the task and click **Run**. WeTTY restarts (open WeTTY windows end) and from then on signs you in without
   a password prompt. `/var/packages/wetty/var/ssh-target` ends in `seamless` (for example `22 dsm seamless`) when it does.

The task runs at every boot, which also puts the line back after a DSM update replaced `/etc/pam.d/sshd`.

**Why a task, and why DSM asks for your password.** On DSM 7 a package's scripts cannot run as root, and creating a root task is
the one thing DSM guards with a password: when you save it, DSM asks for your DSM password. WeTTY never sees that password and
cannot create the task for you; no package can. That is why this is a step you do yourself in DSM's own dialog.

### If the setup was forgotten, mangled or missed

Every failure here is harmless: WeTTY keeps asking for your password, as it did before. To check where
you are, look at `/var/packages/wetty/var/ssh-target`: it ends in `seamless` (for example `22 dsm seamless`) when the
password-less sign-in is on. If it does not:

| Symptom | Cause and fix |
|---|---|
| You never created the task | Do the steps above. Nothing else is needed. |
| The task exists but you never clicked **Run** | It runs at the next boot; or select it and click **Run** now. |
| The command was pasted with a line break, smart quotes or a missing part | Task Scheduler runs it as is, so it fails. Edit the task, replace the *Run command* with the one-line command above (copy it from this page, not from a chat or an email), save and **Run** it. **Action > View result** shows what it printed. |
| The task's user is not **root** | The script stops with "must run as root" and changes nothing. Edit the task and set user **root**. |
| The task is unchecked (disabled) | Tick it in the list, then **Run**. |
| It worked, then stopped after a DSM update | The update replaced `/etc/pam.d/sshd`. Select the task and click **Run**, or reboot; the boot task puts the line back. |
| You are not sure what state it is in | As root: `/usr/local/lib/wetty-exts/seamless.sh status` prints *in place* or *not in place*. If that file does not exist, the task has not run successfully yet. |

Running the task again is always safe: it changes nothing when everything is already in place, and a `/etc/pam.d/sshd` that does
not look like DSM's is left untouched. To remove it all, see *Undo* below.

### What the task does, and why it is safe to run as root

- It copies two files, the PAM module and its own script, to **`/usr/local/lib/wetty-exts`, a folder only root can write**, and adds
  **one line** to DSM's `/etc/pam.d/sshd` that names that copy:

    ```
    -auth   [success=5 default=ignore]    /usr/local/lib/wetty-exts/pam_dsm_session.so
    ```

  The leading `-` makes a missing module a no-op. The jump count is worked out from the file, so it follows DSM's layout. The
  line goes before DSM's own sign-in rules and jumps, on success, to DSM's success record. DSM's auto-block, smart block and IP
  block list rules come first and still apply. If the file does not look like DSM's (no `pam_unix` or no `pam_syno_log_success`
  rule in its auth part) nothing is changed. The first time, a copy of the original is kept in
  `/var/packages/wetty-exts/var/pam-sshd.orig`.
- **Why a copy:** the package's own files are owned by DSM's package system, not by root. If sshd (root) loaded the module from
  the package folder, or Task Scheduler ran the script from there, anyone who could write there could get root. The copies are made only by an administrator's actions: by the first run of the task, and again
  only when the package version in DSM's own `INFO` file changes (an upgrade). A file changed in the package folder later is
  never copied and never run as root.
- **Only from this NAS:** the module accepts a session proof only when the connection comes from 127.0.0.1 or ::1, so a stolen
  session cookie cannot be turned into an SSH login from another machine.
- **Only a live session:** see *How it works* below; DSM itself is asked again at login.

### How it works

```
browser --HTTPS--> DSM nginx --> WeTTY gate --> WeTTY --> sshpass stand-in --> ssh --> sshd (DSM's, or the OpenSSH package's)
                                  |                              |                       |
                                  |  proof of your DSM           |                       +-- /etc/pam.d/sshd: DSM's auto-block,
                                  +-- session, only you ---------+                           IP block list, then pam_dsm_session
                                      and only while                                         (asks DSM again), then Log Center
                                      the window is open
```

- The gate already checks, with DSM's own `authenticate.cgi`, that the window belongs to a signed-in DSM user. With the setup it
  also keeps the cookies and token of that session.
- WeTTY (4.2.1-3 or newer) signs in with `sshpass -p <password> ssh ...` when this package is set up, and puts this package's
  `bin` folder first in its PATH, where a small stand-in for `sshpass` is. It ignores the password and, at the password prompt,
  asks the gate, over a private socket only WeTTY's package user can use, for
  the proof of the session of **the user named in the prompt**. The gate answers only when that user has a DSM session that
  **DSM confirms is signed in right now** and a terminal window open.
- That proof is `DSM1|<cookies>|<token>|<your IP>`. The PAM module runs `authenticate.cgi` as root with it and accepts the login
  only if DSM says the session belongs to the user who is logging in.
- The module says "no" to anything that is not a proof and lets the rest of DSM's stack decide, so a normal password login is unchanged.

### Logs

| Where | What you see |
|---|---|
| `/var/packages/wetty/var/wetty.log` | The gate: `proof-grant user=...` and `proof-deny user=... reason=...` (`no-open-terminal`, `signed-out`, `rate-limit`, `dsm-check-failed`). Never the proof, the cookies or the token. |
| Log Center, `/var/log/auth.log`, the journal | A successful login is a normal SSH sign-in. When the gate refuses, the stand-in still sends the SSH server a marked decoy, so Log Center shows *User [name] from [127.0.0.1] failed to log in via [SSH]* (and `auth.log` says `refused: the WeTTY gate has no signed-in DSM session for <name>`); the gate's log has the precise reason. The module's own records: `pam_dsm_session: accepted DSM session for <user>`, and refused logins (`not a DSM session proof`, `a DSM session proof from outside this NAS`, wrong user, wrong session). |

DSM's auto-block does not engage for logins from 127.0.0.1. What protects the sign-in is the gate (no proof without a live DSM
session and an open terminal, at most 30 requests a minute), DSM's own check of the session at login, and the loopback-only rule.

### Undo

1. In Task Scheduler delete the *WeTTY Extensions* task.
2. Run `/usr/local/lib/wetty-exts/seamless.sh stop` as root (the uninstall wizard shows this). It removes the line, deletes the copies
   and restarts WeTTY so it asks for the password again.
3. Uninstall the package if you like.

If you uninstalled first, the line stays in `/etc/pam.d/sshd` but is harmless (it starts with `-`, so a missing module is skipped,
and every login works as before; the module copy stays in `/usr/local/lib/wetty-exts`). To remove it, delete the line containing
`pam_dsm_session.so` from `/etc/pam.d/sshd` and the folder `/usr/local/lib/wetty-exts`, as root.


## Troubleshooting

- **Still asked for a password after the setup:** check `/var/packages/wetty/var/ssh-target`: it should end in `seamless`. If not, is the line in `/etc/pam.d/sshd` (`grep pam_dsm_session /etc/pam.d/sshd`)? Select the Task Scheduler task and click Run. After a DSM update that replaced the file, the task puts the line back at the next boot. WeTTY chooses how it signs in only when it starts, so the task restarts it when this changes. With the OpenSSH package only, see below.
- **The package installs but nothing changes:** it does nothing until the task has run once. See *If the setup was forgotten, mangled or missed*.
- **Package Center shows WeTTY Extensions as stopped:** DSM stops a package when the package it depends on (WeTTY) stops, and does not start it again. The sign-in does not depend on this package running, only on its files. The Task Scheduler task starts it again: select the task and click Run (it also does this at every boot).
- **WeTTY is older than 4.2.1-3:** this package depends on WeTTY 4.2.1-3 or newer and refuses to install otherwise; update WeTTY first.

## If password login is switched off in sshd

The sign-in is typed at the password prompt of the SSH client, so sshd has to offer password authentication to the local connection. If you set `PasswordAuthentication no` in DSM's `/etc/ssh/sshd_config`, WeTTY still works but asks for your password or key. To keep password login off for everyone else and allow it only for connections from the NAS itself (127.0.0.1 and ::1), run this as root (SSH in, then `sudo -i`):

```
/usr/local/lib/wetty-exts/sshd-local-password.sh on
```

It appends a marked block at the end of `/etc/ssh/sshd_config`:

```
Match Address 127.0.0.1,::1
    PasswordAuthentication yes
```

checks the result with `sshd -t` before replacing the file (the old one stays as `sshd_config.wetty-exts.bak`) and only reloads sshd, so running sessions stay connected. `off` removes the block again, `status` tells whether it is there, and uninstalling the package removes it too. Other machines on your network still get no password prompt: tested on DSM 7.4.1, where a LAN client was offered only `publickey` with the block in place. The proof that is typed is only good for a DSM session that is signed in and has a WeTTY window open right now.

DSM rewrites `sshd_config` when you change the SSH settings in Control Panel, which removes the block: run `on` again afterwards. This helper changes DSM's sshd only, not the OpenSSH package's.

## The OpenSSH package

WeTTY signs in to DSM's SSH first, and to the SynoCommunity OpenSSH package's sshd only when DSM's is off. The password-less sign-in works with DSM's sshd. For the OpenSSH package's sshd it needs that package to be built with PAM and to read DSM's `/etc/pam.d/sshd` with DSM's modules reachable (Linux-PAM built with `--enable-securedir=/lib/security`); without that, WeTTY detects it (`libpam` is missing from the sshd binaries) and asks for the password there, as before. Nothing in this package changes that package.

## Architecture Support

| Architecture | DSM 7.2 | Notes |
|-------------|---------|-------|
| x64 | ✓ | Tested |
| aarch64 | ✓ | Builds; untested on hardware |
| armv7 | ✓ | Builds; untested on hardware |
| armv5, PowerPC, i686 | - | No Node.js v22 package for these (so no WeTTY) |

## Getting Help

Open an issue at <https://github.com/mattcarvercom/wetty-exts-spk/issues>.
