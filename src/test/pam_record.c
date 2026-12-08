/* Test-only PAM module: stands in for DSM's modules after pam_dsm_session (pam_unix, pam_winbind, pam_ldap). It writes the
 * password it is handed (PAM_AUTHTOK) to the file named by out=..., and fails. */
#define PAM_SM_AUTH
#include <security/pam_modules.h>
#include <stdio.h>
#include <string.h>

PAM_EXTERN int pam_sm_authenticate(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)flags;
    const void *tok = NULL;
    pam_get_item(pamh, PAM_AUTHTOK, &tok);
    for (int i = 0; i < argc; i++)
        if (strncmp(argv[i], "out=", 4) == 0) {
            FILE *f = fopen(argv[i] + 4, "w");
            if (f) {
                fprintf(f, "%s", tok ? (const char *)tok : "(none)");
                fclose(f);
            }
        }
    return PAM_AUTH_ERR;
}

PAM_EXTERN int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)pamh; (void)flags; (void)argc; (void)argv;
    return PAM_SUCCESS;
}
