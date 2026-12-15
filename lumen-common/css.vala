// The one CSS-provider install every GTK app does. Needs gtk4 only.
namespace LumenCommon.Css {
    public void install(string css) {
        var p = new Gtk.CssProvider();
        p.load_from_string(css);
        Gtk.StyleContext.add_provider_for_display((!) Gdk.Display.get_default(), p, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
    }

    // `prefix` (usually @define-color lines) goes first so the stylesheet can use it.
    // `scale` multiplies every (integer) px length in the stylesheet (not the prefix).
    public void install_resource(string resource, string prefix = "", double scale = 1.0) {
        try {
            var bytes = resources_lookup_data(resource, ResourceLookupFlags.NONE);
            var css = (string) bytes.get_data();
            if (scale != 1.0) css = scale_lengths(css, scale);
            install(prefix + "\n" + css);
        } catch (Error e) {
            warning("failed to load %s: %s", resource, e.message);
        }
    }

    string scale_lengths(string css, double scale) throws RegexError {
        return new Regex("(\\d+)px").replace_eval(css, -1, 0, 0, (m, sb) => {
            sb.append("%dpx".printf((int) Math.round(int.parse(m.fetch(1)) * scale)));
            return false;
        });
    }
}
