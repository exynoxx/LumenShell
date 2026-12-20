namespace LumenCommon {

    // Strip .desktop Exec field codes for a raw argv (AppInfo.launch() would
    // expand them). "%%" keeps one literal '%'.
    public string strip_field_codes(string exec) {
        var sb = new StringBuilder();
        int i = 0;
        unichar c;
        bool pct = false;
        while (exec.get_next_char(ref i, out c)) {
            if (pct) {
                if (c == '%') sb.append_c('%');
                pct = false;
            } else if (c == '%') {
                pct = true;
            } else {
                sb.append_unichar(c);
            }
        }
        return sb.str.strip();
    }
}

namespace LumenCommon {

    // Moves each launched pid out of our lumen@*.service cgroup into its own app scope.
    // ponytail: children forked before the move stay behind; use systemd-run if that matters.
    public AppLaunchContext app_scope_context(AppLaunchContext? ctx = null) {
        var c = ctx ?? new AppLaunchContext();
        c.launched.connect((info, data) => {
            int32 pid = 0;
            if (!data.lookup("pid", "i", out pid) || pid <= 0) return;
            string id = (info.get_id() ?? "app").replace(".desktop", "");
            var sb = new StringBuilder();
            for (int i = 0; i < id.length; i++)
                sb.append_c(id[i].isalnum() || id[i] == '.' || id[i] == '_' ? id[i] : '_');
            var props = new VariantBuilder(new VariantType("a(sv)"));
            props.add("(sv)", "PIDs", new Variant.array(VariantType.UINT32, { new Variant.uint32((uint32) pid) }));
            props.add("(sv)", "Slice", new Variant.string("app.slice"));
            props.add("(sv)", "CollectMode", new Variant.string("inactive-or-failed"));
            var args = new Variant("(ssa(sv)a(sa(sv)))", "app-lumen-%s-%d.scope".printf(sb.str, pid), "fail", props,
                                   new VariantBuilder(new VariantType("a(sa(sv))")));
            Bus.get.begin(BusType.SESSION, null, (o, r) => {
                try {
                    // Held until the reply: the shared bus is only weakly referenced.
                    var bus = Bus.get.end(r);
                    bus.call.begin("org.freedesktop.systemd1", "/org/freedesktop/systemd1", "org.freedesktop.systemd1.Manager",
                        "StartTransientUnit", args, null, DBusCallFlags.NONE, -1, null, (b, rr) => {
                            try { bus.call.end(rr); } catch (Error e) { warning("app scope: %s", e.message); }
                        });
                } catch (Error e) { warning("app scope: %s", e.message); }
            });
        });
        return c;
    }
}
