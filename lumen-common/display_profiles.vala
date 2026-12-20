using GLib;

// Layouts keyed by the SET of connected output identities. Refresh is integer
// mHz end to end, so the file never carries a locale decimal separator.

public class DisplayOutputState : GLib.Object {
    public bool enabled;
    public int  width;
    public int  height;
    public int  refresh_mhz;
    public int  x;
    public int  y;
    public int  transform;
    public double scale;   // 0 = unknown: keep the head's current scale
}

public class DisplayProfile : GLib.Object {
    // Sorted identity keys of every connected output in this profile (the set).
    public GenericArray<string> outputs = new GenericArray<string>();
    // identity -> desired state.
    public HashTable<string, DisplayOutputState> states =
        new HashTable<string, DisplayOutputState>(str_hash, str_equal);

    // Canonical key for the connected SET (order-independent).
    public string set_key() {
        var copy = new GenericArray<string>();
        for (int i = 0; i < outputs.length; i++) copy.add(outputs.get(i));
        copy.sort(strcmp);
        return string.joinv("|", copy.data);
    }
}

public class DisplayProfileStore {

    public static string path() {
        return LumenCommon.Paths.display_profiles_json();
    }

    // EDID → description → connector; port-independent unless it falls back
    // to the connector.
    public static string identity_for(string make, string model, string serial,
                                      string description, string connector) {
        string mk = make.strip(), md = model.strip(), sn = serial.strip();
        if (mk != "" || md != "" || sn != "")
            return "edid:%s:%s:%s".printf(mk, md, sn);
        if (description.strip() != "")
            return "desc:%s".printf(description.strip());
        return "conn:%s".printf(connector.strip());
    }

    // Identical serial-less monitors share one identity_for(). Suffix
    // "@<connector>" onto the colliding ones only, so a lone monitor keeps the
    // ID its saved profiles already use. ids[i] belongs to connectors[i].
    public static void disambiguate(GenericArray<string> ids, GenericArray<string> connectors) {
        var count = new HashTable<string, int>(str_hash, str_equal);
        for (int i = 0; i < ids.length; i++)
            count.set(ids.get(i), count.get(ids.get(i)) + 1);
        for (int i = 0; i < ids.length; i++)
            if (count.get(ids.get(i)) > 1)
                ids.set(i, "%s@%s".printf(ids.get(i), connectors.get(i).strip()));
    }

    public static bool is_internal(string connector) {
        string u = connector.up();
        return u.has_prefix("EDP") || u.has_prefix("LVDS") || u.has_prefix("DSI");
    }

    // Truncates like wlroots' wlr_output_effective_resolution so neighbours abut exactly.
    public static int logical(int px, double scale) {
        return scale > 0 ? (int) (px / scale) : px;
    }

    // Output scale for a monitor nobody has configured: 120 PPI per 1.0, in 0.25 steps,
    // 1.0–3.0 (Dell 24" 1080p 92 PPI → 1.0; 14" 1920×1200 161 PPI → 1.25). Under 100 mm
    // wide counts as unknown: projectors/TVs report 0 or an aspect ratio in cm.
    // ponytail: one PPI curve for laptops and desktops; add a viewing-distance factor
    // (laptops sit closer) if laptop defaults come out too small.
    public static double default_scale(int w_px, int h_px, int w_mm, int h_mm) {
        if (w_mm < 100 || h_mm <= 0) return 1.0;
        double ppi = Math.hypot(w_px, h_px) / (Math.hypot(w_mm, h_mm) / 25.4);
        return (Math.round(ppi / 120.0 * 4) / 4).clamp(1.0, 3.0);
    }

    // The scale lumen gives a monitor: the user's per-screen override (Settings →
    // Display → Scale) if set, else default_scale(). Every head, every set.
    public static double scale_for(string identity, int w_px, int h_px, int w_mm, int h_mm) {
        double? v = load_scales().get(identity);
        return v != null && v > 0 ? v : default_scale(w_px, h_px, w_mm, h_mm);
    }

    // Per-screen overrides, top-level "scales": {identity: factor}. Absent = automatic.
    public static HashTable<string, double?> load_scales() {
        var map = new HashTable<string, double?>(str_hash, str_equal);
        var root = read_root();
        if (root == null || !root.has_member("scales")) return map;
        var so = root.get_object_member("scales");
        if (so != null) so.foreach_member((o, key, n) => {
            // Range-checked: an early build wrote pointer bits (~1e-310) here.
            if (n.get_value_type() == typeof(double) || n.get_value_type() == typeof(int64)) {
                double v = n.get_double();
                if (v >= 0.5 && v <= 4.0) map.set(key, v);
            }
        });
        return map;
    }

    // v <= 0 clears the override (back to automatic).
    public static void set_scale_override(string identity, double v) {
        var scales = load_scales();
        if (v > 0) scales.set(identity, v); else scales.remove(identity);
        write(load(), scales);
    }

    // Heads to light when a layout would enable none.
    public static bool[] pick_fallback(string[] connectors, bool lid_closed) {
        bool has_external = false;
        foreach (var c in connectors) if (!is_internal(c)) has_external = true;
        var pick = new bool[connectors.length];
        bool any = false;
        for (int i = 0; i < connectors.length; i++) {
            pick[i] = is_internal(connectors[i]) != (lid_closed && has_external);
            any |= pick[i];
        }
        if (!any) for (int i = 0; i < connectors.length; i++) pick[i] = true;
        return pick;
    }

