public class NotifApp : Gtk.Application {

    private LayerWindow          window;
    private NotificationManager  manager;
    private NotificationsService service;
    private LumenNotificationsService lumen_service;
    private DBusConnection?      conn = null;
    private const string         LUMEN_PATH = "/org/lumenshell/Notifications";
    public  string               bus_name = "org.freedesktop.Notifications";
    public  string               bus_path = "/org/freedesktop/Notifications";

    public NotifApp() {
        Object(
            application_id: "org.lumenshell.Notifications",
            flags: ApplicationFlags.NON_UNIQUE
        );
    }

    protected override void activate() {
        if (!GtkLayerShell.is_supported()) {
            stderr.printf("lumen-notifications: gtk4-layer-shell not supported\n");
            quit();
            return;
        }
        Theme.load();
        LumenCommon.Css.install(Theme.generate_root_css());

        manager = new NotificationManager();
        window  = new LayerWindow(this);
        service = new NotificationsService(manager);
        lumen_service = new LumenNotificationsService();
        load_dnd();

        wire_signals();
        own_bus_name();
        hold();
    }

    private void wire_signals() {
        manager.notification_added.connect((n) => {
            // Content is user data — debug only, never on by default.
            debug("notification_added id=%u app=%s summary=%s",
                  n.id, n.app_name, n.summary);
            show_banner(n);
        });
        manager.notification_updated.connect((n) => {
            // No banner = suppressed by DND; the replacement may now qualify.
            var b = window.stack.get_banner(n.id);
            if (b != null) b.update_from(n);
            else           show_banner(n);
        });
        manager.notification_closed.connect((id, reason) => {
            service.notification_closed(id, reason);
            window.stack.dismiss_banner(id);
        });
        window.stack.empty.connect(() => {
            window.set_visible(false);
        });
        window.clear_all_requested.connect(() => {
            window.stack.cascade_dismiss();
        });
        window.stack.close_requested.connect((id) => {
            manager.close(id, REASON_DISMISSED);
        });
    }

    // DND still stores and expires the notification; it only skips the banner.
    private void show_banner(Notification n) {
        if (lumen_service.do_not_disturb && !n.critical) return;
        var b = window.stack.add_banner(n);
        wire_banner(b, n.id);
        window.set_visible(true);
    }

    // Flag file in the runtime dir: survives a daemon restart, not a logout.
    private static string dnd_flag_path() {
        return Environment.get_user_runtime_dir() + "/lumen-notifications-dnd";
    }

    private void load_dnd() {
        lumen_service.do_not_disturb = FileUtils.test(dnd_flag_path(), FileTest.EXISTS);
        lumen_service.notify["do-not-disturb"].connect(() => {
            try {
                if (lumen_service.do_not_disturb) FileUtils.set_contents(dnd_flag_path(), "");
                else                              FileUtils.unlink(dnd_flag_path());
            } catch (FileError e) {
                warning("lumen-notifications: could not save DND state: %s", e.message);
            }
            emit_dnd_changed();
        });
    }

    private void emit_dnd_changed() {
        if (conn == null) return;   // not on the bus yet; GetAll will report it
        var changed = new VariantBuilder(new VariantType("a{sv}"));
        changed.add("{sv}", "DoNotDisturb", new Variant.boolean(lumen_service.do_not_disturb));
        try {
            conn.emit_signal(null, LUMEN_PATH, "org.freedesktop.DBus.Properties",
                             "PropertiesChanged",
                             new Variant("(sa{sv}as)", "org.lumenshell.Notifications1",
                                         changed, null));
        } catch (Error e) {
            warning("lumen-notifications: PropertiesChanged failed: %s", e.message);
        }
    }

    private void wire_banner(Banner b, uint32 id) {
        b.dismissed.connect(() => {
            manager.close(id, REASON_DISMISSED);
        });
        b.action_invoked.connect((key) => {
            service.action_invoked(id, key);
            manager.close(id, REASON_DISMISSED);
        });
    }

    private void own_bus_name() {
        Bus.own_name(
            BusType.SESSION,
            bus_name,
            BusNameOwnerFlags.DO_NOT_QUEUE,
            (c) => {
                try {
                    c.register_object(bus_path, service);
                    c.register_object(LUMEN_PATH, lumen_service);
                    conn = c;
                } catch (IOError e) {
                    stderr.printf("lumen-notifications: register_object failed: %s\n", e.message);
                }
            },
            () => {
                stderr.printf("lumen-notifications: acquired %s\n", bus_name);
            },
            () => {
                stderr.printf("lumen-notifications: could not acquire %s (already running?)\n",
                              bus_name);
                quit();
            }
        );
    }
}

public static int main(string[] args) {
    var app = new NotifApp();
    string[] gtk_args = { args[0] };
    for (int i = 1; i < args.length; i++) {
        if (args[i] == "--bus-name" && i + 1 < args.length) {
            app.bus_name = args[i + 1];
            i++;
        } else if (args[i] == "--bus-path" && i + 1 < args.length) {
            app.bus_path = args[i + 1];
            i++;
        } else {
            gtk_args += args[i];
        }
    }
    return app.run(gtk_args);
}
