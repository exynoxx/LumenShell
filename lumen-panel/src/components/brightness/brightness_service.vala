// Sysfs reads + logind writes via LumenCommon.Backlight.
public class BrightnessService : GLib.Object {

    public signal void changed ();

    public bool available { get; private set; default = false; }
    public int  percent   { get; private set; default = 0; }

    private const uint POLL_MS = 1000;

    LumenCommon.Backlight? dev;
    uint watchers   = 0;
    uint poll_timer = 0;
    LumenCommon.Coalescer writer;

    public BrightnessService () {
        dev = LumenCommon.Backlight.find ("backlight");
        available = dev != null;
        writer = new LumenCommon.Coalescer ((pct) => dev.set_percent (pct));
        if (available) read ();
    }

    // Polled only while a slider is mapped (sysfs has no inotify). The slider
    // exists only when available, so neither watch() nor read() re-checks it.
    public void watch () {
        if (watchers++ > 0) return;
        read ();
        poll_timer = GLib.Timeout.add (POLL_MS, () => { read (); return Source.CONTINUE; });
    }

    public void unwatch () {
        if (watchers == 0 || --watchers > 0) return;
        GLib.Source.remove (poll_timer);
        poll_timer = 0;
    }

    void read () {
        if (writer.busy) return;
        int pct = dev.percent ().clamp (1, 100);
        if (pct == percent) return;
        percent = pct;
        changed ();
    }

    // Never drives the panel fully dark from the slider — clamp the low end to 1%.
    public void set_level (int pct) {
        pct = pct.clamp (1, 100);
        percent = pct;
        writer.push (pct);
    }
}
