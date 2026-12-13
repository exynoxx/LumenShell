public class DrawerApp : Gtk.Application {

    private GLib.GenericArray<DrawerWindow> wins = new GLib.GenericArray<DrawerWindow>();
    private bool bound = false;
    private AppInfoMonitor app_monitor;   // keep a ref so it isn't collected
    private uint refresh_source = 0;
    // Shared by every window; each builds its own entries and tiles from it.
    private GenericArray<AppInfo> app_infos;

    construct {
        application_id = "dev.lumen.drawer";
    }

    protected override void activate() {
        if (!bound) {
            // Before any window maps, so focus_changed sees the initial state.
            DrawerToplevels.instance.bind();
            bound = true;

            // Grid geometry must be known before any window is built.
            LumenDrawer.DrawerConfig.load();
            load_app_infos();

            build_windows();

            // Hides the grid if lumen-drawer restarted while peeked.
            LumenCommon.WayfireIpc.send_method("lumen-peek/stop");

            var monitors = Gdk.Display.get_default().get_monitors();
            monitors.items_changed.connect((p, r, a) => rebuild_windows());

            app_monitor = AppInfoMonitor.get();
            app_monitor.changed.connect(schedule_app_refresh);
        }
        for (int i = 0; i < wins.length; i++) wins.get(i).present();
    }

    // A package transaction fires `changed` many times; coalesce into one reload.
    private void schedule_app_refresh() {
        if (refresh_source != 0) GLib.Source.remove(refresh_source);
        refresh_source = GLib.Timeout.add(1500, () => {
            refresh_source = 0;
            load_app_infos();
            for (int i = 0; i < wins.length; i++) wins.get(i).reload(app_infos);
            return GLib.Source.REMOVE;
        });
    }

    private void load_app_infos() {
        app_infos = new GenericArray<AppInfo>();
        foreach (var info in AppInfo.get_all()) if (info.should_show()) app_infos.add(info);
        app_infos.sort((a, b) => GLib.strcmp(a.get_display_name().ascii_down(), b.get_display_name().ascii_down()));
        stdout.printf("lumen-drawer: %d apps\n", app_infos.length);
    }

    // One per monitor: peeks are per-output, and an output with no grid
    // would reveal only the grey backdrop.
    void build_windows() {
        foreach (var mon in LumenCommon.Monitors.or_unpinned()) wins.add(new DrawerWindow(this, app_infos, mon));
    }

    void rebuild_windows() {
        for (int i = 0; i < wins.length; i++) wins.get(i).destroy();
        wins = new GLib.GenericArray<DrawerWindow>();
        build_windows();
        for (int i = 0; i < wins.length; i++) wins.get(i).present();
    }
}

int main(string[] args) {
    var app = new DrawerApp();
    return app.run(args);
}
