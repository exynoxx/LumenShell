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
    public uint32 index;
    public string app_name;
    public int    volume_pct;
    public bool   muted;
    public PulseAudio.CVolume cv;   // per-channel volume, scaled on write to keep balance

    public StreamInfo(uint32 index, string app_name, int volume_pct, bool muted) {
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
    // ~20 Hz while the input meter runs.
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
    // Volume/mute ops in flight. A read answered meanwhile may predate a later
    // write (mid-drag), so its volumes, mutes and stream list are skipped; the
    // last write to finish reads again.
    private int  writes = 0;
    private string[]? known_sinks = null;   // null until the first pass seeds it
    private PulseAudio.CVolume sink_cv;
    private PulseAudio.CVolume source_cv;
    // Filled by the list callbacks, published at end-of-list.
    private SinkInfo[]   next_sinks   = {};
    private SourceInfo[] next_sources = {};
    private StreamInfo[] next_inputs  = {};

    private PulseAudio.Stream? meter = null;
    private bool metering = false;   // wanted; reopened after a reconnect

    public SoundService(bool track_streams = false) {
        this.track_streams = track_streams;
        connect_server();
    }

    // Callbacks below only capture `this`: libpulse holds them unowned, so a
    // closure over locals would be freed before it runs.
    private void connect_server() {
        writes = 0;   // ops of a dead context never call back
        meter  = null;
        ctx = new PulseAudio.Context(pa_loop.get_api(), "LumenShell");
        ctx.set_state_callback(on_state);
        ctx.connect(null, PulseAudio.Context.Flags.NOFAIL);
    }

    private void on_state(PulseAudio.Context c) {
        var st = c.get_state();
        if (st == PulseAudio.Context.State.READY) {
            c.set_subscribe_callback((c, t, idx) => refresh());
            var mask = PulseAudio.Context.SubscriptionMask.SINK | PulseAudio.Context.SubscriptionMask.SERVER;
            if (track_streams) mask |= PulseAudio.Context.SubscriptionMask.SOURCE | PulseAudio.Context.SubscriptionMask.SINK_INPUT;
            c.subscribe(mask);
            refresh();
            if (metering) open_meter();
        } else if (st == PulseAudio.Context.State.FAILED || st == PulseAudio.Context.State.TERMINATED) {
            // Server gone (e.g. pipewire-pulse restart): retry on a fresh context.
            GLib.Timeout.add_seconds(2, () => { connect_server(); return Source.REMOVE; });
        }
    }

    private void refresh() {
        if (queued) return;
        queued = true;
        GLib.Idle.add(() => { queued = false; query(); return Source.REMOVE; });
    }

    // Replies arrive in request order, so the defaults are known before the lists.
    private void query() {
        if (ctx.get_state() != PulseAudio.Context.State.READY) return;
        ctx.get_server_info((c, i) => {
            if (i == null) return;
            // A CVolume carries its device's channel map: drop it when the device changes.
            if (default_sink != (i.default_sink_name ?? "")) sink_cv.channels = 0;
            if (default_source != (i.default_source_name ?? "")) source_cv.channels = 0;
            default_sink   = i.default_sink_name ?? "";
            default_source = i.default_source_name ?? "";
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
                var si = new StreamInfo(s.index, name, to_pct(s.volume.max()), s.mute != 0);
                si.cv = s.volume;
                next_inputs += si;
                return;
            }
            if (writes == 0) sink_inputs = next_inputs;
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
        if (--writes == 0) refresh();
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
        sink_cv.channels = 0;   // the old sink's channel map; re-read before the next volume write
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
        source_cv.channels = 0;   // the old source's channel map; re-read before the next volume write
        state_changed();
    }

    public void change_sink_input_volume(uint32 index, int pct) {
        foreach (var s in sink_inputs) {
            if (s.index != index) continue;
            s.volume_pct = pct.clamp(0, 150);
            s.cv.scale(to_vol(s.volume_pct));
            track(ctx.set_sink_input_volume(index, s.cv, write_done));
            state_changed();
            return;
        }
    }

    public void toggle_sink_input_mute(uint32 index) {
        foreach (var s in sink_inputs) {
            if (s.index != index) continue;
            s.muted = !s.muted;
            track(ctx.set_sink_input_mute(index, s.muted, write_done));
            state_changed();
            return;
        }
    }

    // Opt-in input meter: never started by the ctor, so lumen-panel never holds
    // the mic open. Only lumen-settings' Sound page starts it. No device is
    // named, so the server moves it along with the default source.
    public void start_input_monitor() {
        if (metering) return;
        metering = true;
        if (ctx.get_state() == PulseAudio.Context.State.READY) open_meter();
    }

    private void open_meter() {
        // PEAK_DETECT: one sample per period, holding that period's peak.
        var spec = PulseAudio.SampleSpec() { format = PulseAudio.SampleFormat.FLOAT32NE, rate = 20, channels = 1 };
        var attr = PulseAudio.Stream.BufferAttr() { maxlength = uint32.MAX, fragsize = (uint32) sizeof(float) };
        meter = new PulseAudio.Stream(ctx, "Input level", spec);
        meter.set_read_callback(on_peak);
        meter.connect_record(null, attr, PulseAudio.Stream.Flags.PEAK_DETECT | PulseAudio.Stream.Flags.ADJUST_LATENCY);
    }

    public void stop_input_monitor() {
        metering = false;
        if (meter != null) meter.disconnect();
        meter = null;
        input_peak_changed(0.0);
    }

    private void on_peak(PulseAudio.Stream s, size_t nbytes) {
        void* data;
        size_t len;
        if (s.peek(out data, out len) < 0 || len == 0) return;
        // data is null for a hole in the stream; it still has to be dropped.
        double peak = data != null ? ((float*) data)[len / sizeof(float) - 1] : 0.0;
        s.drop();
        input_peak_changed(peak.abs().clamp(0.0, 1.0));
    }
}
