using GLib;

public class Backends {

    public struct State {
        public double value;   // 0..1
        public bool   muted;
    }

    // Setters use run_capture, not spawn_detached: the follow-up query must
    // observe the new value.
    private static void set_sync(string[] argv) {
        LumenCommon.Proc.run_capture(argv);
    }

    // Keys cap at 100%: over-amplification is a Settings-slider choice. Relative
    // steps are kept where possible because an absolute value flattens balance.
    private static string raise_arg(int cur, int step) {
        return cur + step <= 100 ? "+%d%%".printf(step) : "%d%%".printf(int.max(cur, 100));
    }

    // From above 100% the first press lands straight on 100 - step instead of
    // grinding through steps the clamped OSD can't show.
    private static string lower_arg(int cur, int step) {
        return cur > 100 ? "%d%%".printf(100 - step) : "-%d%%".printf(step);
    }

    private static int current_percent(string what, string target) {
        return raw_percent(LumenCommon.Proc.run_capture(
            new string[]{ "pactl", "get-%s-volume".printf(what), target }) ?? "");
    }

    // The OSD value is computed from the pre-change read rather than re-queried:
    // raise is get + set + unmute (muted is then known false), lower is
    // get + set + get-mute. Mirrors raise_arg/lower_arg exactly.
    private static State volume_raise(string what, string target, int step) {
        int cur = current_percent(what, target);
        set_sync(new string[]{ "pactl", "set-%s-volume".printf(what), target, raise_arg(cur, step) });
        set_sync(new string[]{ "pactl", "set-%s-mute".printf(what), target, "0" });
        int now = cur + step <= 100 ? cur + step : int.max(cur, 100);
        return State() { value = clamp_unit(now), muted = false };
    }

    private static State volume_lower(string what, string target, int step) {
        int cur = current_percent(what, target);
        set_sync(new string[]{ "pactl", "set-%s-volume".printf(what), target, lower_arg(cur, step) });
        int now = cur > 100 ? 100 - step : cur - step;
        string? mute = LumenCommon.Proc.run_capture(
            new string[]{ "pactl", "get-%s-mute".printf(what), target });
        return State() { value = clamp_unit(now), muted = (mute ?? "").down().contains("yes") };
    }

    public static State output_volume_raise(int step) {
        return volume_raise("sink", "@DEFAULT_SINK@", step);
    }

    public static State output_volume_lower(int step) {
        return volume_lower("sink", "@DEFAULT_SINK@", step);
    }

    public static State output_volume_mute_toggle() {
        set_sync(new string[]{ "pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle" });
        return query_sink();
    }

    public static State query_sink() {
        string? vol = LumenCommon.Proc.run_capture(
            new string[]{ "pactl", "get-sink-volume", "@DEFAULT_SINK@" });
        string? mute = LumenCommon.Proc.run_capture(
            new string[]{ "pactl", "get-sink-mute", "@DEFAULT_SINK@" });
        return State() {
            value = parse_percent(vol ?? ""),
            muted = (mute ?? "").down().contains("yes")
        };
    }

    public static State input_volume_raise(int step) {
        return volume_raise("source", "@DEFAULT_SOURCE@", step);
    }

    public static State input_volume_lower(int step) {
        return volume_lower("source", "@DEFAULT_SOURCE@", step);
    }

    public static State input_volume_mute_toggle() {
        set_sync(new string[]{ "pactl", "set-source-mute", "@DEFAULT_SOURCE@", "toggle" });
        return query_source();
    }

    public static State query_source() {
        string? vol = LumenCommon.Proc.run_capture(
            new string[]{ "pactl", "get-source-volume", "@DEFAULT_SOURCE@" });
        string? mute = LumenCommon.Proc.run_capture(
            new string[]{ "pactl", "get-source-mute", "@DEFAULT_SOURCE@" });
        return State() {
            value = parse_percent(vol ?? ""),
            muted = (mute ?? "").down().contains("yes")
        };
    }

    private static double parse_percent(string text) {
        return clamp_unit(raw_percent(text));
    }

    private static double clamp_unit(int percent) {
        return (percent / 100.0).clamp(0.0, 1.0);
    }

    // First "NN%" in pactl output, unclamped (over-amplified sinks read > 100).
    private static int raw_percent(string text) {
        MatchInfo info;
        int v = 0;
        if (/([0-9]{1,3})%/.match(text, 0, out info) && int.try_parse(info.fetch(1), out v)) return v;
        return 0;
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
