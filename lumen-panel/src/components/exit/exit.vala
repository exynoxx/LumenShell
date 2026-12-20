public class ExitTray : GLib.Object, ITrayApplet, IControlModule {

    LogindBridge bridge;
    TrayButton icon;
    Gtk.Box? row = null;

    public ExitTray (LogindBridge bridge) {
        this.bridge = bridge;
        icon = new TrayButton ("leaving");
    }

    public Gtk.Widget tray_widget () { return icon; }

    public string module_id () { return "exit"; }
    public Gtk.Widget? detail_view () { return null; }
    public Gtk.Widget home_tile () {
        if (row == null) row = build_row ();
        return row;
    }

    Gtk.Box build_row () {
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 3) { halign = Gtk.Align.END };
        box.append (make_action ("lock",     "Lock",      () => lock_session ()));
        box.append (make_action ("suspend",  "Sleep",     () => bridge.suspend.begin ()));
        box.append (make_action ("logout",   "Log Out",   () => bridge.terminate_session.begin ()));
        box.append (make_action ("reboot",   "Restart",   () => bridge.reboot.begin ()));
        box.append (make_action ("shutdown", "Shut Down", () => bridge.power_off.begin ()));
        return box;
    }

    // Ask lumen-lockscreen to lock over DBus; no-op if the daemon isn't running.
    void lock_session () {
        Bus.get_proxy.begin<LockProxy> (
            BusType.SESSION, "org.lumenshell.Lock", "/org/lumenshell/Lock",
            DBusProxyFlags.DO_NOT_AUTO_START, null, (obj, res) => {
                try {
                    Bus.get_proxy.end<LockProxy> (res).Lock ();
                } catch (Error e) {
                    warning ("lumen-panel: lock request failed: %s", e.message);
                }
            });
    }

    delegate void ActionFunc ();

    Gtk.Widget make_action (string icon_name, string label_text, owned ActionFunc on_click) {
        var btn = new Gtk.Button () { tooltip_text = label_text };
        btn.add_css_class ("cc-power-btn");
        var img = new Gtk.Image () { pixel_size = 14 };
        img.set_from_paintable (CcStyle.icon (icon_name));
        btn.set_child (img);
        btn.clicked.connect (() => on_click ());
        return btn;
    }
}
