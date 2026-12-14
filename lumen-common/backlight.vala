namespace LumenCommon {
    // A sysfs backlight or LED. Reads sysfs directly; writes through logind's
    // Session.SetBrightness, which is allowed for the active session without
    // a udev rule or a setuid helper (brightnessctl).
    public class Backlight : GLib.Object {
        public string subsystem { get; private set; }
        public string name { get; private set; }
        public int max { get; private set; }

        Backlight(string subsystem, string name, int max) {
            this.subsystem = subsystem; this.name = name; this.max = max;
        }

        // Best device under /sys/class/<subsystem> whose name ends in `suffix`
        // and reports a usable max_brightness; null if none. Ranked by sysfs
        // `type` like GNOME (firmware > platform > raw), not readdir order.
        public static Backlight? find(string subsystem, string suffix = "") {
            Backlight? best = null;
            int best_rank = -1;
            try {
                var dir = Dir.open("/sys/class/" + subsystem);
                string? n;
                while ((n = dir.read_name()) != null) {
                    if (!n.has_suffix(suffix)) continue;
                    int m = read_int("/sys/class/%s/%s/max_brightness".printf(subsystem, n));
                    int r = rank(subsystem, n);
                    if (m > 0 && r > best_rank) { best = new Backlight(subsystem, n, m); best_rank = r; }
                }
            } catch (FileError e) {}
            return best;
        }

        // leds have no `type` file (all rank 0). ddcci is an external monitor
        // and also reports `raw`, so it ranks below the panel's raw device.
        static int rank(string subsystem, string name) {
            if (name.has_prefix("ddcci")) return 0;
            string t;
            try { FileUtils.get_contents("/sys/class/%s/%s/type".printf(subsystem, name), out t); }
            catch (FileError e) { return 0; }
            switch (t.strip()) {
                case "firmware": return 3;
                case "platform": return 2;
                case "raw":      return 1;
                default:         return 0;
            }
        }

        int raw() { return read_int("/sys/class/%s/%s/brightness".printf(subsystem, name)); }

        public int percent() { return (raw() * 100 + max / 2) / max; }

        public void set_percent(int pct) { set_raw((pct.clamp(0, 100) * max + 50) / 100); }

        // Moves by delta_pct but at least one raw level, so coarse devices
        // (a 3-level keyboard LED) still respond to a 5% step. Returns the new percent.
        public int step(int delta_pct) {
            int d = delta_pct * max / 100;
            if (d == 0) d = delta_pct > 0 ? 1 : -1;
            int r = (raw() + d).clamp(0, max);
            set_raw(r);
            return (r * 100 + max / 2) / max;
        }

        void set_raw(int raw) {
            try {
                Bus.get_sync(BusType.SYSTEM).call_sync("org.freedesktop.login1", "/org/freedesktop/login1/session/auto", "org.freedesktop.login1.Session", "SetBrightness", new Variant("(ssu)", subsystem, name, (uint) raw), null, DBusCallFlags.NONE, 2000);
            } catch (Error e) {
                warning("backlight: SetBrightness %s/%s: %s", subsystem, name, e.message);
            }
        }

        static int read_int(string path) {
            string s;
            try { FileUtils.get_contents(path, out s); } catch (FileError e) { return 0; }
            return int.parse(s.strip());
        }
    }
}
