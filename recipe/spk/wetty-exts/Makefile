SPK_NAME = wetty-exts
SPK_VERS = 1.0
SPK_REV = 5
SPK_ICON = src/wetty-exts.png

# The PAM module and the sshpass stand-in are built from src/ by cross/wetty-exts (recipe/seed-source.sh packs them);
# everything under src/ here is DSM integration (the root script and the install wizard).
DEPENDS = cross/wetty-exts

REQUIRED_MIN_DSM = 7.2
# WeTTY needs Synology's Node.js_v22 package, which has builds for x64, ARMv8 and 32-bit ARMv7 only
UNSUPPORTED_ARCHS = $(filter-out $(ARMv7_ARCHS),$(32bit_ARCHS))
UNSUPPORTED_ARCHS_REASON := no Node.js_v22 build for these archs, so no WeTTY

# The first WeTTY with the proof socket and the stand-in detection (no inline comment after the value: it ends up in INFO)
SPK_DEPENDS = "wetty>=4.2.1-3"

MAINTAINER = @mattcarvercom
MAINTAINER_URL = https://github.com/mattcarvercom
DISPLAY_NAME = WeTTY Extensions
DESCRIPTION = Optional extras for the WeTTY package. Password-less sign-in: the WeTTY window opens your shell with the DSM session you already have, without asking for your password again. Needs one Task Scheduler task, which the install wizard shows, and WeTTY 4.2.1-3 or newer.
DESCRIPTION_CHS = WeTTY 套件的可选扩展。无密码登录：WeTTY 窗口使用您已有的 DSM 会话直接打开 shell，无需再次输入密码。需要一个任务计划任务，安装向导中有说明，以及 WeTTY 4.2.1-3 或更高版本。
DESCRIPTION_FRE = Extensions facultatives pour le paquet WeTTY. Connexion sans mot de passe : la fenêtre WeTTY ouvre votre shell avec la session DSM déjà ouverte, sans redemander le mot de passe. Nécessite une tâche dans le Planificateur de tâches, indiquée dans l’assistant d’installation, et WeTTY 4.2.1-3 ou plus récent.
DESCRIPTION_GER = Optionale Erweiterungen für das WeTTY-Paket. Anmeldung ohne Passwort: Das WeTTY-Fenster öffnet Ihre Shell mit der bestehenden DSM-Sitzung, ohne erneut nach dem Passwort zu fragen. Erfordert eine Aufgabe im Aufgabenplaner, die der Installationsassistent zeigt, und WeTTY 4.2.1-3 oder neuer.
DESCRIPTION_ITA = Estensioni facoltative per il pacchetto WeTTY. Accesso senza password: la finestra WeTTY apre la tua shell con la sessione DSM già attiva, senza chiedere di nuovo la password. Richiede un’attività in Pianificazione attività, indicata nella procedura guidata di installazione, e WeTTY 4.2.1-3 o successivo.
DESCRIPTION_JPN = WeTTY パッケージのオプション拡張機能。パスワードなしのサインイン：WeTTY ウィンドウが、すでに行った DSM のセッションを使ってパスワードを再入力せずにシェルを開きます。タスク スケジューラのタスクが 1 つ必要です。手順はインストール ウィザードに表示されます。WeTTY 4.2.1-3 以降が必要です。
DESCRIPTION_PTB = Extensões opcionais para o pacote WeTTY. Login sem senha: a janela do WeTTY abre seu shell com a sessão do DSM que você já tem, sem pedir a senha novamente. Requer uma tarefa no Agendador de Tarefas, mostrada no assistente de instalação, e o WeTTY 4.2.1-3 ou mais recente.
DESCRIPTION_RUS = Необязательные расширения для пакета WeTTY. Вход без пароля: окно WeTTY открывает вашу оболочку с помощью уже открытого сеанса DSM, не запрашивая пароль повторно. Требуется одно задание в Планировщике заданий, которое показано в мастере установки, и WeTTY 4.2.1-3 или новее.
DESCRIPTION_SPN = Extensiones opcionales para el paquete WeTTY. Inicio de sesión sin contraseña: la ventana de WeTTY abre su shell con la sesión de DSM que ya tiene, sin volver a pedir la contraseña. Requiere una tarea en el Programador de tareas, que se muestra en el asistente de instalación, y WeTTY 4.2.1-3 o posterior.
HOMEPAGE = https://github.com/mattcarvercom/wetty-exts-spk
LICENSE = MIT
CHANGELOG = "Security hardening. The root task copies only files that match the checksums in the package INFO and keeps its working files private. The sshd helper no longer runs the OpenSSH package sshd as root. A refused session proof is never passed on to LDAP or domain sign-in."

# No service: the work is done by a root Task Scheduler task that the install wizard describes (DSM 7 does not let a package run
# anything as root), and by WeTTY itself, which looks for this package when it starts.
STARTABLE = no

WIZARDS_DIR = src/wizard/

POST_STRIP_TARGET += wetty_exts_extra_install

include ../../mk/spksrc.spk.mk

.PHONY: wetty_exts_extra_install
wetty_exts_extra_install:
	# the root script (the Task Scheduler task copies it, and the module, to a root-owned folder before it runs anything)
	install -m 755 -d $(STAGING_DIR)/share
	install -m 755 src/seamless.sh $(STAGING_DIR)/share/seamless.sh
	install -m 755 src/sshd-local-password.sh $(STAGING_DIR)/share/sshd-local-password.sh
	# the PAM module and the sshpass stand-in built by cross/wetty-exts (installed into the same prefix)
	install -m 755 -d $(STAGING_DIR)/lib/security $(STAGING_DIR)/bin
	install -m 755 $(STAGING_INSTALL_PREFIX)/lib/security/pam_dsm_session.so $(STAGING_DIR)/lib/security/
	install -m 755 $(STAGING_INSTALL_PREFIX)/bin/sshpass $(STAGING_DIR)/bin/

# The SHA-256 of each file the root task copies (see ROOT_FILES in src/seamless.sh), as one INFO key. DSM keeps its own copy
# of INFO, root-owned, from the package an administrator installed or upgraded; the task copies only files that match it, so a
# file the package user changes later is never copied. Hashed from the staging folder, which package.tgz is made of. Written
# only when it changes, so INFO does not get newer than the .spk on every run.
WETTY_EXTS_ROOT_FILES = lib/security/pam_dsm_session.so share/seamless.sh share/sshd-local-password.sh

spk-md5sum: wetty_exts_info_sha256

.PHONY: wetty_exts_info_sha256
wetty_exts_info_sha256: $(WORK_DIR)/package.tgz $(WORK_DIR)/INFO info-checksum
	@$(MSG) "Adding the checksums of the root task's files to INFO"
	@_sums=$$(cd $(STAGING_DIR) && for f in $(WETTY_EXTS_ROOT_FILES); do \
	   [ -f "$$f" ] || { echo "missing $$f" >&2; exit 1; }; \
	   printf '%s:%s ' "$${f##*/}" "$$(sha256sum "$$f" | cut -d' ' -f1)"; done) || exit 1 ; \
	 _line="wetty_exts_sha256=\"$${_sums% }\"" ; \
	 grep -qxF "$$_line" $(WORK_DIR)/INFO || { sed -i '/^wetty_exts_sha256=/d' $(WORK_DIR)/INFO; echo "$$_line" >> $(WORK_DIR)/INFO; }
