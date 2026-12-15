using GLib;

public class Backends {

    public struct State {
        public double value;   // 0..1
        public bool   muted;
    }

    // Keys cap at 100%: over-amplification is a Settings-slider choice. From
    // above 100% the first press down lands on 100 - step instead of grinding
    // through steps the clamped OSD can't show. Raising unmutes.
    public static State volume_step(bool mic, int delta) {
        return change_volume(mic, (ref pct, ref muted) => {
            if (delta > 0) {
                pct = int.max(pct, int.min(pct + delta, 100));
                muted = false;
            } else {
                pct = int.max(int.min(pct, 100) + delta, 0);
            }
        });
    }

    public static State volume_mute_toggle(bool mic) {
        return change_volume(mic, (ref pct, ref muted) => { muted = !muted; });
    }

    private delegate void Edit(ref int pct, ref bool muted);

    // Reads the default sink/source, applies `edit`, writes back what changed.
    // Synchronous: callbacks run inside iterate(), while the locals they capture live.
    private static State change_volume(bool mic, Edit edit) {
        var loop = new PulseAudio.MainLoop();
        var ctx  = new PulseAudio.Context(loop.get_api(), "lumen-osdctl");
        ctx.connect(null, PulseAudio.Context.Flags.NOAUTOSPAWN);
        while (ctx.get_state() != PulseAudio.Context.State.READY) {
            if (ctx.get_state() == PulseAudio.Context.State.FAILED || ctx.get_state() == PulseAudio.Context.State.TERMINATED || loop.iterate() < 0) {
                stderr.printf("lumen-osdctl: no sound server\n");
                return State() { value = 0.0, muted = false };
            }
        }

        string target = mic ? "@DEFAULT_SOURCE@" : "@DEFAULT_SINK@";
        bool found = false, was_muted = false;
        var cv = PulseAudio.CVolume();
        if (mic) finish(loop, ctx.get_source_info_by_name(target, (c, i, eol) => { if (i != null) { found = true; cv = i.volume; was_muted = i.mute != 0; } }));
        else     finish(loop, ctx.get_sink_info_by_name(target, (c, i, eol) => { if (i != null) { found = true; cv = i.volume; was_muted = i.mute != 0; } }));
        if (!found) return State() { value = 0.0, muted = false };

        int  was   = (int) (((uint64) cv.max() * 100 + PulseAudio.Volume.NORM / 2) / PulseAudio.Volume.NORM);
        int  pct   = was;
        bool muted = was_muted;
        edit(ref pct, ref muted);

        if (pct != was) {
            cv.scale((PulseAudio.Volume) ((uint64) pct * PulseAudio.Volume.NORM / 100));   // keeps the balance
            finish(loop, mic ? ctx.set_source_volume_by_name(target, cv) : ctx.set_sink_volume_by_name(target, cv));
        }
        if (muted != was_muted)
            finish(loop, mic ? ctx.set_source_mute_by_name(target, muted) : ctx.set_sink_mute_by_name(target, muted));
        return State() { value = (pct / 100.0).clamp(0.0, 1.0), muted = muted };
    }

    private static void finish(PulseAudio.MainLoop loop, PulseAudio.Operation? op) {
        while (op != null && op.get_state() == PulseAudio.Operation.State.RUNNING && loop.iterate() >= 0) {}
    }

    public static State brightness_raise(int step) { return step_backlight("backlight", "", step); }
    public static State brightness_lower(int step) { return step_backlight("backlight", "", -step); }
    public static State kbd_brightness_raise(int step) { return step_backlight("leds", "::kbd_backlight", step); }
    public static State kbd_brightness_lower(int step) { return step_backlight("leds", "::kbd_backlight", -step); }

    private static State step_backlight(string subsystem, string suffix, int delta) {
        var dev = LumenCommon.Backlight.find(subsystem, suffix);
        if (dev == null) return State() { value = 0.0, muted = false };
        return State() { value = dev.step(delta) / 100.0, muted = false };
    }

    public static bool caps_lock_on() {
        try {
            var dir = Dir.open("/sys/class/leds");
            string? name = null;
            while ((name = dir.read_name()) != null) {
                if (!name.has_suffix("::capslock")) continue;
                string path = "/sys/class/leds/" + name + "/brightness";
                string contents = "";
                if (FileUtils.get_contents(path, out contents)) {
                    return contents.strip() != "0";
                }
            }
        } catch (Error e) {}
        return false;
    }
}
