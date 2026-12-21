namespace LumenSettings.BindingText {

    const string[] MOD_ORDER = { "<shift>", "<ctrl>", "<alt>", "<super>", "<meta>" };

    // Loose user text -> Wayfire binding, e.g. "lclick+super+shift" ->
    // "<shift> <super> BTN_LEFT". "" / "none" -> "" (unset). null = unparseable.
    public string? normalize(string text) {
        string[] mods = {};
        string? main = null;
        bool clicked = false;
        foreach (var raw in GLib.Regex.split_simple("[\\s+<>,]+", text.strip())) {
            if (raw == "") continue;
            var t = raw.down();
            if (t == "none") continue;
            // Filler in "mouse left click"; a bare "click" means left.
            if (t == "mouse" || t == "click" || t == "button") {
                clicked = clicked || t == "click";
                continue;
            }
            var m = mod_alias(t);
            if (m != null) {
                if (!(m in mods)) mods += m;
                continue;
            }
            var k = key_alias(t);
            if (k == null || main != null) return null; // unknown, or two non-modifiers
            main = k;
        }
        if (main == null && clicked) main = "BTN_LEFT";
        var sb = new StringBuilder();
        foreach (var m in MOD_ORDER) if (m in mods) sb.append(m).append(" ");
        if (main != null) sb.append(main);
        return sb.str.strip();
    }

    string? mod_alias(string t) {
        switch (t) {
            case "shift": return "<shift>";
            case "ctrl": case "control": case "ctl": return "<ctrl>";
            case "alt": case "mod1": case "opt": case "option": return "<alt>";
            case "super": case "win": case "windows": case "logo": case "mod4": case "cmd": return "<super>";
            case "meta": return "<meta>";
            default: return null;
        }
    }

    string? key_alias(string t) {
        switch (t) {
            case "lclick": case "leftclick": case "left_click": case "lmb": case "left":
            case "button1": case "mouse1": return "BTN_LEFT";
            case "rclick": case "rightclick": case "right_click": case "rmb": case "right":
            case "button3": case "mouse2": return "BTN_RIGHT";
            case "mclick": case "middleclick": case "middle_click": case "mmb": case "middle":
            case "button2": case "mouse3": return "BTN_MIDDLE";
            case "back": case "mouse4": case "button8": return "BTN_SIDE";
            case "forward": case "mouse5": case "button9": return "BTN_EXTRA";
            case "return": return "KEY_ENTER";
            case "del": return "KEY_DELETE";
            case "ins": return "KEY_INSERT";
            case "pgup": return "KEY_PAGEUP";
            case "pgdn": case "pgdown": return "KEY_PAGEDOWN";
            case "print": case "prtsc": case "printscreen": return "KEY_SYSRQ";
            case "escape": return "KEY_ESC";
        }
        var up = t.up();
        // Only names libevdev knows, so typos don't reach wayfire.ini.
        if (up.has_prefix("KEY_") || up.has_prefix("BTN_"))
            return Evdev.event_code_from_name(Evdev.EV_KEY, up) >= 0 ? up : null;
        if (Evdev.event_code_from_name(Evdev.EV_KEY, "KEY_" + up) >= 0) return "KEY_" + up;
        if (Evdev.event_code_from_name(Evdev.EV_KEY, "BTN_" + up) >= 0) return "BTN_" + up;
        return null;
    }
}
