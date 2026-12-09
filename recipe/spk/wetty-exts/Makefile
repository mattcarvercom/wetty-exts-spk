SPK_NAME = wetty-exts
SPK_VERS = 1.0
SPK_REV = 6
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
DESCRIPTION = Optional extras for the WeTTY package. Password-less sign-in: the WeTTY window opens your shell with the DSM session you already have, without asking for your password again. The install wizard creates the two Task Scheduler tasks it needs, asking for your DSM password once. Needs WeTTY 4.2.1-3 or newer.
DESCRIPTION_CHS = WeTTY 套件的可选扩展。无密码登录：WeTTY 窗口使用您已有的 DSM 会话直接打开 shell，无需再次输入密码。安装向导会创建所需的两个任务计划任务，只需输入一次 DSM 密码。需要 WeTTY 4.2.1-3 或更高版本。
DESCRIPTION_FRE = Extensions facultatives pour le paquet WeTTY. Connexion sans mot de passe : la fenêtre WeTTY ouvre votre shell avec la session DSM déjà ouverte, sans redemander le mot de passe. L’assistant d’installation crée les deux tâches du Planificateur de tâches nécessaires, en demandant une fois votre mot de passe DSM. Nécessite WeTTY 4.2.1-3 ou plus récent.
DESCRIPTION_GER = Optionale Erweiterungen für das WeTTY-Paket. Anmeldung ohne Passwort: Das WeTTY-Fenster öffnet Ihre Shell mit der bestehenden DSM-Sitzung, ohne erneut nach dem Passwort zu fragen. Der Installationsassistent erstellt die zwei benötigten Aufgaben im Aufgabenplaner, dabei fragt er einmal nach Ihrem DSM-Passwort. Erfordert WeTTY 4.2.1-3 oder neuer.
DESCRIPTION_ITA = Estensioni facoltative per il pacchetto WeTTY. Accesso senza password: la finestra WeTTY apre la tua shell con la sessione DSM già attiva, senza chiedere di nuovo la password. La procedura guidata di installazione crea le due attività di Pianificazione attività necessarie, chiedendo una volta la password DSM. Richiede WeTTY 4.2.1-3 o successivo.
DESCRIPTION_JPN = WeTTY パッケージのオプション拡張機能。パスワードなしのサインイン：WeTTY ウィンドウが、すでに行った DSM のセッションを使ってパスワードを再入力せずにシェルを開きます。必要な 2 つのタスク スケジューラのタスクはインストール ウィザードが作成します。DSM パスワードの入力は 1 回だけです。WeTTY 4.2.1-3 以降が必要です。
DESCRIPTION_PTB = Extensões opcionais para o pacote WeTTY. Login sem senha: a janela do WeTTY abre seu shell com a sessão do DSM que você já tem, sem pedir a senha novamente. O assistente de instalação cria as duas tarefas do Agendador de Tarefas necessárias, pedindo sua senha do DSM uma vez. Requer o WeTTY 4.2.1-3 ou mais recente.
DESCRIPTION_RUS = Необязательные расширения для пакета WeTTY. Вход без пароля: окно WeTTY открывает вашу оболочку с помощью уже открытого сеанса DSM, не запрашивая пароль повторно. Мастер установки создаёт два нужных задания в Планировщике заданий, один раз запрашивая пароль DSM. Требуется WeTTY 4.2.1-3 или новее.
DESCRIPTION_SPN = Extensiones opcionales para el paquete WeTTY. Inicio de sesión sin contraseña: la ventana de WeTTY abre su shell con la sesión de DSM que ya tiene, sin volver a pedir la contraseña. El asistente de instalación crea las dos tareas del Programador de tareas necesarias, pidiendo su contraseña de DSM una vez. Requiere WeTTY 4.2.1-3 o posterior.
HOMEPAGE = https://github.com/mattcarvercom/wetty-exts-spk
LICENSE = MIT
CHANGELOG = "The install and upgrade wizards now create the root tasks themselves with one DSM password, and the uninstall wizard undoes the setup and deletes them. Root no longer runs any file from the package folder. A task made by hand for an earlier version is deleted if its command is unchanged. WeTTY is no longer restarted at every boot when its sshd cannot take the DSM session."

# No service: the work is done by two root Task Scheduler tasks (DSM 7 does not let a package run anything as root), and by WeTTY
# itself, which looks for this package when it starts.
STARTABLE = no

# The root tasks, created by the install and upgrade wizards (spksrc's scheduled-task.mk): the script's text is the task command,
# after "set -- <arguments>". start waits for this version's INFO, because the wizard runs it before the package is in place.
SCHEDULED_TASK_BOOTUP = src/wetty-exts-task.sh start $(SPK_VERS)-$(SPK_REV)
SCHEDULED_TASK_SHUTDOWN = src/wetty-exts-task.sh stop
SCHEDULED_TASK_DESC = The boot-up task copies the PAM module, after checking it, to the root-owned folder /usr/local/lib/wetty-exts and adds one line to DSM’s /etc/pam.d/sshd. The shutdown task undoes that when the package is uninstalled, and changes nothing at a normal shutdown
SCHEDULED_TASK_DESC_FRE = La tâche de démarrage copie le module PAM, après vérification, dans le dossier /usr/local/lib/wetty-exts appartenant à root et ajoute une ligne à /etc/pam.d/sshd de DSM. La tâche d’arrêt l’annule quand le paquet est désinstallé, et ne change rien à un arrêt normal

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
