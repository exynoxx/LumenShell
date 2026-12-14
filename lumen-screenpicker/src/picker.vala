const string PICKER_CSS = """
    window.sp-backdrop { background-color: alpha(black, 0.55); }
    window.sp-backdrop.selected {
        box-shadow: inset 0 0 0 4px @cc_accent, inset 0 0 64px alpha(@cc_accent, 0.6);
    }
    .sp-banner {
        background-color: @tray_background; color: @tray_text;
        border-radius: 999px; padding: 14px 28px;
    }
    .sp-banner-title { font-size: 18pt; font-weight: bold; }
    window.sp-card-window { background: none; }
    .sp-card {
        background-color: @tray_background; color: @tray_text;
        border-radius: 22px; padding: 26px;
    }
    .sp-title { font-size: 16pt; font-weight: bold; }
    .sp-dim   { color: @tray_text_secondary; }
    button.sp-tile {
        background: @cc_button; color: @tray_text; box-shadow: none;
        border: 2px solid transparent; border-radius: 10px; padding: 4px; outline: none;
    }
    button.sp-tile:hover    { background: @cc_card; }
    button.sp-tile.selected { background: alpha(@cc_accent, 0.25); border-color: @cc_accent; }
    .sp-tile-name { font-weight: bold; }
    button.sp-cancel, button.sp-share {
        border-radius: 999px; padding: 8px 22px; box-shadow: none; border: none;
    }
    button.sp-cancel { background: @cc_button; color: @tray_text; }
    button.sp-share  { background: @cc_accent; color: @cc_on_accent; font-weight: bold; }
""";

const int MAP_W = 480;
const int MAP_H = 240;
const int TILE_GAP = 3;

string monitor_name(Gdk.Monitor m) {
    var c = m.connector;
    if (c.has_prefix("eDP") || c.has_prefix("LVDS") || c.has_prefix("DSI")) return "Built-in display";
    return (m.model != null && m.model != "" && m.model != "Unknown") ? m.model : c;
}

string monitor_details(Gdk.Monitor m) {
    var g = m.geometry;
    var res = "%d × %d".printf((int) Math.round(g.width * m.get_scale()), (int) Math.round(g.height * m.get_scale()));
    return monitor_name(m) == m.connector ? res : m.connector + " · " + res;
}

// The real monitor's dimmed surface; lit up while its tile is selected.
class Backdrop : Gtk.Window {
    private Gtk.Box banner;

    public Backdrop(Gdk.Monitor m) {
        GtkLayerShell.init_for_window(this);
        GtkLayerShell.set_namespace(this, "lumen-screenpicker");
        GtkLayerShell.set_layer(this, GtkLayerShell.Layer.OVERLAY);
        GtkLayerShell.set_monitor(this, m);
        GtkLayerShell.set_exclusive_zone(this, -1);
        foreach (var e in new GtkLayerShell.Edge[] { TOP, BOTTOM, LEFT, RIGHT })
            GtkLayerShell.set_anchor(this, e, true);
        add_css_class("sp-backdrop");

        banner = new Gtk.Box(Gtk.Orientation.VERTICAL, 2) {
            halign = Gtk.Align.CENTER, valign = Gtk.Align.START, margin_top = 72, visible = false,
        };
        banner.add_css_class("sp-banner");
        var title = new Gtk.Label("This screen will be shared");
        title.add_css_class("sp-banner-title");
        var sub = new Gtk.Label("%s — %s".printf(monitor_name(m), monitor_details(m)));
        sub.add_css_class("sp-dim");
        banner.append(title);
        banner.append(sub);
        child = banner;
    }

    public void set_selected(bool on) {
        if (on) add_css_class("selected"); else remove_css_class("selected");
        banner.visible = on;
    }
}

// Card (on whichever output the compositor gives an unpinned surface, i.e. the
// focused one) + one Backdrop per monitor. Selection = last focused tile.
class Picker : GLib.Object {
    public signal void done(string? connector);

    private Gdk.Monitor[] mons = {};
    private Backdrop[] backdrops = {};
    private Gtk.Button[] tiles = {};
    private int selected = 0;
    private bool placed = false;
    private Gtk.Window card;

    public bool empty { get { return mons.length == 0; } }

    public Picker() {
        var live = LumenCommon.Monitors.live();
        foreach (var m in live.data)
            if (m.connector != null) mons += m;
        if (empty) return;

        var file = LumenCommon.Paths.theme_file("LUMEN_THEME_FILE", "theme.json", "lumen-panel/default-theme.json");
        var pal = new LumenCommon.Palette(file, {
            "tray_background", "#11141FF7", "tray_text", "#FFFFFF", "tray_text_secondary", "rgba(235,235,245,0.6)",
            "cc_card", "rgba(255,255,255,0.07)", "cc_button", "rgba(255,255,255,0.1)",
            "cc_accent", "#0A84FF", "cc_on_accent", "#FFFFFF",
        });
        LumenCommon.Css.install(pal.define_colors() + PICKER_CSS);

        foreach (var m in mons) backdrops += new Backdrop(m);
        build_card();
        card.set_focus(tiles[0]);
        select(0);
    }

