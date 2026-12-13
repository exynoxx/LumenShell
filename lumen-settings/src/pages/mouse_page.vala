namespace LumenSettings {

    public class MousePage : GLib.Object, SettingsPage {
        public string id        { owned get { return "mouse"; } }
        public string title     { owned get { return "Mouse"; } }
        public string icon_name { owned get { return "lumen-settings-mouse"; } }

        InputSection input;

        public Gtk.Widget build() {
            input = new InputSection();

            var page = new Adw.PreferencesPage();

            string[] accel_labels = { "Default", "None", "Adaptive", "Flat" };
            string[] accel_values = { "default", "none", "adaptive", "flat" };

            var pointer = new Adw.PreferencesGroup() { title = "Pointer" };
            pointer.add(input.double_row("mouse_cursor_speed", "Pointer speed",
                -1.0, 1.0, 0.05, 0.0, 2, "−1 slowest, +1 fastest"));
            pointer.add(input.combo_row("mouse_accel_profile", "Acceleration profile",
                accel_labels, accel_values, "default"));
            page.add(pointer);

            var scrolling = new Adw.PreferencesGroup() { title = "Scrolling" };
            scrolling.add(input.bool_row("mouse_natural_scroll", "Natural scrolling",
                false));
            scrolling.add(input.double_row("mouse_scroll_speed", "Scroll speed",
                0.0, 10.0, 0.1, 1.0, 1));
            page.add(scrolling);

            var buttons = new Adw.PreferencesGroup() { title = "Buttons" };
            buttons.add(input.bool_row("middle_emulation", "Middle-click emulation",
                false, "Press left + right together"));
            buttons.add(input.bool_row("left_handed_mode", "Left-handed mode",
                false));
            page.add(buttons);

            return page;
        }
    }
}
