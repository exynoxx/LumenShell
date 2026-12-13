public class Theme {
    // Theme is never instantiated, so non-const static initializers (emitted
    // into class_init) would never run; load() assigns every field instead.
    public static Gdk.RGBA text;              // primary text (clock, name)
    public static Gdk.RGBA muted_text;        // date, hints
    public static Gdk.RGBA entry_background;
    public static Gdk.RGBA entry_error;
    public static Gdk.RGBA scrim;             // tint over the blurred wallpaper
    public static Gdk.RGBA backdrop;          // base under the wallpaper (shows through blur edges)
    public static Gdk.RGBA text_shadow;

    public static string background_image;    // fallback when no blurred wallpaper ("" = solid)
    public static int    clock_font_size;
    public static int    date_font_size;
    public static int    avatar_size;
    public static int    blur_radius;         // light GSK frost over the wallpaper
    public static int    idle_timeout_ms;     // ext-idle-notify-v1; 0 disables auto-lock
    public static int    failure_backoff_ms;
    public static bool   show_power_menu;

    public static void load() {
        var t = new LumenCommon.ThemeJson(Utils.THEME_FILE);
        text               = t.get_color("lockscreen.text", "rgba(255,255,255,1)");
        muted_text         = t.get_color("lockscreen.muted-text", "rgba(90%,90%,94%,0.75)");
        entry_background   = t.get_color("lockscreen.entry-background", "rgba(255,255,255,0.18)");
        entry_error        = t.get_color("lockscreen.entry-error", "rgba(95%,42%,42%,1)");
        scrim              = t.get_color("lockscreen.scrim", "rgba(0,0,0,0.35)");
        backdrop           = t.get_color("lockscreen.backdrop", "black");
        text_shadow        = t.get_color("lockscreen.text-shadow", "rgba(0,0,0,0.5)");
        background_image   = t.get_str("lockscreen.background-image", "");
        clock_font_size    = t.get_int("lockscreen.clock-font-size", 96);
        date_font_size     = t.get_int("lockscreen.date-font-size", 18);
        avatar_size        = t.get_int("lockscreen.avatar-size", 256);
        blur_radius        = t.get_int("lockscreen.blur-radius", 12);
        idle_timeout_ms    = t.get_int("lockscreen.idle-timeout-ms", 300000);
        failure_backoff_ms = t.get_int("lockscreen.failure-backoff-ms", 3000);
        show_power_menu    = t.get_bool("lockscreen.show-power-menu", true);
    }

    static Gtk.CssProvider? provider;

    // Called on every lock: the daemon is never restarted for a theme change,
    // so theme.json is re-read and the one provider reloaded in place.
    public static void apply() {
        load();
        if (provider == null) {
            provider = new Gtk.CssProvider();
            Gtk.StyleContext.add_provider_for_display((!) Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        }
        try {
            var css = resources_lookup_data("/org/lumenshell/lockscreen/res/style.css", ResourceLookupFlags.NONE);
            provider.load_from_string(generate_root_css() + "\n" + (string) css.get_data());
        } catch (Error e) {
            warning("failed to load style.css: %s", e.message);
        }
    }

    // @define-color tokens consumed by res/style.css for the stock widgets.
    static string generate_root_css() {
        return ("@define-color lockscreen_text %s;\n"             +
                "@define-color lockscreen_muted_text %s;\n"       +
                "@define-color lockscreen_entry_background %s;\n" +
                "@define-color lockscreen_entry_error %s;\n"      +
                "@define-color lockscreen_backdrop %s;\n"         +
                "@define-color lockscreen_text_shadow %s;\n").printf(
                    text.to_string(), muted_text.to_string(),
                    entry_background.to_string(), entry_error.to_string(),
                    backdrop.to_string(), text_shadow.to_string());
    }
}
