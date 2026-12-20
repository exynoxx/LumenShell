public class AppEntry : Gtk.Button {

    public const int SLOT_WIDTH = 56;
    public const int SLOT_HEIGHT = 48;
    public const int ICON_SIZE = 32;

    public string app_id { get; construct; }
    public string display_name { get; private set; }
    // Null when no .desktop file resolved: no launch, no themed icon.
    public DesktopAppInfo? info { get; private set; default = null; }
    public bool   is_pinned    { get; set;     default = false; }

    internal Gee.ArrayList<uint> window_ids = new Gee.ArrayList<uint>();
    int cycle_idx = 0;
    // Pushed by AppBar on toplevel focus changes; never derived at draw time.
    internal bool active = false;
    internal uint focused_id = 0;

    // Rendered translate and AppBar's slide target; the dragged entry's offset
    // follows the pointer instead.
    public double drag_offset_x = 0;
    public double drag_target_x = 0;
    public bool   dragging      = false;

    Gtk.Image image;
    // Kept for drawing the stacked back copies of multi-window apps.
    internal Gdk.Paintable? icon_paintable = null;
    AppPopupMenu? popup = null;
    AppIndicators indicators;

    public signal void pin_toggled ();

    // AppBar owns sibling order; the gesture only reports begin / move / drop.
    public signal void drag_started ();
    public signal void drag_moved   (double offset_x);
    public signal void drag_dropped ();

    public AppEntry (string app_id, AppMetadata meta) {
        GLib.Object(app_id: app_id);
        this.display_name = meta.name == "" ? app_id : meta.name;
        this.info         = meta.info;

        add_css_class("app-entry");
        if (PanelConfig.hover_style != PanelConfig.HoverStyle.FLAT) add_css_class("hover-custom");
        set_size_request(SLOT_WIDTH, SLOT_HEIGHT);
        tooltip_text = display_name;

        image = new Gtk.Image() {
            pixel_size = ICON_SIZE,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
        };
        set_child(image);
        load_icon();
        indicators = new AppIndicators(this);

        clicked.connect(on_primary_click);

        var rclick = new Gtk.GestureClick() { button = Gdk.BUTTON_SECONDARY };
        rclick.released.connect((n, x, y) => show_popup());
        add_controller(rclick);

        var drag = new Gtk.GestureDrag();
        drag.drag_update.connect((ox, oy) => {
            // Below the threshold, leave the gesture unclaimed so a near-still
            // press still resolves as a normal click (activate/cycle windows).
            if (!dragging && Math.fabs(ox) < DRAG_THRESHOLD) return;
            if (!dragging) {
                dragging = true;
                add_css_class("dragging");
                // Claiming cancels Gtk.Button's internal click gesture, so a
                // real drag won't also activate the app on release.
                drag.set_state(Gtk.EventSequenceState.CLAIMED);
                press_target = 0f;
                animate();
                drag_started();
            }
            drag_offset_x = ox;
            drag_moved(ox);
            queue_draw();
        });
        drag.drag_end.connect((ox, oy) => {
            if (!dragging) return;
            dragging = false;
            remove_css_class("dragging");
            drag_dropped();
        });
        add_controller(drag);
    }

    const double DRAG_THRESHOLD = 8.0;

    public bool has_open_windows () { return window_ids.size > 0; }

    public void add_window (uint id) {
        if (!window_ids.contains(id)) window_ids.add(id);
        // A freshly-added window needs its minimize target right away, even if
        // no re-layout follows (compute_bounds no-ops until we're allocated).
        push_minimize_targets();
        queue_draw();
    }

    // Minimize target for the compositor's genie animation (without it the window
    // squeezes into its own origin). GTK root coords == layer-surface coords.
    void push_minimize_targets () {
        if (window_ids.size == 0) return;
        var root = get_root() as Gtk.Window;
        if (root == null) return;
        var gdk_surface = root.get_surface();
        if (!(gdk_surface is Gdk.Wayland.Surface)) return;
        unowned Wl.Surface wl = ((Gdk.Wayland.Surface) gdk_surface).get_wl_surface();

        Graphene.Rect b;
        if (!compute_bounds((Gtk.Widget) root, out b)) return;
        int w = (int) b.get_width();
        int h = (int) b.get_height();
        if (w <= 0 || h <= 0) return;
        int x = (int) b.get_x();
        int y = (int) b.get_y();

        foreach (var id in window_ids)
            WLHooks.toplevel_set_rectangle_by_id(id, wl, x, y, w, h);
    }

    public override void size_allocate (int width, int height, int baseline) {
        base.size_allocate(width, height, baseline);
        push_minimize_targets();
    }

    public void remove_window (uint id) {
        var i = window_ids.index_of(id);
        if (i < 0) return;
        window_ids.remove_at(i);
        if (cycle_idx >= window_ids.size) cycle_idx = 0;
        if (id == focused_id) set_active(false);
        queue_draw();
    }

    // `id` (one of ours) took focus.
    public void mark_focused (uint id) {
        var i = window_ids.index_of(id);
        if (i >= 0) cycle_idx = (i + 1) % window_ids.size;
        focused_id = id;
        set_active(true);
        queue_draw();   // split/ticks show which window
    }

    public void set_active (bool a) {
        if (a == active) return;
        active = a;
        // The pill grows in each time the entry becomes active.
        pill_t = 0f;
        pill_target = a ? 1f : 0f;
        if (a && PanelConfig.active_indicator == PanelConfig.ActiveIndicator.PILL) animate();
        queue_draw();
    }

    void on_primary_click () {
        if (has_open_windows()) {
            var id = window_ids[cycle_idx];
            cycle_idx = (cycle_idx + 1) % window_ids.size;
            ToplevelStore.instance.activate(id);
            return;
        }
        launch_new_window();
    }

    public void launch_new_window () {
        if (info == null) {
            stderr.printf("AppEntry %s: no .desktop entry to launch\n", app_id);
            return;
        }
        try {
            info.launch(null, LumenCommon.app_scope_context());
        } catch (Error e) {
            stderr.printf("Launch failed for %s: %s\n", app_id, e.message);
        }
    }

    public void close_all_windows () {
        var ids = new Gee.ArrayList<uint>();
        ids.add_all(window_ids);
        foreach (var id in ids) ToplevelStore.instance.close(id);
    }

    void show_popup () {
        if (popup == null) popup = new AppPopupMenu(this);
        popup.refresh();
        popup.popup();
    }

    // has_gicon gates the fallback: lookup_by_gicon never fails, it silently
    // yields "image-missing".
    void load_icon () {
        GLib.Icon? gicon = (info != null) ? info.get_icon() : null;
        var theme = Gtk.IconTheme.get_for_display(Gdk.Display.get_default());
        if (gicon != null && (!(gicon is GLib.ThemedIcon) || theme.has_gicon(gicon))) {
            // Looked up at twice ICON_SIZE, drawn at ICON_SIZE: themes like Tela file a
            // 16 px drawing in a "16..32 Scalable" dir (and its @2x twin), which any 32 px
            // lookup picks and upscales into a blur. 64 px lands in the full-size art.
            icon_paintable = theme.lookup_by_gicon(
                gicon, ICON_SIZE * 2, scale_factor, Gtk.TextDirection.NONE, 0);
            image.set_from_paintable(icon_paintable);
            return;
        }
        image.set_from_resource("/dev/lumen/panel/icons/app.svg");
        icon_paintable = Gdk.Texture.from_resource("/dev/lumen/panel/icons/app.svg");
    }

    const float LIFT_PX = 3;
    const float LIFT_SCALE   = 0.06f;  // added to 1.0 at full lift
    const float LIFT_MS      = 120f;
    const float PRESS_SCALE  = 0.14f;  // subtracted from 1.0 at full press
    const float PRESS_MS     = 100f;
    const float PILL_MS      = 250f;

    // Multi-window apps draw 2 back copies offset up-left; STACK_RECENTER shifts
    // the group back down-right so it reads as centred.
    const int STACK_OFFSET = 3;  // px diagonal step per back layer
    const float STACK_RECENTER = STACK_OFFSET;  // == (STACK_OFFSET * 2) / 2

    public override void snapshot (Gtk.Snapshot s) {
        bool shifted = drag_offset_x != 0 || dragging;
        if (shifted) {
            s.save();
            var t = Graphene.Point();
            t.init((float) drag_offset_x, dragging ? -5 : 0f);
            s.translate(t);
        }

        indicators.draw_back(s, (get_state_flags() & Gtk.StateFlags.PRELIGHT) != 0 && !dragging);

        float lift  = ease_out(lift_t);
        float press = ease_out(press_t);
        bool  moved = lift > 0 || press > 0;
        if (moved) {
            float cx = get_width() / 2f, cy = get_height() / 2f;
            float k = (1f + LIFT_SCALE * lift) * (1f - PRESS_SCALE * press);
            s.save();
            var c = Graphene.Point();
            c.init(cx, cy - LIFT_PX * lift);
            s.translate(c);
            s.scale(k, k);
            c.init(-cx, -cy);
            s.translate(c);
        }
        if (lift > 0) {
            Gsk.Shadow[] shadow = { { LumenCommon.Draw.rgba(0f, 0f, 0f, 0.35f * lift), 0f, 2, 3 } };
            s.push_shadow(shadow);
        }
        bool dim = indicators.push_dim(s);

        // Back copies first so the real Gtk.Image (front) draws on top.
        bool stacked = AppIndicators.stacks_windows() && window_ids.size > 1 && icon_paintable != null;
        if (stacked) {
            s.save();
            var r = Graphene.Point();
            r.init(STACK_RECENTER, STACK_RECENTER);
            s.translate(r);
            float cx = (get_width()  - ICON_SIZE) / 2f;
            float cy = (get_height() - ICON_SIZE) / 2f;
            for (int layer = 2; layer >= 1; layer--) {   // furthest first
                var p = Graphene.Point();
                p.init(cx - STACK_OFFSET * layer, cy - STACK_OFFSET * layer);
                s.save();
                s.translate(p);
                icon_paintable.snapshot(s, ICON_SIZE, ICON_SIZE);
                s.restore();  // transform
            }
        }

        base.snapshot(s);

        if (stacked) s.restore();  // stack recenter
        if (dim) {
            s.pop();      // color matrix
            s.pop();      // opacity
        }
        if (lift > 0) s.pop();   // shadow
        if (moved) s.restore();  // lift / press
        indicators.draw_front(s);

        if (shifted) s.restore();
    }

    // 0..1 linear progress, eased at draw time; one tick callback drives both.
    float lift_t = 0f;
    float lift_target = 0f;
    internal float pill_t = 0f;
    float pill_target = 0f;
    float press_t = 0f;
    float press_target = 0f;
    uint  anim_tick = 0;
    int64 last_frame = 0;

    public override void state_flags_changed (Gtk.StateFlags previous) {
        base.state_flags_changed(previous);
        bool hover = (get_state_flags() & Gtk.StateFlags.PRELIGHT) != 0;
        if (PanelConfig.hover_style == PanelConfig.HoverStyle.LIFT) {
            float target = hover ? 1f : 0f;
            if (target != lift_target) {
                lift_target = target;
                animate();
            }
        }
        float press = (get_state_flags() & Gtk.StateFlags.ACTIVE) != 0 && !dragging ? 1f : 0f;
        if (press != press_target) {
            press_target = press;
            animate();
        }
        if ((hover != ((previous & Gtk.StateFlags.PRELIGHT) != 0))) queue_draw();
    }

    void animate () {
        if (anim_tick == 0) anim_tick = add_tick_callback(on_tick);
    }

    bool on_tick (Gtk.Widget w, Gdk.FrameClock clock) {
        int64 now = clock.get_frame_time();
        float dt = last_frame == 0 ? 0f : (float) ((now - last_frame) / 1000.0);
        last_frame = now;
        lift_t = approach(lift_t, lift_target, dt / LIFT_MS);
        pill_t = approach(pill_t, pill_target, dt / PILL_MS);
        press_t = approach(press_t, press_target, dt / PRESS_MS);
        queue_draw();
        if (lift_t == lift_target && pill_t == pill_target && press_t == press_target) {
            anim_tick = 0;
            last_frame = 0;
            return Source.REMOVE;
        }
        return Source.CONTINUE;
    }

    static float approach (float v, float target, float step) {
        return v < target ? float.min(v + step, target) : float.max(v - step, target);
    }

    internal static float ease_out (float t) {
        float u = 1f - t;
        return 1f - u * u * u;
    }
}
