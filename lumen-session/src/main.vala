using GLib;

// Runs as lumen-session.service; $WAYLAND_DISPLAY comes from the systemd user
// env that Wayfire's autostart line imports before starting the target.
namespace LumenSession {

    static MainLoop  loop;
    static bool      restore_queued = false;
    static DBusProxy? upower = null;
    // Set on lid open: with no profile, nothing else would turn the panel back on.
    static bool      reenable_internal = false;

    class Head {
        public string conn;
        public string id;
        public DisplayOutputState live = new DisplayOutputState();
        public int pref_w; public int pref_h; public int pref_mhz;
    }

    public static int main(string[] args) {
        loop = new MainLoop();

        // Before any Wayland work, so it still happens on a compositor without
        // wlr-output-management-v1 (where we exit early below).
        session_bootstrap();

        string sock = Environment.get_variable("WAYLAND_DISPLAY") ?? "wayland-0";
        Wl.Display? display = new Wl.Display.connect(sock);
        if (display == null) {
            warning("lumen-session: cannot connect to Wayland display '%s' "
                    + "(must run under Wayfire)", sock);
            return 1;
        }

        // Exit 0: permanent, so Restart=on-failure mustn't loop on it.
        if (WLHooks.output_mgmt_init(display) != 0) {
            warning("lumen-session: compositor lacks wlr-output-management-v1; "
                    + "nothing to do");
            return 0;
        }

        // add_watch refs the channel, so it outlives this scope.
        var chan = new IOChannel.unix_new(WLHooks.output_mgmt_get_fd());
        chan.add_watch(IOCondition.IN | IOCondition.HUP | IOCondition.ERR, (source, cond) => {
            if ((cond & (IOCondition.HUP | IOCondition.ERR)) != 0
                || WLHooks.output_mgmt_dispatch() < 0) {
                warning("lumen-session: wayland connection lost; exiting");
                loop.quit();
                return Source.REMOVE;
            }
            return Source.CONTINUE;
        });

        watch_lid();

        // Registration baselines the current set and won't fire for it, hence
        // the explicit first restore.
        WLHooks.output_mgmt_register_outputs_changed(() => schedule_restore());
        schedule_restore();

        message("lumen-session: started (display-profile restore)");
        loop.run();
        return 0;
    }

    // The env import + lumenshell-session.target start happen before this
    // service runs (Wayfire autostart); only the AccountsService part is ours.
    static void session_bootstrap() {
        // Guarded so a dev-run under another DE never clobbers the user's real
        // last-session.
        if (Environment.get_variable("XDG_CURRENT_DESKTOP") == "LumenShell")
            AccountsClient.set_current_session("lumenshell");
    }

    // UPower, not logind: logind's LidClosed isn't relied on to emit
    // PropertiesChanged, UPower's LidIsClosed is (gsd-power watches it).
    static void watch_lid() {
        try {
            upower = new DBusProxy.for_bus_sync(BusType.SYSTEM, DBusProxyFlags.NONE, null,
                "org.freedesktop.UPower", "/org/freedesktop/UPower", "org.freedesktop.UPower");
        } catch (Error e) {
            warning("lumen-session: no UPower (%s); lid ignored", e.message);
            return;
        }
        upower.g_properties_changed.connect((changed, invalidated) => {
            if (changed.lookup_value("LidIsClosed", null) == null) return;
            if (!lid_closed()) reenable_internal = true;
            schedule_restore();
        });
    }

    static bool lid_closed() {
        var v = upower != null ? upower.get_cached_property("LidIsClosed") : null;
        return v != null && v.get_boolean();
    }

    // Deferred to idle: config_apply's synchronous roundtrip must not reenter
    // the queue from inside the fd-dispatch callback.
    static void schedule_restore() {
        if (restore_queued) return;
        restore_queued = true;
        Idle.add(() => {
            restore_queued = false;
            do_restore();
            return Source.REMOVE;
        });
    }

    static GenericArray<Head> enumerate() {
        var heads = new GenericArray<Head>();
        var keys = new GenericArray<string>();
        var conns = new GenericArray<string>();
        WLHooks.output_mgmt_for_each_head_identity((idx, name, make, model, serial, desc) => {
            keys.add(DisplayProfileStore.identity_for(make, model, serial, desc, name));
            conns.add(name);
        });
        DisplayProfileStore.disambiguate(keys, conns);

        var by_conn = new HashTable<string, Head>(str_hash, str_equal);
        for (int i = 0; i < keys.length; i++) {
            var h = new Head() { conn = conns.get(i), id = keys.get(i) };
            heads.add(h);
            by_conn.set(h.conn, h);
        }
        WLHooks.output_mgmt_for_each_head((idx, name, desc, enabled, x, y, transform, scale) => {
            var h = by_conn.get(name);
            h.live.enabled = enabled;
            h.live.x = x; h.live.y = y;
            h.live.transform = transform;
            h.live.scale = scale;
            WLHooks.output_mgmt_for_each_mode(idx, (hidx, w, ht, mhz, preferred, current) => {
                if (current) { h.live.width = w; h.live.height = ht; h.live.refresh_mhz = mhz; }
                if (preferred || h.pref_w == 0) { h.pref_w = w; h.pref_h = ht; h.pref_mhz = mhz; }
            });
        });
        return heads;
    }

