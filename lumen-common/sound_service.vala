using GLib;

public class SinkInfo : GLib.Object {
    public string id;
    public string name;

    public SinkInfo(string id, string name) {
        this.id   = id;
        this.name = name;
    }
}

public class SourceInfo : GLib.Object {
    public string id;
    public string name;
    public bool   monitor;

    public SourceInfo(string id, string name, bool monitor) {
        this.id      = id;
        this.name    = name;
        this.monitor = monitor;
    }
}

public class StreamInfo : GLib.Object {
    public string index;
    public string app_name;
    public int    volume_pct;
    public bool   muted;
    public PulseAudio.CVolume cv;   // per-channel volume, scaled on write to keep balance

    public StreamInfo(string index, string app_name, int volume_pct, bool muted) {
        this.index      = index;
        this.app_name   = app_name;
        this.volume_pct = volume_pct;
        this.muted      = muted;
    }
}

// libpulse context on the GLib main loop (works on PipeWire via pipewire-pulse).
// Any subscribed event re-reads everything, at most once per main-loop pass.
public class SoundService : GLib.Object {

    public signal void state_changed();
    // Throttled to ~20 Hz.
    public signal void input_peak_changed(double peak);

    // Unclamped: over-amplified devices read > 100.
    public int        volume_percent { get; private set; default = 0; }
    public bool       muted          { get; private set; default = false; }
    public string     default_sink   { get; private set; default = ""; }
    public SinkInfo[] sinks          = {};

    public int          input_volume_percent { get; private set; default = 0; }
    public bool         input_muted          { get; private set; default = false; }
    public string       default_source       { get; private set; default = ""; }
    public SourceInfo[] sources              = {};
    public StreamInfo[] sink_inputs          = {};

    private PulseAudio.GLibMainLoop pa_loop = new PulseAudio.GLibMainLoop();
    private PulseAudio.Context      ctx;
    // Sources, sink inputs and input volume are only queried when set.
    private bool track_streams;
    private bool queued = false;
    // Default-device volume/mute ops in flight. A read answered meanwhile may
    // predate a later write (mid-drag), so its volume/mute are skipped; the
    // last write's own change event brings the final value.
    private int  writes = 0;
    private string[]? known_sinks = null;   // null until the first pass seeds it
    private PulseAudio.CVolume sink_cv;
    private PulseAudio.CVolume source_cv;
    // Filled by the list callbacks, published at end-of-list.
    private SinkInfo[]   next_sinks   = {};
    private SourceInfo[] next_sources = {};
    private StreamInfo[] next_inputs  = {};

    private GLib.Subprocess? meter_proc = null;
    private bool             meter_running = false;
    private int64            last_peak_emit_us = 0;

    // Ignores server events (not explicit refresh() calls) while set.
    public bool paused = false;

    public SoundService(bool track_streams = false) {
        this.track_streams = track_streams;
        connect_server();
    }

    // Callbacks below only capture `this`: libpulse holds them unowned, so a
    // closure over locals would be freed before it runs.
    private void connect_server() {
        writes = 0;   // ops of a dead context never call back
        ctx = new PulseAudio.Context(pa_loop.get_api(), "LumenShell");
        ctx.set_state_callback(on_state);
        ctx.connect(null, PulseAudio.Context.Flags.NOFAIL);
    }

    private void on_state(PulseAudio.Context c) {
        var st = c.get_state();
        if (st == PulseAudio.Context.State.READY) {
            c.set_subscribe_callback((c, t, idx) => { if (!paused) refresh(); });
            var mask = PulseAudio.Context.SubscriptionMask.SINK | PulseAudio.Context.SubscriptionMask.SERVER;
            if (track_streams) mask |= PulseAudio.Context.SubscriptionMask.SOURCE | PulseAudio.Context.SubscriptionMask.SINK_INPUT;
            c.subscribe(mask);
            refresh();
        } else if (st == PulseAudio.Context.State.FAILED || st == PulseAudio.Context.State.TERMINATED) {
            // Server gone (e.g. pipewire-pulse restart): retry on a fresh context.
            GLib.Timeout.add_seconds(2, () => { connect_server(); return Source.REMOVE; });
        }
    }

