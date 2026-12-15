using LumenCommon;

namespace LumenSettings {

    public class PowerPage : GLib.Object, SettingsPage {
        public string id        { owned get { return "power"; } }
        public string title     { owned get { return "Power"; } }
        public string icon_name { owned get { return "lumen-settings-power"; } }

        IniStore store;      // power.ini (read by lumen-lockscreen)
        IniStore wf;         // wayfire.ini (idle plugin)

        public Gtk.Widget build() {
            store = new IniStore(Paths.power_ini());
            wf    = new IniStore(Paths.wayfire_ini());

            var page = new Adw.PreferencesPage();

            var session = new Adw.PreferencesGroup() { title = "Suspend &amp; lock" };

            var lock_init = (store.get_value("power", "lock-on-suspend") ?? "true") == "true";
            var lock_row = new Adw.SwitchRow() {
                title = "Lock when suspending",
                active = lock_init,
            };
            lock_row.notify["active"].connect(() => {
                store.set_value("power", "lock-on-suspend", lock_row.active ? "true" : "false");
                store.save();
            });
            session.add(lock_row);

            page.add(session);

            var idle = new Adw.PreferencesGroup() { title = "Idle" };
            var dpms_init = (double) int.parse(wf.get_value("idle", "dpms_timeout") ?? "300");
            var dpms_row = new Adw.SpinRow.with_range(0, 7200, 30) {
                title = "Blank screen after",
                subtitle = "Seconds, 0 = never. Applies at next login.",
                value = dpms_init,
            };
            dpms_row.notify["value"].connect(() => {
                int secs = (int) dpms_row.value;
                wf.put("idle", "dpms_timeout", secs.to_string());
#if WITH_WAYFIRE_CONFIG
                // dpms_timeout is ignored unless the idle plugin is loaded.
                if (secs > 0) Wayfire.PluginList.set_enabled(wf, "idle", true);
#endif
            });
            idle.add(dpms_row);
            page.add(idle);

            // TLP masks power-profiles-daemon and rewrites thresholds on start, so it owns
            // everything when installed; otherwise ppd + sysfs, the controls KDE Plasma offers.
            var mgmt = PowerSys.tlp_installed() ? tlp_group() : native_group();
            if (mgmt != null) page.add(mgmt);

            return page;
        }

        // Read-only "which backend is in charge" row, styled like the other rows.
        Adw.ActionRow active_row(string name) {
            var row = new Adw.ActionRow() { title = "Active power manager", activatable = false };
            var lbl = new Gtk.Label(name);
            lbl.add_css_class("dim-label");
            row.add_suffix(lbl);
            return row;
        }

        Gtk.Button apply_button(Adw.PreferencesGroup g) {
            var b = new Gtk.Button.with_label("Apply") { sensitive = false, valign = Gtk.Align.CENTER };
            b.add_css_class("suggested-action");
            g.set_header_suffix(b);
            return b;
        }

        // Charge limit expander; start row null when the battery has no start knob.
        Adw.ExpanderRow charge_row(bool on, int start, int stop, bool has_start, string subtitle, out Adw.SpinRow? start_row, out Adw.SpinRow stop_row) {
            var exp = new Adw.ExpanderRow() { title = "Limit battery charge", subtitle = subtitle, show_enable_switch = true, enable_expansion = on };
            start_row = null;
            if (has_start) {
                start_row = new Adw.SpinRow.with_range(0, 99, 1) { title = "Start charging below", subtitle = "Percent", value = start };
                exp.add_row(start_row);
            }
            stop_row = new Adw.SpinRow.with_range(1, 100, 1) { title = "Stop charging at", subtitle = "Percent", value = stop };
            exp.add_row(stop_row);
            return exp;
        }

