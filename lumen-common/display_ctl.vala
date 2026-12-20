using GLib;

/* Live-only: never rewrites wayfire.ini [output:*], so it can't fight the
 * lumen-settings layout. Every Wayland step is synchronous; no main loop. */
public class DisplayCtl {

    public enum Mode {
        INTERNAL_ONLY,
        EXTEND,
        EXTERNAL_ONLY;

        public string label() {
            switch (this) {
                case INTERNAL_ONLY: return "Built-in display";
                case EXTERNAL_ONLY: return "External display";
                default:            return "Extend";
            }
        }
        // Symbolic icons, all shipped by Adwaita.
        public string icon() {
            switch (this) {
                case INTERNAL_ONLY: return "video-single-display-symbolic";
                case EXTERNAL_ONLY: return "video-display-symbolic";
                default:            return "video-joined-displays-symbolic";
            }
        }
        // key()/parse() are inverses and the lumen-osd ↔ lumen-osdctl contract.
        public string key() {
            switch (this) {
                case INTERNAL_ONLY: return "internal";
                case EXTERNAL_ONLY: return "external";
                default:            return "extend";
            }
        }
        public static Mode? parse(string s) {
            switch (s.down()) {
                case "internal": return INTERNAL_ONLY;
                case "extend":   return EXTEND;
                case "external": return EXTERNAL_ONLY;
                default:         return null;
            }
        }
    }

    // Refresh stays integer mHz: no float, so no locale decimal separator.
    public class HeadMode {
        public int  width;
        public int  height;
        public int  refresh_mhz;
        public bool preferred;
    }

    public class Head {
        public int    idx;
        public string name;         // connector, e.g. "eDP-1"
        public string identity;     // EDID-based key (DisplayProfileStore)
        public bool   enabled;
        public int    pos_x;
        public int    pos_y;
        public int    transform;
        public double scale;
        public int    w_mm;         // physical size, 0 = unknown
        public int    h_mm;
        public GenericArray<HeadMode> modes = new GenericArray<HeadMode>();
        public HeadMode? current_mode;

        public bool is_internal() {
            return DisplayProfileStore.is_internal(name);
        }

        public HeadMode? pick_mode() {
            return current_mode ?? preferred_mode();
        }

        public HeadMode? preferred_mode() {
            for (int i = 0; i < modes.length; i++)
                if (modes.get(i).preferred) return modes.get(i);
            return modes.length > 0 ? modes.get(0) : null;
        }

        // Logical width: 90/270 transforms swap axes, scale shrinks the mode.
        public int width_on_screen(HeadMode m) {
            bool portrait = (transform % 2) != 0;
            return DisplayProfileStore.logical(portrait ? m.height : m.width, scale);
        }

        // Scale for a head no profile covers: Wayfire's 1.0 (or 0, disabled since
        // connect) means "never configured",
        // so the EDID default applies; anything else was chosen on purpose.
        public double unconfigured_scale() {
            var m = preferred_mode();
            if (m == null || (scale > 0 && Math.fabs(scale - 1.0) > 0.001)) return scale;
            return DisplayProfileStore.default_scale(m.width, m.height, w_mm, h_mm);
        }

        public DisplayOutputState to_state() {
            var m = current_mode;
            return new DisplayOutputState() {
                enabled = enabled,
                width = m != null ? m.width : 0, height = m != null ? m.height : 0,
                refresh_mhz = m != null ? m.refresh_mhz : 0,
                x = pos_x, y = pos_y, transform = transform, scale = scale,
            };
        }
    }

    // Owned for the lifetime of the process: the vapi frees a Wl.Display with
    // wl_display_disconnect when it goes out of scope, which would tear the
    // protocol out from under wlhooks.
    private static Wl.Display? wl = null;
    private static bool tried_init = false;

    private static bool ensure_init() {
        if (tried_init) return WLHooks.output_mgmt_available();
        tried_init = true;

        string sock = Environment.get_variable("WAYLAND_DISPLAY") ?? "wayland-0";
        wl = new Wl.Display.connect(sock);
        if (wl == null) {
            warning("cannot connect to Wayland display '%s' (not running under Wayfire?)", sock);
            return false;
        }
        if (WLHooks.output_mgmt_init((!) wl) != 0) {
            warning("compositor lacks wlr-output-management-v1");
            return false;
        }
        return true;
    }

