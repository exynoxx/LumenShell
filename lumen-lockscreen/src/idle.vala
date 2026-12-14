// Idle auto-lock over ext-idle-notify-v1, bound on GTK's own wl_display so the
// GDK main loop dispatches the idled/resumed events.
// Fail-soft: without the protocol, arm() is a no-op (timeout forced to 0).
public class IdleWatcher : GLib.Object {

    public signal void idled();

    private uint32 timeout_ms;
    private Wl.Surface? inhibit_surface = null;

    public IdleWatcher(uint32 timeout_ms) {
        this.timeout_ms = timeout_ms;
        var gdk = Gdk.Display.get_default();
        if (gdk is Gdk.Wayland.Display && WLHooks.idle_notify_init(((Gdk.Wayland.Display) gdk).get_wl_display()) == 0) return;
        warning("lumen-lockscreen: ext-idle-notify-v1 unavailable; idle auto-lock disabled");
        this.timeout_ms = 0;
    }

    // Arm the idle notification. timeout 0 disables idle auto-lock entirely.
    public void arm() {
        if (timeout_ms == 0) return;
        WLHooks.idle_notify_register(timeout_ms, () => idled(), () => {});
    }

    // Disarm — used while already locked so the idle event does not re-fire.
    public void disarm() {
        WLHooks.idle_notify_unregister();
    }

    // zwp_idle_inhibitor on a bare, never-mapped wl_surface. Wayfire 0.10
    // counts every inhibitor regardless of surface visibility (core.cpp
    // wlr_idle_inhibitor_t → wf::idle_inhibitor_t), which silences both
    // ext-idle-notify (our auto-lock) and the idle plugin's DPMS. Compositors
    // that honour the spec's visibility rule would ignore it.
    public void set_inhibited(bool on) {
        var gdk = Gdk.Display.get_default() as Gdk.Wayland.Display;
        if (gdk == null || WLHooks.idle_inhibit_init(gdk.get_wl_display()) != 0) {
            warning("lumen-lockscreen: zwp-idle-inhibit unavailable; cannot inhibit idle");
            return;
        }
        if (inhibit_surface == null) inhibit_surface = gdk.get_wl_compositor().create_surface();
        WLHooks.idle_inhibit_set(inhibit_surface, on);
    }
}
