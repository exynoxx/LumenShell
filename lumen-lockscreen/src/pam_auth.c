#define _DEFAULT_SOURCE   /* explicit_bzero */
#include "pam_auth.h"

#include <security/pam_appl.h>
#include <stdlib.h>
#include <string.h>

/* The single password the conversation replies with, plus the last message
 * PAM wanted shown. Carried through PAM's appdata_ptr so the conv callback
 * stays reentrant (one per authenticate). */
struct conv_data {
    const char *password;
    char *error_msg;
    char *info_msg;
};

static void keep_msg(char **slot, const char *text)
{
    if (text == NULL || text[0] == '\0')
        return;
    char *copy = strdup(text);
    if (copy == NULL)
        return;
    free(*slot);
    *slot = copy;
}

/* Answer every echo-off/echo-on prompt with the password; remember info/error
 * text (e.g. pam_faillock's "account locked") for the lock card. The policy
 * lives in /etc/pam.d, not here. */
static int lumen_conv(int num_msg, const struct pam_message **msg,
                      struct pam_response **resp, void *appdata_ptr)
{
    if (num_msg <= 0 || num_msg > PAM_MAX_NUM_MSG)
        return PAM_CONV_ERR;

    struct conv_data *d = (struct conv_data *) appdata_ptr;
    struct pam_response *replies = calloc((size_t) num_msg, sizeof(struct pam_response));
    if (replies == NULL)
        return PAM_BUF_ERR;

    for (int i = 0; i < num_msg; i++) {
        replies[i].resp_retcode = 0;
        switch (msg[i]->msg_style) {
        case PAM_PROMPT_ECHO_OFF:
        case PAM_PROMPT_ECHO_ON:
            replies[i].resp = strdup(d->password != NULL ? d->password : "");
            if (replies[i].resp == NULL) {
                for (int j = 0; j < i; j++) {
                    if (replies[j].resp != NULL) {
                        explicit_bzero(replies[j].resp, strlen(replies[j].resp));
                        free(replies[j].resp);
                    }
                }
                free(replies);
                return PAM_BUF_ERR;
            }
            break;
        case PAM_ERROR_MSG:
            keep_msg(&d->error_msg, msg[i]->msg);
            break;
        case PAM_TEXT_INFO:
            keep_msg(&d->info_msg, msg[i]->msg);
            break;
        default:
            break;
        }
    }

    *resp = replies;
    return PAM_SUCCESS;
}

int lumen_pam_authenticate(const char *service, const char *user, const char *password,
                           char **message)
{
    struct conv_data data = { password, NULL, NULL };
    struct pam_conv conv = { lumen_conv, &data };
    pam_handle_t *pamh = NULL;

    int rc = pam_start(service, user, &conv, &pamh);
    if (rc == PAM_SUCCESS) {
        rc = pam_authenticate(pamh, 0);
        if (rc == PAM_SUCCESS) {
            rc = pam_acct_mgmt(pamh, 0);
            /* Expired password: the user still proved who they are, and this
             * only re-authenticates (swaylock skips acct_mgmt entirely). */
            if (rc == PAM_NEW_AUTHTOK_REQD)
                rc = PAM_SUCCESS;
        }

        /* Commits the auth-phase keyring unlock. No pam_open_session: logind
         * already owns the session; this only re-authenticates. */
        if (rc == PAM_SUCCESS)
            pam_setcred(pamh, PAM_REINITIALIZE_CRED);

        if (data.error_msg == NULL && data.info_msg == NULL
            && rc != PAM_SUCCESS && rc != PAM_AUTH_ERR)
            keep_msg(&data.error_msg, pam_strerror(pamh, rc));
    }
    if (pamh != NULL)
        pam_end(pamh, rc);

    if (data.error_msg != NULL) {
        *message = data.error_msg;
        free(data.info_msg);
    } else {
        *message = data.info_msg;
    }

    /* The caller hands us its own heap copy; scrub it once PAM is done. */
    explicit_bzero((char *) password, strlen(password));
    return rc;
}