    private static GenericArray<Head> enumerate() {
        return ensure_init() ? read_heads() : new GenericArray<Head>();
    }

    // The caller has already run output_mgmt_init (lumen-session owns its own display).
    public static GenericArray<Head> read_heads() {
        var heads = new GenericArray<Head>();
        WLHooks.output_mgmt_refresh();

        var by_name = new HashTable<string, Head>(str_hash, str_equal);
        WLHooks.output_mgmt_for_each_head((idx, name, desc, enabled, x, y, transform, scale) => {
            var h = new Head();
            h.idx = idx;
            h.name = name;
            h.enabled = enabled;
            h.pos_x = x; h.pos_y = y;
            h.transform = transform;
            h.scale = scale;
            WLHooks.output_mgmt_head_physical_size(idx, out h.w_mm, out h.h_mm);
            heads.add(h);
            by_name.set(name, h);
        });

        WLHooks.output_mgmt_for_each_head_identity((idx, name, make, model, serial, desc) => {
            by_name.get(name).identity = DisplayProfileStore.identity_for(make, model, serial, desc, name);
        });

        var ids = new GenericArray<string>();
        var names = new GenericArray<string>();
        for (int i = 0; i < heads.length; i++) {
            ids.add(heads.get(i).identity);
            names.add(heads.get(i).name);
        }
        DisplayProfileStore.disambiguate(ids, names);
        for (int i = 0; i < heads.length; i++) heads.get(i).identity = ids.get(i);

        for (int i = 0; i < heads.length; i++) {
            var h = heads.get(i);
            WLHooks.output_mgmt_for_each_mode(h.idx, (hidx, w, ht, mhz, preferred, current) => {
                var m = new HeadMode();
                m.width = w; m.height = ht; m.refresh_mhz = mhz; m.preferred = preferred;
                h.modes.add(m);
                if (current) h.current_mode = m;
            });
        }
        return heads;
    }

    private static bool has_internal(GenericArray<Head> heads) {
        for (int i = 0; i < heads.length; i++)
            if (heads.get(i).is_internal()) return true;
        return false;
    }
    private static bool has_external(GenericArray<Head> heads) {
        for (int i = 0; i < heads.length; i++)
            if (!heads.get(i).is_internal()) return true;
        return false;
    }

    private static Mode current_state(GenericArray<Head> heads) {
        bool internal_on = false, external_on = false;
        for (int i = 0; i < heads.length; i++) {
            var h = heads.get(i);
            if (!h.enabled) continue;
            if (h.is_internal()) internal_on = true;
            else external_on = true;
        }
        if (internal_on && !external_on) return Mode.INTERNAL_ONLY;
        if (external_on && !internal_on) return Mode.EXTERNAL_ONLY;
        return Mode.EXTEND;   // both on (or, defensively, none)
    }

    // Never produce a layout that blanks every screen.
    private static Mode resolve(GenericArray<Head> heads, Mode mode) {
        if (mode == Mode.INTERNAL_ONLY && !has_internal(heads)) return Mode.EXTERNAL_ONLY;
        if (mode == Mode.EXTERNAL_ONLY && !has_external(heads)) return Mode.INTERNAL_ONLY;
        return mode;
    }

    // Snapshot a live EXTEND layout into the shared profile store so the canned
    // left-to-right builder doesn't clobber a custom arrangement. Never save other
    // modes: lumen-session would restore them on every hotplug of this set.
    private static void maybe_save_extend(GenericArray<Head> heads) {
        if (current_state(heads) != Mode.EXTEND) return;

        var prof = new DisplayProfile();
        for (int i = 0; i < heads.length; i++) {
            var h = heads.get(i);
            prof.outputs.add(h.identity);
            prof.states.set(h.identity, h.to_state());
        }
        DisplayProfileStore.save_or_update(prof);
    }

