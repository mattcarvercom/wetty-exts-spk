<p align="center"><img src="icon.svg" width="96" alt="WeTTY Extensions icon"></p>

# WeTTY Extensions Edge for DSM

> **This is the edge build** (package `wetty-exts-edge`). It works with [WeTTY Edge](https://github.com/mattcarvercom/wetty-spk) (`wetty-edge`), not with the SynoCommunity WeTTY, and it replaces the earlier WeTTY Extensions: install only one of them.

> **Install from the package source:** [mattcarvercom.github.io/packages](https://mattcarvercom.github.io/packages/) has the setup steps and every package, with update notices in Package Center.

Optional extras for the [WeTTY](https://github.com/mattcarvercom/wetty-spk) package, a web terminal as a DSM desktop window. This first release adds **password-less sign-in**: the WeTTY window opens your shell with the DSM session you already have, without asking for your password again. Without this package WeTTY asks for your password at the SSH prompt, as always.

It is a separate package on purpose. It adds a PAM module that DSM's SSH server loads as root, and two root Task Scheduler tasks. That is a different level of trust from a web terminal, so you choose it separately, and WeTTY is the same with or without it.

## Requirements

- DSM 7.2 or newer (x64, aarch64, armv7; the same CPUs as WeTTY).
- **WeTTY Edge** (`wetty-edge`), from the same package source. Package Center checks this dependency for you.
- DSM's SSH service enabled, with password login on. WeTTY types the session proof at ssh's password prompt, so sshd must offer password authentication to the local connection. If password login is off in sshd, nothing breaks: WeTTY asks for your password or key as before. To keep it off for everyone else and allow it only from the NAS itself, run `/usr/local/lib/wetty-exts/sshd-local-password.sh on` as root, for DSM's sshd and the OpenSSH package's ([details](recipe/docs/packages/wetty-exts.md#if-password-login-is-switched-off-in-sshd)).

## OpenSSH package

Works with DSM's own SSH service today. For the SynoCommunity OpenSSH package's sshd (the quantum-resistant one, [#7872](https://github.com/SynoCommunity/spksrc/pull/7872)) the sign-in is planned: that package has to be built with PAM so it can load DSM's modules, see [the documentation](recipe/docs/packages/wetty-exts.md#the-openssh-package). Until then WeTTY asks for the password there, as before. `sshd-local-password.sh` (see Requirements) already handles that package's password-off default.

## Install and set up

1. Install **WeTTY Extensions Edge** from Package Center (or download the `.spk` from [Releases](https://github.com/mattcarvercom/wetty-exts-spk/releases) for Manual Install).
2. DSM does not let a package run anything as root or change DSM's own files, and `/etc/pam.d/sshd` is one of them. So the last page of the install wizard creates two **Task Scheduler** tasks run by root, `wetty-exts-bootup` and `wetty-exts-shutdown`. Type your DSM password there once, as DSM asks for any root task. The wizard runs the boot-up task right away; WeTTY restarts once and from then on opens your shell without a password prompt.

The tasks are made with SynoCommunity's spksrc framework ([#7899](https://github.com/SynoCommunity/spksrc/pull/7899)): each task's command is the script's own text, kept by Task Scheduler, so root never runs a file from the package folder. The password goes only to DSM. Untick the box and the next page shows how to create the tasks by hand. Upgrades update the tasks and apply the new version at once. Something went wrong? [The documentation](recipe/docs/packages/wetty-exts.md#if-the-setup-was-forgotten-mangled-or-missed) has the checks. Every failure is harmless: WeTTY just asks for the password.

Prefer to do it by hand, or installed the OpenSSH package after this one? The documentation has [the commands and manual steps](recipe/docs/packages/wetty-exts.md#manual-setup-and-commands) and [what to run after installing OpenSSH](recipe/docs/packages/wetty-exts.md#installing-the-openssh-package-later).

**Upgrading from 1.0-5 or earlier:** the boot-up task you created by hand is deleted automatically if its command is unchanged. If you changed it, the log says so; delete it in Task Scheduler.

## How it stays safe

- **Only your own live DSM session.** WeTTY's gate verifies the DSM session with Synology's own `authenticate.cgi`, and hands the proof to the SSH sign-in only for the user named at the prompt, only while that user has a terminal window open. The PAM module asks DSM again at login.
- **Only from this NAS.** The module accepts the proof only from 127.0.0.1 or ::1, so a stolen DSM session cannot be turned into a shell from another computer. It is not a wall against something already running on the NAS: another user's program, a container on the host network, or an SSH user allowed to forward ports reaches sshd from 127.0.0.1 too. That still needs the cookie and token of a live DSM session, which only the WeTTY gate and the SSH sign-in handle.
- **Root runs only root-owned code.** The task's own text is its command, kept by Task Scheduler. It copies the module and its scripts into `/usr/local/lib/wetty-exts` (root-only), each only if the copy matches the SHA-256 the package lists in DSM's root-owned `INFO`, and runs from there; a file in the package folder is never run as root.
- **DSM's rules still apply.** The PAM line goes after DSM's auto-block, smart block and IP block list rules, and jumps to DSM's success record, so Log Center still shows the login. A refused attempt shows as a failed SSH login.
- **Nothing is changed if the PAM file does not look like DSM's**, and the line starts with `-`, so a missing module is skipped and normal logins are unaffected.

Details, logs and undo: [documentation](recipe/docs/packages/wetty-exts.md).

## Undo

Uninstall the package. The uninstall wizard runs the shutdown task, which removes the PAM line and the copies (WeTTY restarts and asks for the password again), then deletes both tasks.

## Build from source

The package is a [SynoCommunity spksrc](https://github.com/SynoCommunity/spksrc) recipe (`recipe/cross/wetty-exts` and `recipe/spk/wetty-exts`); the C sources are in `src/`, with tests in `src/test` and `test`.

```sh
sudo apt-get install libpam0g-dev
src/test/run-tests.sh && bash src/test/sshpass-tests.sh && bash test/seamless-root.test.sh && bash test/task.test.sh

git clone https://github.com/SynoCommunity/spksrc && cd spksrc
git checkout <SPKSRC_REF from .github/workflows/build.yml>
cp -r ../wetty-exts-spk/recipe/cross/wetty-exts cross/ && cp -r ../wetty-exts-spk/recipe/spk/wetty-exts spk/
../wetty-exts-spk/recipe/seed-source.sh .
docker run --rm -v "$PWD:/spksrc" -w /spksrc/spk/wetty-exts ghcr.io/synocommunity/spksrc:latest make arch-x64-7.2
```

## License

MIT, see [LICENSE](LICENSE).
