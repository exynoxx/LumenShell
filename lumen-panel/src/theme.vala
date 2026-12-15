public class Theme : GLib.Object {

    // Set by install(), which App.activate() runs before building any widget;
    // never-instantiated class, so no static initializer.
    static LumenCommon.Palette palette;

    // For code paths that draw with Gdk.RGBA, where CSS @-references don't apply.
    public static Gdk.RGBA color (string json_key, string fallback) {
        return palette.color(json_key, fallback);
    }

    // A key from install()'s defaults with its alpha scaled, like CSS alpha(@key, a).
    public static Gdk.RGBA rgba (string json_key, float alpha = 1f) {
        var c = palette.color(json_key, "rgba(0,0,0,0)");
        c.alpha *= alpha;
        return c;
    }

    public static void install () {
        // Defaults mirror default-theme.json. The auto-hide backdrop shares the
        // panel's RGB by default but has its own alpha (settings syncs the RGB).
        palette = new LumenCommon.Palette(Utils.THEME_FILE, {
            "panel_background",          "rgba(0,0,0,0)",
            "tray_background",           "rgba(17,20,31,0.97)",
            "tray_icon_hover",           "rgba(41,46,66,1)",
            "app_hover",                 "rgba(255,255,255,0.20)",
            "app_active_underline",      "rgba(0,44,230,1)",
            "panel_autohide_background", "rgba(17,20,31,0.5)",
            "app_indicator",             "rgba(255,255,255,1)",
            "tray_text",                 "rgba(255,255,255,1)",
            "tray_text_secondary",       "rgba(235,235,245,0.6)",
            "cc_card",                   "rgba(255,255,255,0.07)",
            "cc_button",                 "rgba(255,255,255,0.1)",
            "cc_row_hover",              "rgba(255,255,255,0.06)",
            "cc_separator",              "rgba(255,255,255,0.1)",
            "cc_track",                  "rgba(255,255,255,0.16)",
            "cc_accent",                 "rgba(10,132,255,1)",
            "cc_on_accent",              "rgba(255,255,255,1)",
            "cc_field_error",            "rgba(58,30,36,1)",
        });
        var colors = palette.define_colors();
        LumenCommon.Css.install_resource("/dev/lumen/panel/style.css", colors);
        LumenCommon.Css.install_resource("/dev/lumen/panel/strip.css", colors, PanelConfig.k);
    }
}