    public void present() {
        foreach (var b in backdrops) b.present();
        card.present();
    }

    private void build_card() {
        card = new Gtk.Window();
        GtkLayerShell.init_for_window(card);
        GtkLayerShell.set_namespace(card, "lumen-screenpicker");
        GtkLayerShell.set_layer(card, GtkLayerShell.Layer.OVERLAY);
        GtkLayerShell.set_keyboard_mode(card, GtkLayerShell.KeyboardMode.EXCLUSIVE);
        card.add_css_class("sp-card-window");

        var box = new Gtk.Box(Gtk.Orientation.VERTICAL, 6);
        box.add_css_class("sp-card");
        var title = new Gtk.Label("Share your screen") { xalign = 0 };
        title.add_css_class("sp-title");
        var sub = new Gtk.Label("The app will see everything on the screen you choose.") { xalign = 0 };
        sub.add_css_class("sp-dim");
        box.append(title);
        box.append(sub);
        box.append(build_map());

        var cancel = new Gtk.Button.with_label("Cancel");
        cancel.add_css_class("sp-cancel");
        cancel.clicked.connect(() => done(null));
        var share = new Gtk.Button.with_label("Share");
        share.add_css_class("sp-share");
        share.clicked.connect(() => done(mons[selected].connector));
        var buttons = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 10) { halign = Gtk.Align.END, margin_top = 12 };
        buttons.append(cancel);
        buttons.append(share);
        box.append(buttons);
        card.child = box;

        var keys = new Gtk.EventControllerKey();
        keys.key_pressed.connect((keyval) => {
            if (keyval != Gdk.Key.Escape) return false;
            done(null);
            return true;
        });
        ((Gtk.Widget) card).add_controller(keys);

        ((Gtk.Widget) card).realize.connect(() => card.get_surface().enter_monitor.connect((m) => {
            if (placed) return;
            placed = true;
            for (int i = 0; i < mons.length; i++)
                if (mons[i] == m) tiles[i].grab_focus();
        }));
    }

    private Gtk.Widget build_map() {
        int x0 = int.MAX, y0 = int.MAX, x1 = int.MIN, y1 = int.MIN;
        foreach (var m in mons) {
            var g = m.geometry;
            x0 = int.min(x0, g.x); y0 = int.min(y0, g.y);
            x1 = int.max(x1, g.x + g.width); y1 = int.max(y1, g.y + g.height);
        }
        double s = double.min((double) MAP_W / (x1 - x0), (double) MAP_H / (y1 - y0));

        var map = new Gtk.Fixed() { halign = Gtk.Align.CENTER, margin_top = 18, margin_bottom = 6 };
        map.set_size_request((int) ((x1 - x0) * s), (int) ((y1 - y0) * s));
        for (int i = 0; i < mons.length; i++) {
            var g = mons[i].geometry;
            var tile = build_tile(i);
            tile.set_size_request((int) (g.width * s) - 2 * TILE_GAP, (int) (g.height * s) - 2 * TILE_GAP);
            map.put(tile, (g.x - x0) * s + TILE_GAP, (g.y - y0) * s + TILE_GAP);
            tiles += tile;
        }
        return map;
    }

    private Gtk.Button build_tile(int i) {
        var m = mons[i];
        var name = new Gtk.Label(monitor_name(m)) { ellipsize = Pango.EllipsizeMode.END };
        name.add_css_class("sp-tile-name");
        var details = new Gtk.Label(monitor_details(m)) { wrap = true, justify = Gtk.Justification.CENTER };
        details.add_css_class("sp-dim");
        var labels = new Gtk.Box(Gtk.Orientation.VERTICAL, 2) { valign = Gtk.Align.CENTER };
        labels.append(name);
        labels.append(details);

        var tile = new Gtk.Button() { child = labels };
        tile.add_css_class("sp-tile");
        tile.clicked.connect(() => done(m.connector));

        var focus = new Gtk.EventControllerFocus();
        focus.enter.connect(() => select(i));
        tile.add_controller(focus);
        var hover = new Gtk.EventControllerMotion();
        hover.enter.connect(() => tile.grab_focus());
        tile.add_controller(hover);
        return tile;
    }

    private void select(int i) {
        selected = i;
        for (int j = 0; j < mons.length; j++) {
            if (j == i) tiles[j].add_css_class("selected"); else tiles[j].remove_css_class("selected");
            backdrops[j].set_selected(j == i);
        }
    }
}
