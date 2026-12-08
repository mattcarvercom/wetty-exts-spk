PKG_NAME = wetty-exts
PKG_VERS = 1.0
PKG_EXT = tar.gz
PKG_DIST_NAME = $(PKG_NAME)-$(PKG_VERS).$(PKG_EXT)
# The sources are the src/ folder of github.com/mattcarvercom/wetty-exts-spk. recipe/seed-source.sh packs it into
# distrib/ (and writes the digests file) before the build, in CI and locally, so nothing is downloaded from this URL.
PKG_DIST_SITE = https://github.com/mattcarvercom/wetty-exts-spk
PKG_DIR = $(PKG_NAME)-$(PKG_VERS)

BUILD_DEPENDS = cross/linux-pam
DEPENDS =

HOMEPAGE = https://github.com/mattcarvercom/wetty-exts-spk
COMMENT  = PAM module that accepts a live DSM web session as the SSH login, and the sshpass stand-in that sends it (WeTTY)
LICENSE  = MIT

CONFIGURE_TARGET = nop
COMPILE_ARGS = PREFIX=$(INSTALL_PREFIX)
INSTALL_ARGS = install PREFIX=$(INSTALL_PREFIX) DESTDIR=$(INSTALL_DIR)

include ../../mk/spksrc.cross-cc.mk
