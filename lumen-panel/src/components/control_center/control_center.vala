public class ControlCenter : Gtk.Box {

    const int WIDTH  = 560;
    // Minimum height; with the stack's vhomogeneous sizing the panel keeps one
    // constant height, so sliding to a detail never resizes the surface.
    const int HEIGHT = 560;

    Gtk.Stack stack;
    Gtk.Box   home;
    BrightnessService brightness;    // shared, owned by App
    bool night_light_on = false;
    bool caffeine_on = false;
    DBusProxy? notif = null;
    LogindBridge logind;
    GLib.HashTable<string, IControlModule> mods =
        new GLib.HashTable<string, IControlModule> (str_hash, str_equal);

    public ControlCenter (Gee.List<IControlModule> modules, LogindBridge logind,
                          BrightnessService brightness) {
        GLib.Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        this.logind = logind;
        this.brightness = brightness;
        add_css_class ("control-center");
        set_size_request (WIDTH, HEIGHT);

        foreach (var m in modules) {
            mods.insert (m.module_id (), m);
            string id = m.module_id ();
            m.open_detail.connect (() => open (id));
        }

        stack = new Gtk.Stack () {
            transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT,
            transition_duration = 240,
            hhomogeneous = true,
            vhomogeneous = true,
        };

        // Not in a ScrolledWindow: its natural height doesn't propagate up and the
        // panel collapses to a few px.
        home = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
            margin_start = 18, margin_end = 18, margin_top = 16, margin_bottom = 18,
        };
        stack.add_named (home, "home");

        build_home ();
        attach_details (modules);

        append (stack);
        stack.visible_child_name = "home";
    }

    void build_home () {
        // Header: clock left, power actions right.
        var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        header.add_css_class ("cc-header");
        header.append (new Clock (logind));
        var power = mods.lookup ("exit");
        if (power != null) {
            var tile = power.home_tile ();
            tile.hexpand = true;
            header.append (tile);
        }
        home.append (header);

        var wifi = mods.lookup ("wifi");
        var bt   = mods.lookup ("bluetooth");
        if (wifi != null && bt != null) {
            var pair = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) { homogeneous = true };
            pair.append (wrap_card (wifi.home_tile ()));
            pair.append (wrap_card (bt.home_tile ()));
            home.append (pair);
        } else if (wifi != null) {
            home.append (wrap_card (wifi.home_tile ()));
        } else if (bt != null) {
            home.append (wrap_card (bt.home_tile ()));
        }

        if (brightness.available) home.append (wrap_card (build_brightness_tile ()));

        var sound = mods.lookup ("sound");
        if (sound != null) home.append (wrap_card (sound.home_tile ()));

        var battery = mods.lookup ("battery");
        if (battery != null) home.append (wrap_card (battery.home_tile ()));

        home.append (build_toggles_row ());
    }

    // Inline, not a module: brightness has no tray icon.
    Gtk.Widget build_brightness_tile () {
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10) {
            margin_start = 12, margin_end = 14, margin_top = 8, margin_bottom = 8,
        };
        var icon = new Gtk.Image () { pixel_size = 20, valign = Gtk.Align.CENTER };
        icon.set_from_paintable (CcStyle.icon ("brightness"));
        row.append (icon);

        var slider = new CcSlider () { valign = Gtk.Align.CENTER, hexpand = true };
        slider.set_value (brightness.percent);
        slider.value_changed.connect ((pct) => brightness.set_level (pct));
        // Connected only while mapped: the service is shared and outlives this CC,
        // so a permanent handler would pin a rebuilt-away tray in memory.
        ulong changed_id = 0;
        slider.map.connect (() => {
            brightness.watch ();
            slider.set_value (brightness.percent);
            changed_id = brightness.changed.connect (() => slider.set_value (brightness.percent));
        });
        slider.unmap.connect (() => {
            brightness.unwatch ();
            SignalHandler.disconnect (brightness, changed_id);   // unmap always follows map
        });
        row.append (slider);

        // Optimistic local state: wayfire-night-light has no state-query verb.
        var moon_btn = new Gtk.Button () { valign = Gtk.Align.CENTER };
        moon_btn.add_css_class ("cc-toggle");
        var moon_img = new Gtk.Image () { pixel_size = 20 };
        moon_img.set_from_paintable (CcStyle.icon ("moon"));
        moon_btn.set_child (moon_img);
        moon_btn.clicked.connect (() => {
            night_light_on = !night_light_on;
            if (night_light_on) moon_btn.add_css_class ("on");
            else                moon_btn.remove_css_class ("on");
#if PANEL_PEEK
            PeekIpc.night_light_toggle ();
#endif
        });
        row.append (moon_btn);
        return row;
    }

    // Bottom row: separate full-width pill toggles (icon + name), GNOME quick-settings style.
    Gtk.Widget build_toggles_row () {
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) { homogeneous = true };
        row.append (build_caffeine_button ());
        row.append (build_dnd_button ());
        return row;
    }

    Gtk.Button pill (string icon, string text) {
        var btn = new Gtk.Button ();
        btn.add_css_class ("cc-toggle");
        btn.add_css_class ("cc-pill");
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        var img = new Gtk.Image () { pixel_size = 20 };
        img.set_from_paintable (CcStyle.icon (icon));
        box.append (img);
        box.append (new Gtk.Label (text) { xalign = 0, ellipsize = Pango.EllipsizeMode.END });
        btn.set_child (box);
        return btn;
    }

    Gtk.Widget build_caffeine_button () {
        // Caffeine: a zwp_idle_inhibitor silences ext-idle-notify (auto-lock, DPMS) and a
        // logind idle inhibitor blocks IdleAction suspend. Runtime-only.
        var cup_btn = pill ("coffee", "Caffeine");
        cup_btn.clicked.connect (() => {
            caffeine_on = !caffeine_on;
            if (caffeine_on) cup_btn.add_css_class ("on");
            else             cup_btn.remove_css_class ("on");
            set_caffeine (caffeine_on);
        });
        return cup_btn;
    }

    // A foreign notification daemon lacks the property, which leaves the button insensitive.
    Gtk.Widget build_dnd_button () {
        var btn = pill ("bell-off", "Do Not Disturb");
        btn.sensitive = false;

        DBusProxy.create_for_bus.begin (
            BusType.SESSION, DBusProxyFlags.DO_NOT_AUTO_START, null,
            "org.freedesktop.Notifications", "/org/lumenshell/Notifications",
            "org.lumenshell.Notifications1", null, (obj, res) => {
                try {
                    notif = DBusProxy.create_for_bus.end (res);
                } catch (Error e) {
                    warning ("lumen-panel: notifications proxy failed: %s", e.message);
                    return;
                }
                notif.g_properties_changed.connect (() => sync_dnd (btn));
                notif.notify["g-name-owner"].connect (() => sync_dnd (btn));
                sync_dnd (btn);
            });

        btn.clicked.connect (() => {
            var v = notif.get_cached_property ("DoNotDisturb");
            notif.call.begin ("org.freedesktop.DBus.Properties.Set",
                new Variant ("(ssv)", "org.lumenshell.Notifications1", "DoNotDisturb",
                             new Variant.boolean (!v.get_boolean ())),
                DBusCallFlags.NONE, -1, null, (obj, res) => {
                    try {
                        notif.call.end (res);
                    } catch (Error e) {
                        warning ("lumen-panel: setting DoNotDisturb failed: %s", e.message);
                    }
                });
        });
        return btn;
    }

    void sync_dnd (Gtk.Button btn) {
        var v = notif.get_cached_property ("DoNotDisturb");
        bool known = v != null && v.is_of_type (VariantType.BOOLEAN);
        btn.sensitive = known;
        if (known && v.get_boolean ()) btn.add_css_class ("on");
        else                           btn.remove_css_class ("on");
    }

    void set_caffeine (bool on) {
        logind.set_idle_inhibited (on);
        var surface = (get_root () as Gtk.Window)?.get_surface () as Gdk.Wayland.Surface;
        if (surface == null) return;
        var display = surface.get_display () as Gdk.Wayland.Display;
        if (WLHooks.idle_inhibit_init (display.get_wl_display ()) != 0) {
            warning ("caffeine: compositor lacks idle-inhibit; lock may still trigger");
            return;
        }
        WLHooks.idle_inhibit_set (surface.get_wl_surface (), on);
    }

    void attach_details (Gee.List<IControlModule> modules) {
        foreach (var m in modules) {
            var d = m.detail_view ();
            if (d == null) continue;
            stack.add_named (d, "detail:" + m.module_id ());
            ((CcDetail) d).back_requested.connect (show_home);   // every detail is a CcDetail
        }
    }

    Gtk.Widget wrap_card (Gtk.Widget child) {
        var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        card.add_css_class ("cc-card");
        card.append (child);
        return card;
    }

    public void open (string id) {
        var m = mods.lookup (id);
        if (m != null && m.detail_view () != null)
            stack.visible_child_name = "detail:" + id;
        else
            show_home ();
    }

    public void show_home () {
        stack.visible_child_name = "home";
    }
}
