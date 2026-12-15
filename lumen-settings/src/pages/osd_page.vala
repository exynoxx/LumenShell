using LumenCommon;

namespace LumenSettings {

    public class OsdPage : GLib.Object, SettingsPage {
        public string id        { owned get { return "osd"; } }
        public string title     { owned get { return "OSD"; } }
        public string icon_name { owned get { return "lumen-settings-osd"; } }

        JsonRows rows;

        public Gtk.Widget build() {
            rows = new JsonRows(new JsonStore(Paths.osd_json()));

            var page = new Adw.PreferencesPage();

            var placement = new Adw.PreferencesGroup() { title = "Placement" };
            string[] pos_labels = {
                "Top left", "Top center", "Top right",
                "Center",
                "Bottom left", "Bottom center", "Bottom right",
            };
            string[] pos_values = {
                "top-left", "top-center", "top-right",
                "center",
                "bottom-left", "bottom-center", "bottom-right",
            };
            placement.add(rows.combo_row("osd.position", "Position", pos_labels, pos_values,
                "bottom-center"));
            placement.add(rows.int_row("osd.margin", "Margin from edge", 0, 400, 1, 76, "Pixels"));
            page.add(placement);

            var size = new Adw.PreferencesGroup() { title = "Size" };
            size.add(rows.int_row("osd.width",  "Width",  100, 800, 1, 360, "Pixels"));
            size.add(rows.int_row("osd.height", "Height", 24,  200, 1, 56,  "Pixels"));
            page.add(size);

            var behavior = new Adw.PreferencesGroup() { title = "Behavior" };
            behavior.add(rows.int_row("osd.timeout-ms", "Timeout", 200, 10000, 100, 1500, "Milliseconds"));
            page.add(behavior);

            var spacing = new Adw.PreferencesGroup() { title = "Spacing" };
            spacing.add(rows.int_row("osd.padding-x",       "Horizontal padding", 0, 100, 1, 22, "Pixels"));
            spacing.add(rows.int_row("osd.padding-y",       "Vertical padding",   0, 100, 1, 10, "Pixels"));
            spacing.add(rows.int_row("osd.content-spacing", "Content gap",        0, 60,  1, 14, "Pixels"));
            page.add(spacing);

            var colors = new Adw.PreferencesGroup() { title = "Colors" };
            colors.add(rows.color_row("osd.background",     "OSD background", "#000000bf"));
            colors.add(rows.color_row("osd.text",           "OSD text",       "#ffffffff"));
            colors.add(rows.color_row("osd.progress.track", "Progress track", "#ffffff26"));
            colors.add(rows.color_row("osd.progress.fill",  "Progress fill",  "#ffffffff"));
            page.add(colors);

            return page;
        }

        public override string? restart_target() { return "lumen-osd"; }
    }
}
