// Single-child circular reveal: the child is always allocated its full natural size
// at a fixed corner, and one eased `fraction` grows a circle from that corner (bottom-
// right, or top-right for a top panel) until it covers the box. Nothing is scaled or re-laid-out, so
// the child never visibly resizes mid-animation.
public class TrayReveal : Gtk.Widget {

    Gtk.Widget? _child = null;
    double _fraction = 0.0;   // 0 = collapsed, 1 = fully expanded
    bool   anchor_top;        // pin top-right (top panel) vs bottom-right

    uint  tick_id = 0;
    int64 anim_start_us = 0;
    double anim_from = 0.0;
    double anim_to   = 0.0;
    bool  _target = false;    // desired expanded state

    const int64 DURATION_US = 340000;

    // Painted here, inside the circle, so box and content reveal as one shape.
    Gdk.RGBA bg_color;
    float bg_radius;

    public signal void animation_done ();
    public signal void fraction_changed (double fraction);

    public double fraction { get { return _fraction; } }

    public TrayReveal (bool anchor_top, Gdk.RGBA bg_color, float bg_radius) {
        this.anchor_top = anchor_top;
        this.bg_color = bg_color;
        this.bg_radius = bg_radius;
        overflow = Gtk.Overflow.HIDDEN;
        // FILL: when the icon row is wider than the CC, the CC stretches to the box.
        halign = Gtk.Align.FILL;
        valign = anchor_top ? Gtk.Align.START : Gtk.Align.END;
    }

    public Gtk.Widget? child {
        get { return _child; }
        set {
            if (_child != null) _child.unparent ();
            _child = value;
            if (_child != null) {
                _child.set_parent (this);
                // Built ahead of the first open: stay unmapped until revealed.
                _child.set_child_visible (_target || tick_id != 0);
            }
            queue_resize ();
        }
    }

    public bool revealed  { get { return _target; } }
    public bool animating { get { return tick_id != 0; } }

    public void set_reveal (bool reveal) {
        if (reveal == _target && tick_id == 0) return;
        _target = reveal;
        anim_from = _fraction;
        anim_to   = reveal ? 1.0 : 0.0;
        anim_start_us = 0;
        // Re-map before the bloom (also when re-expanding mid-collapse).
        if (reveal && _child != null) _child.set_child_visible (true);
        if (tick_id == 0) tick_id = add_tick_callback (on_tick);
        // Grow the surface to full size in ONE step on expand; on collapse it shrinks
        // only once the animation settles (on_tick).
        queue_resize ();
    }

    bool on_tick (Gtk.Widget w, Gdk.FrameClock clock) {
        if (anim_start_us == 0) anim_start_us = clock.get_frame_time ();
        double t = (double) (clock.get_frame_time () - anim_start_us) / DURATION_US;
        if (t >= 1.0) {
            set_fraction (anim_to);
            tick_id = 0;
            // Unmap when collapsed, so hidden CC widgets stop polling and drawing.
            if (anim_to == 0.0 && _child != null) _child.set_child_visible (false);
            // tick_id is 0 now, so on collapse measure() drops to zero: shrink once.
            queue_resize ();
            animation_done ();
            return GLib.Source.REMOVE;
        }
        // ease-out cubic: fast start, gentle settle.
        double inv = 1.0 - t;
        double eased = 1.0 - inv * inv * inv;
        set_fraction (anim_from + (anim_to - anim_from) * eased);
        return GLib.Source.CONTINUE;
    }

    void set_fraction (double f) {
        _fraction = f.clamp (0.0, 1.0);
        fraction_changed (_fraction);
        // Per-frame changes are draw-only; a resize would reconfigure the layer surface.
        queue_draw ();
    }

    public override void measure (Gtk.Orientation orientation, int for_size,
                                  out int minimum, out int natural,
                                  out int minimum_baseline, out int natural_baseline) {
        minimum = 0;
        natural = 0;
        minimum_baseline = -1;
        natural_baseline = -1;
        // Collapsed: zero, without measuring the hidden CC on every panel relayout.
        if (_child == null || !_child.visible || !(_target || tick_id != 0)) return;

        int cmin, cnat, ib, nb;
        _child.measure (orientation, -1, out cmin, out cnat, out ib, out nb);
        // Full extent for the whole open cycle, so the surface resizes only twice.
        // Must be the MINIMUM: GTK only grows a layer-shell surface to the content's minimum.
        minimum = cnat;
        natural = minimum;
    }

    public override void size_allocate (int width, int height, int baseline) {
        if (_child == null || !_child.get_child_visible ()) return;

        int cw_min, cw_nat, ch_min, ch_nat, ib, nb;
        _child.measure (Gtk.Orientation.HORIZONTAL, -1, out cw_min, out cw_nat, out ib, out nb);
        _child.measure (Gtk.Orientation.VERTICAL,   -1, out ch_min, out ch_nat, out ib, out nb);

        // Never re-laid-out, so it can't judder; snapshot() does the visible reveal.
        int cw = int.max (cw_nat, width);
        int x = width - cw;
        int y = anchor_top ? 0 : height - ch_nat;
        var t = new Gsk.Transform ().translate ({ (float) x, (float) y });
        _child.allocate (cw, ch_nat, baseline, t);
    }

    public override void snapshot (Gtk.Snapshot s) {
        if (_child == null || _fraction <= 0.0) return;
        float w = get_width (), h = get_height ();
        if (w <= 0 || h <= 0) return;

        bool clip = _fraction < 1.0;
        if (clip) {
            // Centred on the anchored corner; full radius reaches the opposite one.
            float cy = anchor_top ? 0.0f : h;
            float r = (float) (_fraction * Math.sqrtf (w * w + h * h));
            var circle = Graphene.Rect ();
            circle.init (w - r, cy - r, 2 * r, 2 * r);
            var rr = Gsk.RoundedRect ();
            rr.init_from_rect (circle, r);
            s.push_rounded_clip (rr);
        }
        LumenCommon.Draw.fill_rounded (s, 0, 0, w, h, bg_radius, bg_color);
        snapshot_child (_child, s);
        if (clip) s.pop ();
    }

    public override void dispose () {
        if (_child != null) {
            _child.unparent ();
            _child = null;
        }
        base.dispose ();
    }
}
