/*
 * pam_dsm_session: sign a DSM user in to an sshd by proving a live DSM web session.
 *
 * The "password" is not a password. It is a proof of an existing DSM session, handed over by the WeTTY gate, which
 * already holds the browser's DSM cookies, X-SYNO-TOKEN and client address:
 *
 *     DSM1|<cookies>|<X-SYNO-TOKEN>|<client IP>
 *
 * <cookies> is "id=<session>" from WeTTY 4.2.1-5 on (authenticate.cgi needs no other cookie); older versions send the whole
 * Cookie header, which is accepted the same way.
 *
 * This module runs Synology's own session helper (authenticate.cgi, the one DSM web apps use) with exactly that
 * information, as root, and accepts the login only when DSM answers with the same user name that is logging in.
 * Anything else (no proof, a proof that is not valid, a proof for another user, a helper that fails or hangs) is refused.
 * It never accepts a real password, so it cannot be used to guess one. A refused proof is replaced with "DSM1|denied" before
 * DSM's other modules see it (see refuse_proof).
 *
 * Only the authentication, account and session entry points exist; the other PAM calls succeed without doing anything.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <syslog.h>
#include <time.h>
#include <unistd.h>

#define PAM_SM_AUTH
#define PAM_SM_ACCOUNT
#define PAM_SM_SESSION
#include <security/pam_ext.h>
#include <security/pam_modules.h>

#define DEFAULT_HELPER "/usr/syno/synoman/webman/authenticate.cgi"
#define MARKER "DSM1|denied"
#define MAX_PROOF 4096
#define TIMEOUT_MS 5000

/* A field may only hold characters that cannot do anything in an environment variable or confuse the split. */
static int clean(const char *s, size_t max, const char *extra, int allow_space)
{
    size_t n = strlen(s);
    if (n == 0 || n > max)
        return 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (isalnum(c) || strchr(extra, c) || (allow_space && c == ' '))
            continue;
        return 0;
    }
    return 1;
}

static int valid_user(const char *u)
{
    /* DSM user names: letters, digits and . _ - (and @ for domain users); never empty, never starting with '-' */
    return clean(u, 255, "._-@", 0) && u[0] != '-';
}

/* In the child, before it runs the helper as root: close every descriptor from 3 up, so nothing sshd has open reaches it. Not
 * close_range(): that needs Linux 5.9 and glibc 2.34, and DSM 7.2 still runs 4.4 kernels; a module that fails to load is just
 * skipped (the line starts with '-'), which would quietly end the password-less sign-in. */
static void close_from_3(void)
{
    DIR *d = opendir("/proc/self/fd");
    if (d) {
        int dfd = dirfd(d);
        struct dirent *e;
        while ((e = readdir(d)) != NULL) {
            char *end;
            long fd = strtol(e->d_name, &end, 10);
            if (*end == 0 && end != e->d_name && fd >= 3 && fd != dfd)
                close((int)fd);
        }
        closedir(d);
        return;
    }
    long max = sysconf(_SC_OPEN_MAX);
    if (max < 64 || max > 65536)
        max = 65536;
    for (long fd = 3; fd < max; fd++)
        close((int)fd);
}

/* A refused session proof goes on to the rest of DSM's stack (pam_unix, pam_winbind, pam_ldap), which then fails and logs it,
 * as it should. But those modules would get the proof as the password, and pam_winbind and pam_ldap would send it to the
 * directory server: the DSM session cookie and token, in a server's log, counted as a wrong password. So the password they are
 * given (PAM_AUTHTOK) is replaced with the marker first. The proof is not used after this. */
static int refuse_proof(pam_handle_t *pamh)
{
    pam_set_item(pamh, PAM_AUTHTOK, MARKER);
    return PAM_AUTH_ERR;
}

/* Ask authenticate.cgi who owns this session. Returns 1 and fills user when DSM names a user. */
static int ask_dsm(pam_handle_t *pamh, const char *helper, const char *cookie, const char *token, const char *ip,
                   char *user, size_t usersz)
{
    int fds[2];
    if (pipe2(fds, O_CLOEXEC) < 0)
        return 0;
    char c_env[MAX_PROOF + 16], t_env[256], i_env[128];
    snprintf(c_env, sizeof c_env, "HTTP_COOKIE=%s", cookie);
    snprintf(t_env, sizeof t_env, "HTTP_X_SYNO_TOKEN=%s", token);
    snprintf(i_env, sizeof i_env, "REMOTE_ADDR=%s", ip);
    char *envp[] = {c_env, t_env, i_env, (char *)"REQUEST_METHOD=GET", (char *)"PATH=/usr/syno/bin:/usr/bin:/bin", NULL};

    pid_t pid = fork();
    if (pid < 0) {
        close(fds[0]);
        close(fds[1]);
        return 0;
    }
    if (pid == 0) {
        int nul = open("/dev/null", O_RDWR);
        if (nul >= 0) {
            dup2(nul, 0);
            dup2(nul, 2);
        }
        dup2(fds[1], 1);
        close_from_3();
        char *argv[] = {(char *)helper, NULL};
        execve(helper, argv, envp);
        _exit(127);
    }
    close(fds[1]);

    char out[512];
    size_t got = 0;
    struct timespec t0, now;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    for (;;) {
        clock_gettime(CLOCK_MONOTONIC, &now);
        long left = TIMEOUT_MS - ((now.tv_sec - t0.tv_sec) * 1000 + (now.tv_nsec - t0.tv_nsec) / 1000000);
        if (left <= 0)
            break;
        struct pollfd p = {fds[0], POLLIN, 0};
        int r = poll(&p, 1, (int)left);
        if (r < 0 && errno == EINTR)
            continue;
        if (r <= 0)
            break;
        ssize_t n = read(fds[0], out + got, sizeof out - 1 - got);
        if (n <= 0)
            break;
        got += (size_t)n;
        if (got >= sizeof out - 1)
            break;
    }
    close(fds[0]);
    out[got] = 0;

    int status = 0, done = 0;
    for (int i = 0; i < 50; i++) { /* the helper has closed its output; give it a moment to exit */
        pid_t w = waitpid(pid, &status, WNOHANG);
        if (w == pid) {
            done = 1;
            break;
        }
        usleep(20000);
    }
    if (!done) {
        kill(pid, SIGKILL);
        waitpid(pid, &status, 0);
        pam_syslog(pamh, LOG_ERR, "authenticate.cgi did not finish in time");
        return 0;
    }
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0)
        return 0; /* exit status 5 with no output is DSM's "no such session" */

    char *nl = strchr(out, '\n');
    if (nl)
        *nl = 0;
    size_t n = strlen(out);
    while (n && isspace((unsigned char)out[n - 1]))
        out[--n] = 0;
    if (n == 0 || n >= usersz)
        return 0;
    memcpy(user, out, n + 1);
    return 1;
}

