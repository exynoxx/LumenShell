using LumenCommon;

public class LockApp : Gtk.Application {

    private LockManager manager;
    private LockService service;
    private ScreenSaverService screensaver;
    private bool activated = false;

    public LockApp() {
        Object(
            application_id: "org.lumenshell.LockApp",
            flags: ApplicationFlags.DEFAULT_FLAGS
        );
    }

    protected override void activate() {
        if (activated) return;
        activated = true;

        DiagLog.log("activate: session-lock-supported=%s",
            GtkSessionLock.is_supported().to_string());

        Theme.apply();

        manager = new LockManager(this);
        service = new LockService(manager);
        own_bus_name();
        own_screensaver_name();
        hold();
    }

    private void own_bus_name() {
        Bus.own_name(
            BusType.SESSION,
            "org.lumenshell.Lock",
            BusNameOwnerFlags.NONE,
            (conn) => {
                try {
                    conn.register_object("/org/lumenshell/Lock", service);
                    DiagLog.log("bus: acquired org.lumenshell.Lock, object registered");
                } catch (IOError e) {
                    warning("lumen-lockscreen: register_object failed: %s", e.message);
                }
            },
            () => { },
            () => {
                warning("lumen-lockscreen: could not acquire org.lumenshell.Lock (already running?); exiting");
                quit();
            }
        );
    }

    // NONE: never replaces an existing owner. Losing the name is not fatal —
    // locking works without it, apps just can't inhibit the auto-lock.
    private void own_screensaver_name() {
        Bus.own_name(
            BusType.SESSION,
            "org.freedesktop.ScreenSaver",
            BusNameOwnerFlags.NONE,
            (conn) => {
                screensaver = new ScreenSaverService(manager, conn);
                try {
                    conn.register_object("/org/freedesktop/ScreenSaver", screensaver);
                    conn.register_object("/ScreenSaver", screensaver);
                } catch (IOError e) {
                    warning("lumen-lockscreen: ScreenSaver register_object failed: %s", e.message);
                }
            },
            () => DiagLog.log("bus: acquired org.freedesktop.ScreenSaver"),
            () => warning("lumen-lockscreen: org.freedesktop.ScreenSaver owned elsewhere; app idle inhibits not handled here")
        );
    }
}

public static int main(string[] args) {
    // Before any GTK/GLib work: the daemon is invisible until it locks, so the
    // breadcrumb trail is the only evidence of a startup failure.
    DiagLog.install("lumen-lockscreen");

    return new LockApp().run(args);
}
