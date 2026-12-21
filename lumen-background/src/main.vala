// The desktop wallpaper: one background-layer surface per monitor, all drawing
// one shared texture as wallpaper.ini [wallpaper] says (LumenCommon.WallpaperView).
// No timers and no IPC: it only wakes for hotplug and wallpaper.ini changes.
using LumenCommon;

class Wallpaper : Gtk.Widget {
    public override void snapshot(Gtk.Snapshot s) {
        if (tex != null) view.draw(s, tex, get_width(), get_height());
    }
}

WallpaperView view;
Gdk.Texture? tex;
string tex_path;
FileMonitor ini_monitor;
HashTable<Gdk.Monitor, Gtk.Window> wins;

// ponytail: decodes the whole picture (~33 MB for 4K); decode at monitor size × zoom if memory matters.
// ponytail: one focus for every monitor; per-monitor keys if differing screen shapes need it.
void load() {
    view = new WallpaperView(Paths.wallpaper_ini());
    if (view.image != tex_path) {
        try {
            tex = Gdk.Texture.from_filename(view.image);
            tex_path = view.image;
        } catch (Error e) {
            warning("lumen-background: %s: %s (keeping the last picture)", view.image, e.message);
        }
    }
    wins.foreach((mon, win) => win.child.queue_draw());
}

void reconcile(Gtk.Application app) {
    var live = Monitors.live();
    Monitors.prune(wins, live);
    foreach (var mon in live.data) {
        if (wins.get(mon) != null) continue;
        var win = new Gtk.Window() { application = app, child = new Wallpaper() };
        GtkLayerShell.init_for_window(win);
        GtkLayerShell.set_namespace(win, "lumen-background");
        GtkLayerShell.set_monitor(win, mon);
        GtkLayerShell.set_layer(win, GtkLayerShell.Layer.BACKGROUND);
        foreach (var e in new GtkLayerShell.Edge[] { LEFT, RIGHT, TOP, BOTTOM })
            GtkLayerShell.set_anchor(win, e, true);
        GtkLayerShell.set_exclusive_zone(win, -1);   // under the panel's zone too
        GtkLayerShell.set_keyboard_mode(win, GtkLayerShell.KeyboardMode.NONE);
        win.present();
        win.get_surface().set_input_region(new Cairo.Region());   // clicks pass through
        wins.set(mon, win);
    }
}

int main(string[] args) {
    var app = new Gtk.Application("org.lumenshell.Background", ApplicationFlags.DEFAULT_FLAGS);
    app.activate.connect(() => {
        if (!GtkLayerShell.is_supported()) {
            printerr("lumen-background: the compositor has no layer-shell\n");
            return;
        }
        if (wins != null) return;
        app.hold();
        wins = new HashTable<Gdk.Monitor, Gtk.Window>(direct_hash, direct_equal);
        load();
        Gdk.Display.get_default().get_monitors().items_changed.connect((p, r, a) => reconcile(app));
        reconcile(app);
        // Settings saves by rename; a GLib file monitor watches the directory, so it sees that.
        try {
            ini_monitor = File.new_for_path(Paths.wallpaper_ini()).monitor_file(FileMonitorFlags.WATCH_MOVES);
            ini_monitor.changed.connect((f, o, ev) => load());
        } catch (Error e) {
            warning("lumen-background: no live reload: %s", e.message);
        }
    });
    return app.run(args);
}