        Adw.PreferencesGroup tlp_group() {
            string[] keys = { "TLP_DEFAULT_MODE", "TLP_PERSISTENT_DEFAULT", "START_CHARGE_THRESH_BAT0", "STOP_CHARGE_THRESH_BAT0",
                "CPU_ENERGY_PERF_POLICY_ON_AC", "CPU_ENERGY_PERF_POLICY_ON_BAT", "PLATFORM_PROFILE_ON_AC", "PLATFORM_PROFILE_ON_BAT" };
            string[] late;
            var cfg = PowerSys.tlp_config(keys, out late);
            var desc = "Saved to " + PowerSys.TLP_DROPIN + ", then TLP is restarted.";
            if (late.length > 0) desc += "\nOverridden by /etc/tlp.conf or a later drop-in: " + string.joinv(", ", late);
            var g = new Adw.PreferencesGroup() { title = "TLP", description = desc };
            var apply = apply_button(g);
            g.add(active_row(PowerSys.tlp_active() ? "TLP" : "TLP (not running, enable tlp.service)"));

            var mode_init = cfg["TLP_PERSISTENT_DEFAULT"] == "1" ? (cfg["TLP_DEFAULT_MODE"] ?? "AC") : "auto";
            var mode = new ComboRow("Settings profile", { "Follow power source", "Always AC", "Always battery" }, { "auto", "AC", "BAT" }, mode_init);
            mode.value_changed.connect(() => apply.sensitive = true);
            g.add(mode);

            // key → combo; "" = leave the key out of our drop-in (TLP default / other files).
            var combos = new HashTable<string, ComboRow>(str_hash, str_equal);
            string[] epp_labels = { "TLP default", "Performance", "Balance performance", "Default", "Balance power", "Power saving" };
            string[] pp_labels = { "TLP default", "Performance", "Balanced", "Low power" };
            string[] epp = { "" }, pp = { "" };
            foreach (var v in PowerSys.EPP) epp += v;
            foreach (var v in PowerSys.PLATFORM) pp += v;
            foreach (var src in new string[] { "AC", "BAT" }) {
                var on = src == "AC" ? "on AC" : "on battery";
                if (FileUtils.test("/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference", FileTest.EXISTS))
                    combos["CPU_ENERGY_PERF_POLICY_ON_" + src] = new ComboRow("CPU energy policy " + on, epp_labels, epp, cfg["CPU_ENERGY_PERF_POLICY_ON_" + src]);
                if (FileUtils.test("/sys/firmware/acpi/platform_profile", FileTest.EXISTS))
                    combos["PLATFORM_PROFILE_ON_" + src] = new ComboRow("Platform profile " + on, pp_labels, pp, cfg["PLATFORM_PROFILE_ON_" + src]);
            }
            foreach (var k in new string[] { "CPU_ENERGY_PERF_POLICY_ON_AC", "CPU_ENERGY_PERF_POLICY_ON_BAT", "PLATFORM_PROFILE_ON_AC", "PLATFORM_PROFILE_ON_BAT" }) {
                var c = combos[k];
                if (c == null) continue;
                c.value_changed.connect(() => apply.sensitive = true);
                g.add(c);
            }

            Adw.ExpanderRow? charge = null;
            Adw.SpinRow? start_row = null, stop_row = null;
            var bat = PowerSys.charge_battery();
            if (bat != null) {
                var stop_cfg = cfg["STOP_CHARGE_THRESH_BAT0"];
                int start = int.parse(cfg["START_CHARGE_THRESH_BAT0"] ?? "75"), stop = stop_cfg != null ? int.parse(stop_cfg) : 80;
                charge = charge_row(stop_cfg != null, start, stop, PowerSys.has_start(bat), "Longer battery life for laptops kept plugged in", out start_row, out stop_row);
                charge.notify["enable-expansion"].connect(() => apply.sensitive = true);
                if (start_row != null) start_row.notify["value"].connect(() => apply.sensitive = true);
                stop_row.notify["value"].connect(() => apply.sensitive = true);
                g.add(charge);
            }

            apply.clicked.connect(() => {
                var vals = new HashTable<string, string>(str_hash, str_equal);
                var m = mode.current_value();
                vals["TLP_PERSISTENT_DEFAULT"] = m == "auto" ? "0" : "1";
                if (m != "auto") vals["TLP_DEFAULT_MODE"] = m;
                combos.foreach((k, c) => { var v = c.current_value(); if (v != null && v != "") vals[k] = v; });
                if (charge != null && charge.enable_expansion) {
                    // TLP needs both; 0 is its placeholder for batteries without a start knob.
                    vals["START_CHARGE_THRESH_BAT0"] = start_row != null ? ((int) start_row.value).to_string() : "0";
                    vals["STOP_CHARGE_THRESH_BAT0"] = ((int) stop_row.value).to_string();
                }
                if (!PowerSys.tlp_valid(vals)) { g.description = desc + "\nStart must be below stop."; return; }
                apply.sensitive = false;
                PowerSys.tlp_write.begin(vals, (o, r) => {
                    bool ok = PowerSys.tlp_write.end(r);
                    g.description = ok ? desc : desc + "\nNot applied (cancelled or failed).";
                    apply.sensitive = !ok;
                });
            });
            return g;
        }

