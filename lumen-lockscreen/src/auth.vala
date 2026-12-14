// Invariant: the password buffer is never logged.
public class PamAuth : GLib.Object {

    public delegate void ResultFunc(bool ok, string? message);

    private string service;
    private string user;

    public PamAuth(string service) {
        this.service = service;
        this.user = Environment.get_user_name();
    }

    public void authenticate_async(string password, owned ResultFunc cb) {
        // Copy primitives into the worker closure; never reference live UI.
        string svc = service;
        string usr = user;
        string pw  = password;   // zeroed by PamHelper.authenticate

        new Thread<void>("lumen-pam", () => {
            string? message;
            int rc = PamHelper.authenticate(svc, usr, pw, out message);
            bool ok = (rc == 0);   // PAM_SUCCESS == 0
            // The conversation ran on this thread; hop back to the main loop to touch GTK.
            Idle.add(() => {
                cb(ok, message);
                return Source.REMOVE;
            });
        });
    }
}
