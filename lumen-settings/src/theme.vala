namespace LumenSettings {

    public class Theme : GLib.Object {
        public static string THEME_FILE {
            owned get {
                return LumenCommon.Paths.theme_file(
                    "LUMEN_SETTINGS_THEME_FILE", "theme.json",
                    "lumen-settings/default-settings-theme.json");
            }
        }

        static Gtk.CssProvider? provider = null;

        // Follows theme.json "theme.mode" (dark unless "light"); re-run after a theme
        // change, it swaps the previous provider out instead of stacking a new one.
        // Defaults are only the colors style.css references; extra theme.json keys still get emitted.
        public static void install() {
            bool light = new LumenCommon.ThemeJson(THEME_FILE).get_str("theme.mode", "dark") == "light";
            Adw.StyleManager.get_default().color_scheme = light ? Adw.ColorScheme.FORCE_LIGHT : Adw.ColorScheme.FORCE_DARK;
            var palette = new LumenCommon.Palette(THEME_FILE, {
                "settings_window_background", light ? "rgba(246,247,250,1)" : "rgba(26,29,39,1)",
                "settings_text",              light ? "#1C1E26" : "rgba(234,236,242,1)",
            });
            var display = (!) Gdk.Display.get_default();
            if (provider != null) Gtk.StyleContext.remove_provider_for_display(display, provider);
            try {
                var css = (string) resources_lookup_data("/org/lumenshell/settings/res/style.css", ResourceLookupFlags.NONE).get_data();
                provider = new Gtk.CssProvider();
                provider.load_from_string(palette.define_colors() + "\n" + css);
                Gtk.StyleContext.add_provider_for_display(display, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            } catch (Error e) {
                warning("failed to load style.css: %s", e.message);
            }
        }
    }
}