    public void refresh() {
        if (queued) return;
        queued = true;
        GLib.Idle.add(() => { queued = false; query(); return Source.REMOVE; });
    }

    // Replies arrive in request order, so the defaults are known before the lists.
    private void query() {
        if (ctx.get_state() != PulseAudio.Context.State.READY) return;
        ctx.get_server_info((c, i) => {
            if (i == null) return;
            string src = i.default_source_name ?? "";
            default_sink = i.default_sink_name ?? "";
            if (src != default_source) {
                default_source = src;
                if (meter_running) respawn_meter();
            }
        });
        ctx.get_sink_info_list((c, s, eol) => {
            if (eol == 0) {
                next_sinks += new SinkInfo(s.name, s.description ?? s.name);
                if (s.name == default_sink && writes == 0) {
                    sink_cv = s.volume;
                    volume_percent = to_pct(s.volume.max());
                    muted = s.mute != 0;
                }
                return;
            }
            publish_sinks();
            if (!track_streams) state_changed();
        });
        if (!track_streams) return;
        ctx.get_source_info_list((c, s, eol) => {
            if (eol == 0) {
                next_sources += new SourceInfo(s.name, s.description ?? s.name, s.monitor_of_sink != PulseAudio.INVALID_INDEX);
                if (s.name == default_source && writes == 0) {
                    source_cv = s.volume;
                    input_volume_percent = to_pct(s.volume.max());
                    input_muted = s.mute != 0;
                }
                return;
            }
            sources = next_sources;
            next_sources = {};
        });
        ctx.get_sink_input_info_list((c, s, eol) => {
            if (eol == 0) {
                string name = s.proplist.gets(PulseAudio.Proplist.PROP_APPLICATION_NAME) ?? s.proplist.gets(PulseAudio.Proplist.PROP_MEDIA_NAME)
                              ?? s.proplist.gets(PulseAudio.Proplist.PROP_APPLICATION_PROCESS_BINARY) ?? "Application";
                var si = new StreamInfo(s.index.to_string(), name, to_pct(s.volume.max()), s.mute != 0);
                si.cv = s.volume;
                next_inputs += si;
                return;
            }
            sink_inputs = next_inputs;
            next_inputs = {};
            state_changed();
        });
    }

    // A Bluetooth sink that just appeared becomes the output, like PipeWire's
    // switch-on-connect. The first pass only seeds.
    private void publish_sinks() {
        string[] ids = {};
        foreach (var x in next_sinks) {
            ids += x.id;
            if (known_sinks != null && x.id.has_prefix("bluez_") && !(x.id in known_sinks) && x.id != default_sink)
                change_default_sink(x.id);
        }
        known_sinks = ids;
        sinks = next_sinks;
        next_sinks = {};
    }

    private static int to_pct(PulseAudio.Volume v) {
        return (int) (((uint64) v * 100 + PulseAudio.Volume.NORM / 2) / PulseAudio.Volume.NORM);
    }

    private static PulseAudio.Volume to_vol(int pct) {
        return (PulseAudio.Volume) ((uint64) pct * PulseAudio.Volume.NORM / 100);
    }

    private void track(PulseAudio.Operation? op) {
        if (op != null) writes++;
    }

    private void write_done(PulseAudio.Context c, int success) {
        writes--;
    }

    // max > 100 allows over-amplification (Settings' slider, up to 150).
    public void change_volume(int pct, int max = 100) {
        pct = pct.clamp(0, max);
        if (pct == volume_percent && !muted) return;
        volume_percent = pct;
        if (sink_cv.channels > 0) {
            sink_cv.scale(to_vol(pct));
            track(ctx.set_sink_volume_by_name(default_sink, sink_cv, write_done));
        }
        if (muted) {
            muted = false;
            track(ctx.set_sink_mute_by_name(default_sink, false, write_done));
        }
        state_changed();
    }

    public void toggle_mute() {
        muted = !muted;
        track(ctx.set_sink_mute_by_name(default_sink, muted, write_done));
        state_changed();
    }