        // No TLP: power-profiles-daemon over DBus + sysfs charge thresholds (what Plasma's
        // PowerDevil drives). Null when neither exists.
        Adw.PreferencesGroup? native_group() {
            var ppd = PowerSys.ppd();
            var bat = PowerSys.charge_battery();
            var g = new Adw.PreferencesGroup() { title = "Power management" };
            if (ppd == null && bat == null) {
                g.description = "No power manager found. Install TLP or power-profiles-daemon (KDE) for power modes and charge limits.";
                return g;
            }

            g.add(active_row(ppd != null ? PowerSys.ppd_daemon(ppd) : "None (charge limits written directly)"));
            if (ppd != null) {
                string[] labels = {}, vals = {};
                var profiles = ppd.get_cached_property("Profiles");   // aa{sv}
                for (size_t i = 0; profiles != null && i < profiles.n_children(); i++) {
                    var name = profiles.get_child_value(i).lookup_value("Profile", VariantType.STRING);
                    if (name == null) continue;
                    var n = name.get_string();
                    vals += n;
                    labels += n == "power-saver" ? "Power saver" : n == "balanced" ? "Balanced" : n == "performance" ? "Performance" : n;
                }
                var active = ppd.get_cached_property("ActiveProfile");
                var row = new ComboRow("Power mode", labels, vals, active != null ? active.get_string() : null);
                row.value_changed.connect((v) => {
                    ppd.call.begin("org.freedesktop.DBus.Properties.Set", new Variant("(ssv)", ppd.get_interface_name(), "ActiveProfile", new Variant.string(v)),
                        DBusCallFlags.NONE, 2000, null, (o, r) => { try { ppd.call.end(r); } catch (Error e) { warning("power profile: %s", e.message); } });
                });
                g.add(row);
            }

            if (bat != null) {
                var apply = apply_button(g);
                bool has_start = PowerSys.has_start(bat);
                int stop = PowerSys.threshold(bat, "end", 100), start = has_start ? PowerSys.threshold(bat, "start", 0) : 0;
                bool on = stop < 100;
                Adw.SpinRow? start_row;
                Adw.SpinRow stop_row;
                var charge = charge_row(on, on ? start : 75, on ? stop : 80, has_start, "Kept across reboots by a udev rule", out start_row, out stop_row);
                charge.notify["enable-expansion"].connect(() => apply.sensitive = true);
                if (start_row != null) start_row.notify["value"].connect(() => apply.sensitive = true);
                stop_row.notify["value"].connect(() => apply.sensitive = true);
                g.add(charge);

                apply.clicked.connect(() => {
                    bool en = charge.enable_expansion;
                    int s = start_row == null ? -1 : en ? (int) start_row.value : 0;
                    int e = en ? (int) stop_row.value : 100;
                    if (!PowerSys.valid_limits(s < 0 ? 0 : s, e)) { g.description = "Start must be below stop."; return; }
                    apply.sensitive = false;
                    PowerSys.sysfs_write.begin(bat, s, e, en, (o, r) => {
                        bool ok = PowerSys.sysfs_write.end(r);
                        g.description = ok ? "" : "Not applied (cancelled, failed, or the firmware rejected the values).";
                        apply.sensitive = !ok;
                    });
                });
            }
            return g;
        }
    }
}