    public static string set_key_for(GenericArray<string> keys) {
        var p = new DisplayProfile();
        for (int i = 0; i < keys.length; i++) p.outputs.add(keys.get(i));
        return p.set_key();
    }

    public static GenericArray<DisplayProfile> load() {
        var list = new GenericArray<DisplayProfile>();
        var obj = read_root();
        if (obj == null || !obj.has_member("profiles")) return list;
        var arr = obj.get_array_member("profiles");
        if (arr == null) return list;

        arr.foreach_element((a, i, node) => {
            if (node.get_node_type() != Json.NodeType.OBJECT) return;
            var po = node.get_object();
            var prof = new DisplayProfile();
            if (po.has_member("outputs")) {
                var outs = po.get_array_member("outputs");
                if (outs != null) outs.foreach_element((aa, ii, n) => {
                    prof.outputs.add(n.get_string());
                });
            }
            if (po.has_member("states")) {
                var st = po.get_object_member("states");
                if (st != null) st.foreach_member((o2, key, n) => {
                    if (n.get_node_type() != Json.NodeType.OBJECT) return;
                    var so = n.get_object();
                    var s = new DisplayOutputState();
                    s.enabled     = so.has_member("enabled")   ? so.get_boolean_member("enabled") : true;
                    s.width       = so.has_member("w")         ? (int) so.get_int_member("w") : 0;
                    s.height      = so.has_member("h")         ? (int) so.get_int_member("h") : 0;
                    s.refresh_mhz = so.has_member("mhz")       ? (int) so.get_int_member("mhz") : 0;
                    s.x           = so.has_member("x")         ? (int) so.get_int_member("x") : 0;
                    s.y           = so.has_member("y")         ? (int) so.get_int_member("y") : 0;
                    s.transform   = so.has_member("transform") ? (int) so.get_int_member("transform") : 0;
                    s.scale       = so.has_member("scale")     ? so.get_double_member("scale") : 0;
                    prof.states.set(key, s);
                });
            }
            list.add(prof);
        });
        return list;
    }

    static Json.Object? read_root() {
        var p = path();
        if (!FileUtils.test(p, FileTest.EXISTS)) return null;
        var parser = new Json.Parser();
        try {
            parser.load_from_file(p);
        } catch (Error e) {
            warning("display-profiles: parse %s: %s", p, e.message);
            return null;
        }
        var root = parser.get_root();
        return root != null && root.get_node_type() == Json.NodeType.OBJECT ? root.get_object() : null;
    }

    // Keeps the per-screen scale overrides already in the file.
    public static void save(GenericArray<DisplayProfile> profiles) {
        write(profiles, load_scales());
    }

    static void write(GenericArray<DisplayProfile> profiles, HashTable<string, double?> scales) {
        var builder = new Json.Builder();
        builder.begin_object();
        builder.set_member_name("scales");
        builder.begin_object();
        scales.foreach((id, v) => { builder.set_member_name(id); builder.add_double_value(v); });
        builder.end_object();
        builder.set_member_name("profiles");
        builder.begin_array();
        for (int i = 0; i < profiles.length; i++) {
            var prof = profiles.get(i);
            builder.begin_object();

            builder.set_member_name("outputs");
            builder.begin_array();
            for (int k = 0; k < prof.outputs.length; k++)
                builder.add_string_value(prof.outputs.get(k));
            builder.end_array();

            builder.set_member_name("states");
            builder.begin_object();
            prof.states.foreach((key, s) => {
                builder.set_member_name(key);
                builder.begin_object();
                builder.set_member_name("enabled");   builder.add_boolean_value(s.enabled);
                builder.set_member_name("w");         builder.add_int_value(s.width);
                builder.set_member_name("h");         builder.add_int_value(s.height);
                builder.set_member_name("mhz");       builder.add_int_value(s.refresh_mhz);
                builder.set_member_name("x");         builder.add_int_value(s.x);
                builder.set_member_name("y");         builder.add_int_value(s.y);
                builder.set_member_name("transform"); builder.add_int_value(s.transform);
                builder.set_member_name("scale");     builder.add_double_value(s.scale);
                builder.end_object();
            });
            builder.end_object();

            builder.end_object();
        }
        builder.end_array();
        builder.end_object();

        var gen = new Json.Generator();
        gen.set_root(builder.get_root());
        gen.pretty = true;

        var p = path();
        try {
            LumenCommon.Paths.ensure_dir();
            gen.to_file(p);
        } catch (Error e) {
            warning("display-profiles: write %s: %s", p, e.message);
        }
    }

    public static void save_or_update(DisplayProfile prof) {
        var all = load();
        var key = prof.set_key();
        var kept = new GenericArray<DisplayProfile>();
        for (int i = 0; i < all.length; i++) {
            if (all.get(i).set_key() != key) kept.add(all.get(i));
        }
        kept.add(prof);
        save(kept);
    }

    public static DisplayProfile? match(GenericArray<string> current_keys) {
        var want = set_key_for(current_keys);
        var all = load();
        for (int i = 0; i < all.length; i++) {
            if (all.get(i).set_key() == want) return all.get(i);
        }
        return null;
    }
}