    // Only a profile enabling every head counts as an EXTEND layout.
    private static DisplayProfile? extend_profile(GenericArray<Head> heads) {
        var keys = new GenericArray<string>();
        for (int i = 0; i < heads.length; i++) keys.add(heads.get(i).identity);

        var prof = DisplayProfileStore.match(keys);
        if (prof == null) return null;

        for (int i = 0; i < heads.length; i++) {
            var st = prof.states.get(heads.get(i).identity);
            if (st == null || !st.enabled || st.width <= 0 || st.height <= 0) return null;
        }
        return prof;
    }

    private static bool build_and_apply(GenericArray<Head> heads, Mode mode) {
        DisplayProfile? saved = (mode == Mode.EXTEND) ? extend_profile(heads) : null;

        var ordered = new GenericArray<Head>();
        for (int i = 0; i < heads.length; i++)
            if (heads.get(i).is_internal()) ordered.add(heads.get(i));
        for (int i = 0; i < heads.length; i++)
            if (!heads.get(i).is_internal()) ordered.add(heads.get(i));

        if (!config_begin()) return false;

        int enabled_count = 0;
        int x = 0;
        for (int i = 0; i < ordered.length; i++) {
            var h = ordered.get(i);
            bool on;
            switch (mode) {
                case Mode.INTERNAL_ONLY: on =  h.is_internal(); break;
                case Mode.EXTERNAL_ONLY: on = !h.is_internal(); break;
                default:                 on =  true;            break;   // EXTEND
            }
            if (!on) {
                WLHooks.output_mgmt_config_disable(h.name);
                continue;
            }

            var st = (saved != null) ? saved.states.get(h.identity) : null;
            if (st != null) {
                WLHooks.output_mgmt_config_enable_scaled(h.name, st.width, st.height,
                    st.refresh_mhz, st.x, st.y, st.transform, st.scale);
                enabled_count++;
                continue;
            }

            var m = h.pick_mode();
            if (m == null) {
                WLHooks.output_mgmt_config_disable(h.name);
                continue;
            }
            WLHooks.output_mgmt_config_enable_scaled(h.name, m.width, m.height,
                m.refresh_mhz, x, 0, h.transform, h.scale);
            x += h.width_on_screen(m);
            enabled_count++;
        }

        // Never blank every screen; the next config_begin frees the abandoned config.
        if (enabled_count == 0) {
            warning("refusing to apply a layout that enables no output");
            return false;
        }

        int rc = WLHooks.output_mgmt_config_apply();
        if (rc != 0) {
            warning("output configuration rejected by the compositor (rc=%d)", rc);
            return false;
        }
        return true;
    }

    // The serial only exists once a manager `done` has arrived; drain once and
    // retry if it hasn't yet.
    private static bool config_begin() {
        if (WLHooks.output_mgmt_config_begin() == 0) return true;
        WLHooks.output_mgmt_refresh();
        if (WLHooks.output_mgmt_config_begin() == 0) return true;
        warning("no output-configuration serial available");
        return false;
    }

    // Returns the mode actually applied (after guards), or null on failure.
    public static Mode? apply(Mode requested) {
        var heads = enumerate();
        if (heads.length == 0) {
            warning("no outputs reported (not running under Wayfire?)");
            return null;
        }
        maybe_save_extend(heads);
        var mode = resolve(heads, requested);
        if (!build_and_apply(heads, mode)) return null;
        return mode;
    }

    public static Mode? current() {
        var heads = enumerate();
        if (heads.length == 0) return null;
        // The picker calls this on open: capture EXTEND before the user cycles away.
        maybe_save_extend(heads);
        return current_state(heads);
    }

    public static Mode? cycle() {
        var heads = enumerate();
        if (heads.length == 0) {
            warning("no outputs reported (not running under Wayfire?)");
            return null;
        }
        maybe_save_extend(heads);
        Mode next;
        if (!has_external(heads)) {
            next = Mode.INTERNAL_ONLY;
        } else if (!has_internal(heads)) {
            next = Mode.EXTERNAL_ONLY;   // only externals — nothing to cycle to
        } else {
            switch (current_state(heads)) {
                case Mode.INTERNAL_ONLY: next = Mode.EXTEND;        break;
                case Mode.EXTEND:        next = Mode.EXTERNAL_ONLY; break;
                default:                 next = Mode.INTERNAL_ONLY; break;
            }
        }
        if (!build_and_apply(heads, next)) return null;
        return next;
    }
}
