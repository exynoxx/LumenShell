public class LumenProgressBar : Gtk.Widget {

    int _value = 0;

    // Set by the sole owner (battery tile) before first draw.
    public Gdk.RGBA track_color;
    public Gdk.RGBA fill_color;
    public Gdk.RGBA text_color  = LumenCommon.Draw.rgba(1f,    1f,    1f,    0.65f);

    public LumenProgressBar () {
        set_size_request(-1, 22);
        hexpand = true;
    }

    public void set_progress (int v) {
        v = v.clamp(0, 100);
        if (v == _value) return;
        _value = v;
        queue_draw();
    }

    public override void snapshot (Gtk.Snapshot s) {
        int w = get_width();
        int h = get_height();
        if (w <= 0 || h <= 0) return;

        float radius = (float) int.min(h / 2, 12);

        LumenCommon.Draw.fill_rounded(s, 0, 0, w, h, radius, track_color);

        int fill_w = (int) (w * _value / 100.0f);
        if (fill_w > 0) LumenCommon.Draw.fill_rounded(s, 0, 0, fill_w, h, radius, fill_color);

        var layout = LumenCommon.Draw.text_layout(this, "%d%%".printf(_value), 11);
        int tw, th;
        layout.get_pixel_size(out tw, out th);
        LumenCommon.Draw.draw_layout(s, layout, w - tw - 8, (h - th) / 2, text_color);
    }
}
