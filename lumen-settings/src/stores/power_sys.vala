namespace LumenSettings {

    // Power page system backends: TLP config, sysfs battery charge limits, power-profiles-daemon.
    // Root writes go through pkexec running a FIXED /bin/sh script; user values only ever
    // arrive as validated argv entries or stdin data, never inside the script text.
    public class PowerSys {
        public const string TLP_DROPIN = "/etc/tlp.d/50-lumenshell.conf";
        public const string[] EPP = { "performance", "balance_performance", "default", "balance_power", "power" };
        public const string[] PLATFORM = { "performance", "balanced", "low-power" };
        const string SUPPLY = "/sys/class/power_supply/";

        const string TLP_SCRIPT = """set -e
f=/etc/tlp.d/50-lumenshell.conf
mkdir -p /etc/tlp.d
cat > "$f.tmp"
chmod 644 "$f.tmp"
mv -f "$f.tmp" "$f"
tlp start >/dev/null
""";

        // $1 battery, $2 start ("" if the battery has no start knob), $3 end; stdin = udev rule
        // text (empty removes it). Start is written before and after end so either order the
        // kernel's start<end check needs succeeds.
        const string SYSFS_SCRIPT = """set -e
b=/sys/class/power_supply/$1
r=/etc/udev/rules.d/90-lumenshell-charge-limit.rules
[ -z "$2" ] || echo "$2" > "$b/charge_control_start_threshold" 2>/dev/null || true
echo "$3" > "$b/charge_control_end_threshold"
[ -z "$2" ] || echo "$2" > "$b/charge_control_start_threshold"
cat > "$r.tmp"
if [ -s "$r.tmp" ]; then chmod 644 "$r.tmp"; mv -f "$r.tmp" "$r"; else rm -f "$r.tmp" "$r"; fi
""";

        public static bool tlp_installed() {
            return FileUtils.test("/etc/tlp.conf", FileTest.EXISTS) || Environment.find_program_in_path("tlp") != null;
        }

        // Effective values of `keys` across /etc/tlp.d/*.conf (lexical) then /etc/tlp.conf, the
        // order TLP reads them, last wins. `overridden`: keys set by a file read after our drop-in.
        public static HashTable<string, string> tlp_config(string[] keys, out string[] overridden) {
            var vals = new HashTable<string, string>(str_hash, str_equal);
            var late = new HashTable<string, bool>(str_hash, str_equal);
            var files = new GenericArray<string>();
            try {
                var d = Dir.open("/etc/tlp.d");
                string? n;
                while ((n = d.read_name()) != null) if (n.has_suffix(".conf")) files.add(n);
            } catch (FileError e) {}
            files.sort((a, b) => strcmp(a, b));
            string[] paths = {};
            foreach (var n in files) paths += "/etc/tlp.d/" + n;
            paths += "/etc/tlp.conf";

            foreach (var path in paths) {
                bool after_ours = path == "/etc/tlp.conf" || strcmp(Path.get_basename(path), "50-lumenshell.conf") > 0;
                string text;
                try { FileUtils.get_contents(path, out text); } catch (FileError e) { continue; }
                foreach (var raw in text.split("\n")) {
                    var line = raw.strip();
                    int eq = line.index_of_char('=');
                    if (line.has_prefix("#") || eq <= 0) continue;
                    var key = line.substring(0, eq).strip();   // "KEY+" (append) never matches
                    if (!(key in keys)) continue;
                    var v = line.substring(eq + 1).strip();
                    if (v.has_prefix("\"")) {
                        int q = v.index_of_char('"', 1);
                        v = q > 0 ? v.substring(1, q - 1) : v.substring(1);
                    } else {
                        int h = v.index_of_char('#');
                        if (h >= 0) v = v.substring(0, h).strip();
                    }
                    vals[key] = v;
                    if (after_ours) late[key] = true; else late.remove(key);
                }
            }
            string[] o = {};
            foreach (var k in late.get_keys()) o += k;
            overridden = o;
            return vals;
        }

        // First battery exposing a charge stop threshold, or null.
        public static string? charge_battery() {
            try {
                var d = Dir.open(SUPPLY);
                string? n;
                while ((n = d.read_name()) != null) {
                    if (safe_name(n) && FileUtils.test(SUPPLY + n + "/charge_control_end_threshold", FileTest.EXISTS)
                        && read_sys(SUPPLY + n + "/type") == "Battery")
                        return n;
                }
            } catch (FileError e) {}
            return null;
        }

        public static bool has_start(string bat) {
            return FileUtils.test(SUPPLY + bat + "/charge_control_start_threshold", FileTest.EXISTS);
        }

        public static int threshold(string bat, string which, int fallback) {
            var s = read_sys(SUPPLY + bat + "/charge_control_" + which + "_threshold");
            return s != "" ? int.parse(s) : fallback;
        }

        public static string read_sys(string path) {
            string s;
            try { FileUtils.get_contents(path, out s); } catch (FileError e) { return ""; }
            return s.strip();
        }

        // Both thresholds 0-100 and start < stop (start 0 = "no start threshold").
        public static bool valid_limits(int start, int stop) {
            return start >= 0 && stop > 0 && stop <= 100 && start < stop;
        }

        // Every key must be one we own and every value from its fixed list / range.
        public static bool tlp_valid(HashTable<string, string> vals) {
            foreach (var k in vals.get_keys()) {
                var v = vals[k];
                bool ok;
                if (k == "TLP_DEFAULT_MODE") ok = v in new string[] { "AC", "BAT" };
                else if (k == "TLP_PERSISTENT_DEFAULT") ok = v in new string[] { "0", "1" };
                else if (k.has_prefix("CPU_ENERGY_PERF_POLICY_ON_")) ok = (k.has_suffix("_AC") || k.has_suffix("_BAT")) && v in EPP;
                else if (k.has_prefix("PLATFORM_PROFILE_ON_")) ok = (k.has_suffix("_AC") || k.has_suffix("_BAT")) && v in PLATFORM;
                else if (k == "START_CHARGE_THRESH_BAT0" || k == "STOP_CHARGE_THRESH_BAT0") ok = v.length >= 1 && v.length <= 3 && int.parse(v).to_string() == v;
                else ok = false;
                if (!ok) return false;
            }
            var a = vals["START_CHARGE_THRESH_BAT0"];
            var b = vals["STOP_CHARGE_THRESH_BAT0"];
            if ((a == null) != (b == null)) return false;   // TLP rejects a lone threshold
            return a == null || valid_limits(int.parse(a), int.parse(b));
        }

        public static async bool tlp_write(HashTable<string, string> vals) {
            if (!tlp_valid(vals)) return false;
            var sb = new StringBuilder("# Written by LumenShell Settings (Power page). Edits here are overwritten.\n");
            var keys = vals.get_keys_as_array();
            qsort_with_data<string>(keys, sizeof(string), (a, b) => strcmp(a, b));
            foreach (var k in keys) sb.append_printf("%s=%s\n", k, vals[k]);
            return yield run_root(TLP_SCRIPT, {}, sb.str);
        }

        // start < 0: the battery has no start knob. persist=false removes the udev rule.
        public static async bool sysfs_write(string bat, int start, int stop, bool persist) {
            if (!safe_name(bat) || !valid_limits(start < 0 ? 0 : start, stop)) return false;
            string s = start < 0 ? "" : start.to_string();
            string rule = "";
            if (persist) {
                var head = "ACTION==\"add\", SUBSYSTEM==\"power_supply\", KERNEL==\"%s\"".printf(bat);
                var st = start < 0 ? "" : ", ATTR{charge_control_start_threshold}=\"%s\"".printf(s);
                rule = "%s%s, ATTR{charge_control_end_threshold}=\"%d\"\n".printf(head, st, stop);
                if (st != "") rule += head + st + "\n";   // second pass: start may need end set first
            }
            return yield run_root(SYSFS_SCRIPT, { bat, s, stop.to_string() }, rule);
        }

        static bool safe_name(string n) {
            if (n == "") return false;
            for (int i = 0; i < n.length; i++) if (!n[i].isalnum() && n[i] != '_') return false;
            return true;
        }

        static async bool run_root(string script, string[] args, string input) {
            string[] argv = { "pkexec", "/bin/sh", "-c", script, "lumen-power" };
            foreach (var a in args) argv += a;
            try {
                var sp = new Subprocess.newv(argv, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
                yield sp.communicate_utf8_async(input, null, null, null);
                return sp.get_if_exited() && sp.get_exit_status() == 0;
            } catch (Error e) {
                return false;
            }
        }

        // power-profiles-daemon (or tuned-ppd), new name first; null if not running.
        public static DBusProxy? ppd() {
            foreach (var name in new string[] { "org.freedesktop.UPower.PowerProfiles", "net.hadess.PowerProfiles" }) {
                try {
                    var p = new DBusProxy.for_bus_sync(BusType.SYSTEM, DBusProxyFlags.DO_NOT_AUTO_START, null,
                        name, "/" + name.replace(".", "/"), name, null);
                    if (p.get_name_owner() != null) return p;
                } catch (Error e) {}
            }
            return null;
        }

        // Which daemon owns the profiles name: power-profiles-daemon (what KDE uses) or tuned-ppd.
        public static string ppd_daemon(DBusProxy p) {
            try {
                var r = p.get_connection().call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                    "GetConnectionUnixProcessID", new Variant("(s)", p.get_name_owner()), new VariantType("(u)"), DBusCallFlags.NONE, 1000, null);
                uint8[] cmd;
                FileUtils.get_data("/proc/%u/cmdline".printf(r.get_child_value(0).get_uint32()), out cmd);
                for (int i = 0; i < cmd.length; i++) if (cmd[i] == 0) cmd[i] = ' ';   // python tuned-ppd: name is in argv[1]
                var c = (string) cmd;
                if (c.contains("tuned-ppd")) return "tuned-ppd";
                if (c.contains("power-profiles-daemon")) return "power-profiles-daemon (KDE)";
            } catch (Error e) {}
            return p.get_name();
        }

        // TLP leaves /run/tlp behind once tlp.service (or `tlp start`) has run this boot.
        public static bool tlp_active() {
            return FileUtils.test("/run/tlp", FileTest.IS_DIR);
        }
    }
}