/* DSM's sshd listens on the network. A session proof is only meant to come from WeTTY on this NAS, so refuse anything whose peer
 * (PAM_RHOST, set by sshd to the client address) is not loopback: a stolen session could otherwise be turned into a shell from afar. */
static int from_this_nas(pam_handle_t *pamh)
{
    const void *item = NULL;
    if (pam_get_item(pamh, PAM_RHOST, &item) != PAM_SUCCESS || !item)
        return 0;
    const char *rh = item;
    return strcmp(rh, "127.0.0.1") == 0 || strcmp(rh, "::1") == 0 || strcmp(rh, "::ffff:127.0.0.1") == 0;
}

PAM_EXTERN int pam_sm_authenticate(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)flags;
    const char *helper = DEFAULT_HELPER;
    for (int i = 0; i < argc; i++)
        if (strncmp(argv[i], "helper=", 7) == 0)
            helper = argv[i] + 7; /* for tests only; the stack file is root-owned */

    const char *user = NULL;
    if (pam_get_user(pamh, &user, NULL) != PAM_SUCCESS || !user || !valid_user(user))
        return PAM_AUTH_ERR;

    const char *tok = NULL;
    if (pam_get_authtok(pamh, PAM_AUTHTOK, &tok, NULL) != PAM_SUCCESS || !tok)
        return PAM_AUTH_ERR;
    if (strcmp(tok, MARKER) == 0) {
        /* sent by wetty-askpass when the WeTTY gate has no signed-in session for this user; refusing it here is what puts
         * a "failed to sign in" record in DSM's Log Center (through pam_syno_log_fail, which follows in the stack) */
        pam_syslog(pamh, LOG_NOTICE, "refused: the WeTTY gate has no signed-in DSM session for %s", user);
        return PAM_AUTH_ERR;
    }
    if (strncmp(tok, "DSM1|", 5) != 0) {
        pam_syslog(pamh, LOG_NOTICE, "refused: not a DSM session proof (user %s)", user);
        return PAM_AUTH_ERR; /* a real password: DSM's own modules check it as usual */
    }
    if (strlen(tok) > MAX_PROOF) {
        pam_syslog(pamh, LOG_NOTICE, "refused: not a DSM session proof (user %s)", user);
        return refuse_proof(pamh);
    }
    if (!from_this_nas(pamh)) {
        pam_syslog(pamh, LOG_WARNING, "refused: a DSM session proof from outside this NAS (user %s)", user);
        return refuse_proof(pamh);
    }

    char buf[MAX_PROOF + 1];
    snprintf(buf, sizeof buf, "%s", tok + 5);
    char *cookie = buf, *sep1 = strchr(cookie, '|');
    char *token = NULL, *sep2 = NULL, *ip = NULL;
    if (sep1) {
        *sep1 = 0;
        token = sep1 + 1;
        sep2 = strchr(token, '|');
    }
    if (sep2) {
        *sep2 = 0;
        ip = sep2 + 1;
    }
    if (!ip || strchr(ip, '|') || !clean(cookie, MAX_PROOF - 300, "_=;.%+/-:", 1) || !clean(token, 200, "_.-", 0) ||
        !clean(ip, 64, ".:", 0)) {
        pam_syslog(pamh, LOG_NOTICE, "refused: malformed proof (user %s)", user);
        memset(buf, 0, sizeof buf);
        return refuse_proof(pamh);
    }

    char who[256];
    if (!ask_dsm(pamh, helper, cookie, token, ip, who, sizeof who)) {
        pam_syslog(pamh, LOG_NOTICE, "refused: DSM does not know this session (user %s)", user);
        memset(buf, 0, sizeof buf);
        return refuse_proof(pamh);
    }
    memset(buf, 0, sizeof buf);
    if (strcmp(who, user) != 0) {
        pam_syslog(pamh, LOG_WARNING, "refused: the DSM session belongs to %s, not %s", who, user);
        return refuse_proof(pamh);
    }
    pam_syslog(pamh, LOG_INFO, "accepted DSM session for %s", user);
    return PAM_SUCCESS;
}

PAM_EXTERN int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)pamh; (void)flags; (void)argc; (void)argv;
    return PAM_SUCCESS;
}

PAM_EXTERN int pam_sm_acct_mgmt(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)pamh; (void)flags; (void)argc; (void)argv;
    return PAM_SUCCESS;
}

PAM_EXTERN int pam_sm_open_session(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)pamh; (void)flags; (void)argc; (void)argv;
    return PAM_SUCCESS;
}

PAM_EXTERN int pam_sm_close_session(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)pamh; (void)flags; (void)argc; (void)argv;
    return PAM_SUCCESS;
}
