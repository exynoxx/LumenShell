using GLib;

// Must run as a child of Wayfire ([autostart]) to inherit $WAYLAND_DISPLAY.
namespace LumenSession {

    static MainLoop  loop;
    static bool      restore_queued = false;
    static DBusProxy? upower = null;
    // Set on lid open; without a profile nothing else turns the panel back on.
    static bool      reenable_internal = false;

    public static int main(string[] args) {
        loop = new MainLoop();

        // First, so it still happens when we exit early below.
        session_bootstrap();

        string sock = Environment.get_variable("WAYLAND_DISPLAY") ?? "wayland-0";
        Wl.Display? display = new Wl.Display.connect(sock);
        if (display == null) {
            warning("lumen-session: cannot connect to Wayland display '%s' "
                    + "(must run under Wayfire)", sock);
            return 1;
        }

        if (WLHooks.output_mgmt_init(display) != 0) {
            warning("lumen-session: compositor lacks wlr-output-management-v1; "
                    + "nothing to do");
            return 1;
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

    // Under Wayfire nothing else imports the env and starts the target, so
    // xdg-desktop-portal (Requisite=graphical-session.target) would never start.
    // Best-effort and idempotent.
    static void session_bootstrap() {
        string vars = "WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_SESSION_DESKTOP";
        run_best_effort("systemctl --user import-environment " + vars);
        run_best_effort("dbus-update-activation-environment --systemd " + vars);
        run_best_effort("systemctl --user start lumenshell-session.target");

        // Guarded so a dev-run under another DE never clobbers the user's real
        // last-session.
        if (Environment.get_variable("XDG_CURRENT_DESKTOP") == "LumenShell")
            AccountsClient.set_current_session("lumenshell");
    }

    static void run_best_effort(string cmdline) {
        try {
            string[] argv;
            Shell.parse_argv(cmdline, out argv);
            int status;
            Process.spawn_sync(null, argv, null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL
                    | SpawnFlags.STDERR_TO_DEV_NULL,
                null, null, null, out status);
            if (status != 0)
                warning("lumen-session: `%s` exited with status %d", cmdline, status);
        } catch (Error e) {
            warning("lumen-session: could not run `%s`: %s", cmdline, e.message);
        }
    }

    // UPower, not logind: logind may not emit PropertiesChanged for LidClosed.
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

    static int logical_width(DisplayOutputState st) {
        return DisplayProfileStore.logical(st.transform % 2 != 0 ? st.height : st.width, st.scale);
    }

    static DisplayOutputState preferred_at(DisplayCtl.Head h, int x) {
        var st = h.to_state();
        var m = h.preferred_mode();
        st.enabled = true;
        if (m != null) { st.width = m.width; st.height = m.height; st.refresh_mhz = m.refresh_mhz; }
        st.x = x; st.y = 0;
        return st;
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
        var heads = DisplayCtl.read_heads();
        bool reenable = reenable_internal;
        reenable_internal = false;
        if (heads.length == 0) return;

        var keys = new GenericArray<string>();
        string[] conns = {};
        foreach (var h in heads.data) { keys.add(h.identity); conns += h.name; }
        var prof = DisplayProfileStore.match(keys);
        if (prof == null)
            message("lumen-session: no saved profile for set [%s]",
                    DisplayProfileStore.set_key_for(keys));

        var want = new GenericArray<DisplayOutputState>();
        foreach (var h in heads.data) {
            var st = prof != null ? prof.states.get(h.identity) : null;
            if (st == null) {
                st = h.to_state();
            } else {
                st.enabled = st.enabled && st.width > 0 && st.height > 0;
                if (st.scale <= 0) st.scale = h.scale;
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
            changed |= !same(want.get(i), heads.get(i).to_state());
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
