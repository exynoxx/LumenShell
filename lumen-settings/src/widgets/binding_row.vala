namespace LumenSettings {

    public class BindingRow : Adw.ActionRow {
        public signal void value_changed(string binding);

        Gtk.Button button;
        string current;
        bool grabbing = false;
        // Modifiers held during a grab with no other key yet; releasing one
        // commits a modifier-only binding such as "<super>".
        string[] pending_mods = {};
        Gtk.EventControllerKey key_ctl;
        Gtk.Entry entry;
        Gtk.GestureClick mouse;
        Gtk.Widget? mouse_host = null;

        public BindingRow(string title, string initial, string subtitle = "") {
            Object(title: title, subtitle: subtitle, use_markup: false);
            current = initial;

            button = new Gtk.Button.with_label(display_for(current));
            button.clicked.connect(start_grab);
            button.valign = Gtk.Align.CENTER;
            add_suffix(button);

            // Typed fallback for what can't be pressed, e.g. a combo the
            // compositor itself still eats.
            var edit = new Gtk.Button.from_icon_name("document-edit-symbolic") {
                valign = Gtk.Align.CENTER, tooltip_text = "Type binding",
            };
            edit.add_css_class("flat");
            add_suffix(edit);
            entry = new Gtk.Entry() {
                visible = false, valign = Gtk.Align.CENTER,
                placeholder_text = "super+shift+lclick",
            };
            add_suffix(entry);
            edit.clicked.connect(() => {
                entry.visible = !entry.visible;
                if (!entry.visible) return;
                entry.text = current ?? "";
                entry.remove_css_class("error");
                entry.grab_focus();
            });
            entry.changed.connect(() => entry.remove_css_class("error"));
            entry.activate.connect(() => {
                var v = BindingText.normalize(entry.text);
                if (v == null) {
                    entry.add_css_class("error");
                    return;
                }
                entry.visible = false;
                commit(v);
            });

            key_ctl = new Gtk.EventControllerKey();
            key_ctl.key_pressed.connect(on_key_pressed);
            key_ctl.key_released.connect(on_key_released);
            button.add_controller(key_ctl);

            var rclick = new Gtk.GestureClick() { button = Gdk.BUTTON_SECONDARY };
            rclick.pressed.connect((n, x, y) => {
                current = "";
                button.label = display_for(current);
                value_changed(current);
            });
            button.add_controller(rclick);

            // Mouse buttons during a grab: on the window root, capture phase, so a
            // click anywhere is seen first and claiming it cancels the button's own
            // click (which would otherwise restart the grab on release).
            mouse = new Gtk.GestureClick() { button = 0 };
            mouse.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            mouse.pressed.connect((n, x, y) => {
                if (!grabbing) return;
                mouse.set_state(Gtk.EventSequenceState.CLAIMED);
                string? btn = button_token(mouse.get_current_button());
                if (btn == null) return;
                commit(mods_from_state(mouse.get_current_event_state()) + btn);
            });
        }

        void start_grab() {
            grabbing = true;
            pending_mods = {};
            button.label = "Press a key or click...";
            button.grab_focus();
            if (mouse_host == null) {
                mouse_host = button.get_root() as Gtk.Widget;
                mouse_host?.add_controller(mouse);
            }
            // Otherwise Wayfire keeps its own bindings (e.g. toggle=<super>)
            // and swallows the events before they reach us.
            toplevel()?.inhibit_system_shortcuts(null);
        }

        void end_grab() {
            grabbing = false;
            toplevel()?.restore_system_shortcuts();
            // Detach after the current event: we may be inside mouse.pressed.
            if (mouse_host != null) Idle.add(() => {
                if (!grabbing && mouse_host != null) { mouse_host.remove_controller(mouse); mouse_host = null; }
                return Source.REMOVE;
            });
            button.label = display_for(current);
        }

        void commit(string v) {
            current = v;
            end_grab();
            value_changed(current);
        }

        Gdk.Toplevel? toplevel() {
            return button.get_native()?.get_surface() as Gdk.Toplevel;
        }

        static string mods_from_state(Gdk.ModifierType state) {
            var sb = new StringBuilder();
            if ((state & Gdk.ModifierType.SHIFT_MASK)   != 0) sb.append("<shift> ");
            if ((state & Gdk.ModifierType.CONTROL_MASK) != 0) sb.append("<ctrl> ");
            if ((state & Gdk.ModifierType.ALT_MASK)     != 0) sb.append("<alt> ");
            if ((state & Gdk.ModifierType.SUPER_MASK)   != 0) sb.append("<super> ");
            if ((state & Gdk.ModifierType.META_MASK)    != 0) sb.append("<meta> ");
            return sb.str;
        }

        static string? button_token(uint b) {
            switch (b) {
                case 1: return "BTN_LEFT";
                case 2: return "BTN_MIDDLE";
                case 3: return "BTN_RIGHT";
                case 8: return "BTN_SIDE";
                case 9: return "BTN_EXTRA";
                default: return null;
            }
        }

        bool on_key_pressed(uint keyval, uint keycode, Gdk.ModifierType state) {
            if (!grabbing) return false;
            if (keyval == Gdk.Key.Escape) {
                end_grab();
                return true;
            }
            if (is_modifier_only(keyval)) {
                string? m = modifier_token(keyval);
                if (m != null && !(m in pending_mods)) pending_mods += m;
                return true;
            }
            pending_mods = {};

            var sb = new StringBuilder(mods_from_state(state));

            // Wayfire matches evdev codes, not keysyms: PrtSc is keysym Print
            // but evdev KEY_SYSRQ, so name the hardware key (xkb keycode - 8).
            string? token = Evdev.event_code_get_name(Evdev.EV_KEY, keycode - 8);
            if (token == null) {
                string? name = Gdk.keyval_name(keyval);
                if (name == null || name == "") name = "Unknown";
                token = name.up();
                if (!token.has_prefix("KEY_") && !token.has_prefix("BTN_")) {
                    token = "KEY_" + token;
                }
            }

            sb.append(token);
            commit(sb.str);
            return true;
        }

        void on_key_released(uint keyval, uint keycode, Gdk.ModifierType state) {
            if (!grabbing || pending_mods.length == 0 || !is_modifier_only(keyval)) return;
            // Canonical order, matching the key-press path.
            var sb = new StringBuilder();
            foreach (var m in new string[] { "<shift>", "<ctrl>", "<alt>", "<super>", "<meta>" }) {
                if (m in pending_mods) sb.append(m).append(" ");
            }
            pending_mods = {};
            commit(sb.str.strip());
        }

        static string? modifier_token(uint keyval) {
            if (keyval == Gdk.Key.Shift_L   || keyval == Gdk.Key.Shift_R)   return "<shift>";
            if (keyval == Gdk.Key.Control_L || keyval == Gdk.Key.Control_R) return "<ctrl>";
            if (keyval == Gdk.Key.Alt_L     || keyval == Gdk.Key.Alt_R)     return "<alt>";
            if (keyval == Gdk.Key.Super_L   || keyval == Gdk.Key.Super_R)   return "<super>";
            if (keyval == Gdk.Key.Meta_L    || keyval == Gdk.Key.Meta_R)    return "<meta>";
            return null;
        }

        static bool is_modifier_only(uint keyval) {
            return keyval == Gdk.Key.Shift_L     || keyval == Gdk.Key.Shift_R
                || keyval == Gdk.Key.Control_L   || keyval == Gdk.Key.Control_R
                || keyval == Gdk.Key.Alt_L       || keyval == Gdk.Key.Alt_R
                || keyval == Gdk.Key.Super_L     || keyval == Gdk.Key.Super_R
                || keyval == Gdk.Key.Meta_L      || keyval == Gdk.Key.Meta_R
                || keyval == Gdk.Key.Caps_Lock;
        }

        static string display_for(string s) {
            if (s == null || s == "" || s == "none") return "Unset";
            return s;
        }
    }
}