    public void change_default_sink(string sink_id) {
        if (sink_id == "") return;
        ctx.set_default_sink(sink_id);
        default_sink = sink_id;
        state_changed();
    }

    public void change_input_volume(int pct) {
        pct = pct.clamp(0, 100);
        if (pct == input_volume_percent && !input_muted) return;
        input_volume_percent = pct;
        if (source_cv.channels > 0) {
            source_cv.scale(to_vol(pct));
            track(ctx.set_source_volume_by_name(default_source, source_cv, write_done));
        }
        if (input_muted) {
            input_muted = false;
            track(ctx.set_source_mute_by_name(default_source, false, write_done));
        }
        state_changed();
    }

    public void toggle_input_mute() {
        input_muted = !input_muted;
        track(ctx.set_source_mute_by_name(default_source, input_muted, write_done));
        state_changed();
    }

    public void change_default_source(string source_id) {
        if (source_id == "") return;
        ctx.set_default_source(source_id);
        default_source = source_id;
        if (meter_running) respawn_meter();
        state_changed();
    }

    public void change_sink_input_volume(string index, int pct) {
        foreach (var s in sink_inputs) {
            if (s.index != index) continue;
            s.volume_pct = pct.clamp(0, 150);
            s.cv.scale(to_vol(s.volume_pct));
            ctx.set_sink_input_volume((uint32) int.parse(index), s.cv);
            state_changed();
            return;
        }
    }

    public void toggle_sink_input_mute(string index) {
        foreach (var s in sink_inputs) {
            if (s.index != index) continue;
            s.muted = !s.muted;
            ctx.set_sink_input_mute((uint32) int.parse(index), s.muted);
            state_changed();
            return;
        }
    }

    // Opt-in input meter: never started by the ctor, so lumen-panel never holds
    // the mic open. Only lumen-settings' Sound page starts it.

    public bool meter_available() {
        return GLib.Environment.find_program_in_path("parec") != null;
    }

    public void start_input_monitor() {
        if (meter_running) return;
        if (!meter_available()) return;
        meter_running = true;
        spawn_meter();
    }

    public void stop_input_monitor() {
        meter_running = false;
        kill_meter();
        input_peak_changed(0.0);
    }

    private void respawn_meter() {
        kill_meter();
        spawn_meter();
    }

    private void kill_meter() {
        if (meter_proc != null) {
            meter_proc.force_exit();
            meter_proc = null;
        }
    }

    private void spawn_meter() {
        if (!meter_running) return;
        try {
            string[] argv = { "parec" };
            if (default_source != "") {
                argv += "-d";
                argv += default_source;
            }
            argv += "--raw";
            argv += "--format=u8";
            argv += "--channels=1";
            argv += "--rate=8000";
            argv += "--stream-name=lumen-settings-meter";

            meter_proc = new GLib.Subprocess.newv(argv,
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_SILENCE);
            read_loop.begin(meter_proc.get_stdout_pipe(), meter_proc);
        } catch (GLib.Error e) {
            meter_proc = null;
        }
    }

    // `owner` pins this loop's subprocess, so a respawn makes the old loop exit.
    private async void read_loop(GLib.InputStream stream, GLib.Subprocess owner) {
        while (meter_running && meter_proc == owner) {
            try {
                var bytes = yield stream.read_bytes_async(2048, GLib.Priority.DEFAULT, null);
                if (bytes == null || bytes.get_size() == 0) break;

                int max = 0;
                foreach (var b in bytes.get_data()) {
                    int d = ((int) b) - 128;
                    if (d < 0) d = -d;
                    if (d > max) max = d;
                }
                double peak = ((double) max) / 128.0;
                if (peak > 1.0) peak = 1.0;

                int64 now = GLib.get_monotonic_time();
                if (now - last_peak_emit_us >= 50000) {   // ~20 Hz
                    last_peak_emit_us = now;
                    input_peak_changed(peak);
                }
            } catch (GLib.Error e) {
                break;
            }
        }
    }
}