    static int logical_width(DisplayOutputState st) {
        return DisplayProfileStore.logical(st.transform % 2 != 0 ? st.height : st.width, st.scale);
    }

    static DisplayOutputState preferred_at(Head h, int x) {
        return new DisplayOutputState() {
            enabled = true, width = h.pref_w, height = h.pref_h, refresh_mhz = h.pref_mhz,
            x = x, y = 0, transform = h.live.transform, scale = h.live.scale,
        };
    }

    static DisplayOutputState copy(DisplayOutputState s) {
        return new DisplayOutputState() {
            enabled = s.enabled, width = s.width, height = s.height, refresh_mhz = s.refresh_mhz,
            x = s.x, y = s.y, transform = s.transform, scale = s.scale,
        };
    }

    static bool same(DisplayOutputState a, DisplayOutputState b) {
        if (a.enabled != b.enabled) return false;
        if (!a.enabled) return true;
        return a.width == b.width && a.height == b.height && a.refresh_mhz == b.refresh_mhz
            && a.x == b.x && a.y == b.y && a.transform == b.transform
            && Math.fabs(a.scale - b.scale) < 0.001;
    }

    // Desired state = saved profile (else live), then the lid, then never-all-black.
    static void do_restore() {
        WLHooks.output_mgmt_refresh();
        var heads = enumerate();
        bool reenable = reenable_internal;
        reenable_internal = false;
        if (heads.length == 0) return;   // nothing connected yet

        var keys = new GenericArray<string>();
        string[] conns = {};
        foreach (var h in heads.data) { keys.add(h.id); conns += h.conn; }
        var prof = DisplayProfileStore.match(keys);
        if (prof == null)
            message("lumen-session: no saved profile for set [%s]",
                    DisplayProfileStore.set_key_for(keys));

        var want = new GenericArray<DisplayOutputState>();
        foreach (var h in heads.data) {
            var st = prof != null ? prof.states.get(h.id) : null;
            if (st == null) {
                st = copy(h.live);   // edited below; live stays the "changed?" baseline
            } else {
                st.enabled = st.enabled && st.width > 0 && st.height > 0;
                if (st.scale <= 0) st.scale = h.live.scale;
            }
            want.add(st);
        }

        bool lid = lid_closed();
        bool has_external = false;
        foreach (var c in conns) if (!DisplayProfileStore.is_internal(c)) has_external = true;
        if (lid && has_external) {
            for (int i = 0; i < heads.length; i++)
                if (DisplayProfileStore.is_internal(conns[i])) want.get(i).enabled = false;
        } else if (reenable && prof == null) {
            int right = 0;
            foreach (var st in want.data)
                if (st.enabled) right = int.max(right, st.x + logical_width(st));
            for (int i = 0; i < heads.length; i++) {
                if (!DisplayProfileStore.is_internal(conns[i]) || want.get(i).enabled) continue;
                want.set(i, preferred_at(heads.get(i), right));
                right += logical_width(want.get(i));
            }
        }

        bool any_on = false;
        foreach (var st in want.data) any_on |= st.enabled;
        if (!any_on) {
            var pick = DisplayProfileStore.pick_fallback(conns, lid);
            int x = 0;
            for (int i = 0; i < heads.length; i++) {
                if (!pick[i]) continue;
                want.set(i, preferred_at(heads.get(i), x));
                x += logical_width(want.get(i));
            }
            warning("lumen-session: layout for set [%s] enables no output; lighting fallback",
                    DisplayProfileStore.set_key_for(keys));
        }

        bool changed = false;
        for (int i = 0; i < heads.length; i++)
            changed |= !same(want.get(i), heads.get(i).live);
        if (!changed) return;

        if (WLHooks.output_mgmt_config_begin() != 0) {
            warning("lumen-session: config_begin failed (no manager/serial)");
            return;
        }
        // The protocol requires every head to be configured exactly once.
        for (int i = 0; i < heads.length; i++) {
            var st = want.get(i);
            if (st.enabled)
                WLHooks.output_mgmt_config_enable_scaled(conns[i], st.width, st.height,
                    st.refresh_mhz, st.x, st.y, st.transform, st.scale);
            else
                WLHooks.output_mgmt_config_disable(conns[i]);
        }

        int rc = WLHooks.output_mgmt_config_apply();
        if (rc == 0)
            message("lumen-session: applied layout for set [%s] (profile=%s lid=%s)",
                    DisplayProfileStore.set_key_for(keys), (prof != null).to_string(),
                    lid ? "closed" : "open");
        else
            warning("lumen-session: apply for set [%s] failed rc=%d",
                    DisplayProfileStore.set_key_for(keys), rc);
    }
}
