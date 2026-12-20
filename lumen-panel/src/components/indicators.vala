// AppEntry's hover / active / open indicator drawing. Styles are fixed at
// startup (PanelConfig); state (active, window count, pill progress) is read
// from the entry, which updates it on toplevel-store events, never here.
public class AppIndicators : GLib.Object {

    // Plain statics are safe: class_init runs on the first AppEntry, after Theme.install().
    static Gdk.RGBA WHITE  = Theme.rgba("app.indicator");
    static Gdk.RGBA ACCENT = Theme.rgba("app.active-underline");   // = @app_active_underline in the CSS
    static Gdk.RGBA HOVER  = Theme.rgba("app.hover");
    static Gdk.RGBA OPEN   = Theme.color("app.open-indicator-color", "rgba(61,122,255,1)");

    const int CHIP_INSET_X = 6;
    const int CHIP_INSET_Y = 5;
    const int CHIP_RADIUS = 11;

    const int UNDERLINE_H = 3;
    const int PILL_W = 18;
    const int PILL_H = 3;
    const int PILL_GAP = 3;  // px from the pill to the panel-side edge
    const int CARET_W = 11;
    const int CARET_H = 6;

    const int TINT_INSET_X = 8;
    const int TINT_INSET_Y = 6;
    const int TINT_RADIUS = 12;
    const int TINT_BAR_W = 13;
    const int TINT_BAR_H = 2;
    const int TINT_BAR_GAP = 2;
    const int TINT_SAMPLE = 16;  // px the icon is rendered at for averaging

    const int COLUMN_RADIUS = 10;
    const float COLUMN_ALPHA = 0.65f;
    const int SPLIT_INSET = 6;
    const int SPLIT_H = 2;
    const int SPLIT_GAP = 2;
    static Gdk.RGBA SPLIT_DIM = Theme.rgba("app.indicator", 0.35f);

    // Ray radii are keyed off the icon, not the slot, so the tips stay inside it.
    const int SUNSHINE_RAYS = 12;

    static Gdk.RGBA ACTIVE_GLASS_TOP = LumenCommon.Draw.rgba(0.08f, 0.16f, 0.35f, 0.60f);
    static Gdk.RGBA ACTIVE_GLASS_BOT = LumenCommon.Draw.rgba(0.08f, 0.16f, 0.35f, 0.30f);
    static Gdk.RGBA ACTIVE_CIRCLE_FILL = Theme.rgba("app.indicator", 0.65f);

    // Pinned-but-closed icons under dim-closed.
    const float DIM_OPACITY    = 0.65f;
    const float DIM_SATURATION = 0.2f;
    const float DIM_BRIGHTNESS = 0.75f;

    const int OPEN_SHADE_H = 10;  // px height of the panel-side shading band
    const float OPEN_SHADE_ALPHA = 0.5f; // edge-side tint strength
    const int OPEN_DOT_D = 5;  // px diameter of the centered dot
    const int OPEN_DOT_GAP = 3;  // px from dot to the panel-side edge
    const int OPEN_TICK_D = 4;
    const int OPEN_TICK_ACTIVE_W = 7;  // first tick of the focused app
    const int OPEN_TICK_GAP = 2;
    const int OPEN_TICK_MAX = 3;
    const int OPEN_EMBER_INSET = 14;
    const int OPEN_EMBER_H = 2;
    const int OPEN_MARK_GAP = 3;  // px from ticks to the panel-side edge
    static Gdk.RGBA OPEN_TICK_COLOR  = Theme.rgba("app.indicator", 0.80f);
    static Gdk.RGBA OPEN_EMBER_COLOR = Theme.rgba("app.indicator", 0.45f);
    const int OPEN_SEG_INSET = 11;
    const int OPEN_SEG_H = 2;
    static Gdk.RGBA OPEN_SEG_COLOR   = Theme.rgba("app.indicator", 0.55f);
    static Gdk.RGBA OPEN_GLASS_TOP = Theme.rgba("app.indicator", 0.22f);
    static Gdk.RGBA OPEN_GLASS_BOT = Theme.rgba("app.indicator", 0.08f);
    const int OPEN_GLASS_INSET = 3;  // px gap from the slot edge
    const int OPEN_GLASS_RADIUS = 6;  // px corner rounding (matches .dragging)

    unowned AppEntry e;

    public AppIndicators (AppEntry e) {
        this.e = e;
    }

    // Stacked back copies mark multi-window apps, except where the indicator
    // already says it (pill by design; ticks/segments/split draw the count).
    public static bool stacks_windows () {
        var ai = PanelConfig.active_indicator;
        var oi = PanelConfig.open_indicator;
        return ai != PanelConfig.ActiveIndicator.PILL && ai != PanelConfig.ActiveIndicator.SPLIT
               && oi != PanelConfig.OpenIndicator.TICKS && oi != PanelConfig.OpenIndicator.SEGMENTS;
    }

    // Behind the icon: hover chip, then the active or open background.
    public void draw_back (Gtk.Snapshot s, bool hover) {
        if (hover && PanelConfig.hover_style == PanelConfig.HoverStyle.CHIP)
            LumenCommon.Draw.fill_rounded(s, CHIP_INSET_X, CHIP_INSET_Y, e.get_width() - 2 * CHIP_INSET_X, e.get_height() - 2 * CHIP_INSET_Y, CHIP_RADIUS, HOVER);

        if (e.active) {
            switch (PanelConfig.active_indicator) {
                case PanelConfig.ActiveIndicator.TINT:   draw_tint_tile(s); break;
                case PanelConfig.ActiveIndicator.COLUMN: draw_column(s); break;
                case PanelConfig.ActiveIndicator.GLASS:  sheen(s, circle_rect(), -1, ACTIVE_GLASS_TOP, ACTIVE_GLASS_BOT); break;
                case PanelConfig.ActiveIndicator.CIRCLE: sheen(s, circle_rect(), -1, ACTIVE_CIRCLE_FILL, ACTIVE_CIRCLE_FILL); break;
                default: break;
            }
        } else if (e.has_open_windows()) {
            switch (PanelConfig.open_indicator) {
                case PanelConfig.OpenIndicator.GLASS: draw_glass(s); break;
                case PanelConfig.OpenIndicator.ROUND: sheen(s, circle_rect(), -1, OPEN_GLASS_TOP, OPEN_GLASS_BOT); break;
                default: break;
            }
        }
    }

    // Over the icon.
    public void draw_front (Gtk.Snapshot s) {
        var oi = PanelConfig.open_indicator;
        if (e.active) {
            // Ticks also mark focus, replacing the active fg indicator.
            if (oi == PanelConfig.OpenIndicator.TICKS) {
                draw_ticks(s, true);
                return;
            }
            switch (PanelConfig.active_indicator) {
                case PanelConfig.ActiveIndicator.UNDERLINE: LumenCommon.Draw.fill_rounded(s, 0, edge_y(0, UNDERLINE_H), e.get_width(), UNDERLINE_H, 0, ACCENT); break;
                case PanelConfig.ActiveIndicator.PILL:      draw_pill(s); break;
                case PanelConfig.ActiveIndicator.TINT:      draw_tint_bar(s); break;
                case PanelConfig.ActiveIndicator.CARET:     draw_caret(s); break;
                case PanelConfig.ActiveIndicator.SPLIT:     draw_split(s); break;
                case PanelConfig.ActiveIndicator.SUNSHINE:  draw_sunshine(s); break;
                default: break;  // column/glass/circle: background only
            }
        } else if (e.has_open_windows()) {
            switch (oi) {
                case PanelConfig.OpenIndicator.SHADE:    draw_shade(s); break;
                case PanelConfig.OpenIndicator.DOT:      LumenCommon.Draw.fill_rounded(s, (e.get_width() - OPEN_DOT_D) / 2f, edge_y(OPEN_DOT_GAP, OPEN_DOT_D), OPEN_DOT_D, OPEN_DOT_D, OPEN_DOT_D / 2f, OPEN); break;
                case PanelConfig.OpenIndicator.TICKS:    draw_ticks(s, false); break;
                case PanelConfig.OpenIndicator.EMBER:    LumenCommon.Draw.fill_rounded(s, OPEN_EMBER_INSET, edge_y(0, OPEN_EMBER_H), e.get_width() - 2 * OPEN_EMBER_INSET, OPEN_EMBER_H, OPEN_EMBER_H / 2f, OPEN_EMBER_COLOR); break;
                case PanelConfig.OpenIndicator.SEGMENTS: draw_segments(s); break;
                default: break;
            }
        }
    }

    // Dim-closed: desaturate + fade a pinned app without windows. True ⇒ the
    // caller pops twice (color matrix, opacity) after drawing the icon.
    public bool push_dim (Gtk.Snapshot s) {
        if (PanelConfig.open_indicator != PanelConfig.OpenIndicator.DIM_CLOSED || e.has_open_windows()) return false;
        s.push_opacity(DIM_OPACITY);
        s.push_color_matrix(desat_matrix(), Graphene.Vec4.zero());
        return true;
    }

    // y of a `size`-tall mark `gap` px from the panel-side edge (top or bottom).
    float edge_y (float gap, float size) {
        return PanelConfig.at_top ? gap : e.get_height() - gap - size;
    }

    Graphene.Rect circle_rect () {
        float w = e.get_width(), h = e.get_height();
        float d = float.min(w, h);
        var r = Graphene.Rect();
        r.init((w - d) / 2f, (h - d) / 2f, d, d);
        return r;
    }

    // Vertical two-stop gradient over `area`. `radius` < 0 means "half the
    // area's width" (a circle); 0 skips the clip entirely.
    static void sheen (Gtk.Snapshot s, Graphene.Rect area, float radius, Gdk.RGBA top_color, Gdk.RGBA bot_color) {
        if (radius < 0) radius = area.get_width() / 2f;
        bool clipped = radius > 0;
        if (clipped) {
            var rr = Gsk.RoundedRect();
            rr.init_from_rect(area, radius);
            s.push_rounded_clip(rr);
        }
        var top = Graphene.Point();
        top.init(0, area.get_y());
        var bot = Graphene.Point();
        bot.init(0, area.get_y() + area.get_height());
        Gsk.ColorStop[] stops = { { 0.0f, top_color }, { 1.0f, bot_color } };
        s.append_linear_gradient(area, top, bot, stops);
        if (clipped) s.pop();
    }

    // Rounded clip with only the corners away from the panel edge rounded:
    // the top ones normally, the bottom ones when the panel sits at the top.
    static void push_edge_clip (Gtk.Snapshot s, Graphene.Rect area, float radius) {
        var r = Graphene.Size();
        r.init(radius, radius);
        var z = Graphene.Size();
        z.init(0, 0);
        var rr = Gsk.RoundedRect();
        if (PanelConfig.at_top) rr.init(area, z, z, r, r);
        else                    rr.init(area, r, r, z, z);
        s.push_rounded_clip(rr);
    }

    void draw_pill (Gtk.Snapshot s) {
        float w = PILL_W * AppEntry.ease_out(e.pill_t);
        if (w <= 0) return;
        LumenCommon.Draw.fill_rounded(s, (e.get_width() - w) / 2f, edge_y(PILL_GAP, PILL_H), w, PILL_H, PILL_H / 2f, WHITE);
    }

    void draw_caret (Gtk.Snapshot s) {
        float cx = e.get_width() / 2f;
        float base_y = edge_y(0, 0);
        float tip_y  = PanelConfig.at_top ? CARET_H : e.get_height() - CARET_H;
        var pb = new Gsk.PathBuilder();
        pb.move_to(cx - CARET_W / 2f, base_y);
        pb.line_to(cx, tip_y);
        pb.line_to(cx + CARET_W / 2f, base_y);
        pb.close();
        s.append_fill(pb.to_path(), Gsk.FillRule.WINDING, WHITE);
    }

    void draw_column (Gtk.Snapshot s) {
        float h = e.get_height();
        var area = Graphene.Rect();
        area.init(0, 0, e.get_width(), h);
        var clear = tint_color(); clear.alpha = 0f;
        var glow  = tint_color(); glow.alpha = COLUMN_ALPHA;
        var from = Graphene.Point();
        from.init(0, PanelConfig.at_top ? h : 0);
        var to = Graphene.Point();
        to.init(0, PanelConfig.at_top ? 0 : h);
        Gsk.ColorStop[] stops = { { 0.0f, clear }, { 1.0f, glow } };
        push_edge_clip(s, area, COLUMN_RADIUS);
        s.append_linear_gradient(area, from, to, stops);
        s.pop();
    }

    void draw_split (Gtk.Snapshot s) {
        int n = e.window_ids.size;
        if (n == 0) return;
        int focused = int.max(e.window_ids.index_of(e.focused_id), 0);
        float seg = (e.get_width() - 2 * SPLIT_INSET - (n - 1) * SPLIT_GAP) / (float) n;
        float y = edge_y(0, SPLIT_H);
        for (int i = 0; i < n; i++) {
            var area = Graphene.Rect();
            area.init(SPLIT_INSET + i * (seg + SPLIT_GAP), y, seg, SPLIT_H);
            push_edge_clip(s, area, 2);
            s.append_color(i == focused ? WHITE : SPLIT_DIM, area);
            s.pop();
        }
    }

    void draw_sunshine (Gtk.Snapshot s) {
        float cx = e.get_width() / 2f, cy = e.get_height() / 2f;
        float r_in  = AppEntry.ICON_SIZE / 2f + 2;
        float r_out = float.min(AppEntry.ICON_SIZE / 2f + 10, cy - 1f);   // clamp: panel height
        double step = 2.0 * Math.PI / SUNSHINE_RAYS;
        double half = step * 0.28;   // angular half-width of each ray's base
        var pb = new Gsk.PathBuilder();
        for (int i = 0; i < SUNSHINE_RAYS; i++) {
            double a = i * step;
            pb.move_to(cx + (float) (Math.cos(a - half) * r_in), cy + (float) (Math.sin(a - half) * r_in));
            pb.line_to(cx + (float) (Math.cos(a) * r_out), cy + (float) (Math.sin(a) * r_out));
            pb.line_to(cx + (float) (Math.cos(a + half) * r_in), cy + (float) (Math.sin(a + half) * r_in));
            pb.close();
        }
        s.append_fill(pb.to_path(), Gsk.FillRule.WINDING, ACCENT);
    }

    void draw_tint_tile (Gtk.Snapshot s) {
        var c = tint_color();
        var fill = c;
        fill.alpha = 0.45f;
        var rect = Graphene.Rect();
        rect.init(TINT_INSET_X, TINT_INSET_Y, e.get_width() - 2 * TINT_INSET_X, e.get_height() - 2 * TINT_INSET_Y);
        var rr = Gsk.RoundedRect();
        rr.init_from_rect(rect, TINT_RADIUS);
        s.push_rounded_clip(rr);
        s.append_color(fill, rect);
        s.pop();
        float[] widths = { 1, 1, 1, 1 };
        Gdk.RGBA[] colors = { c, c, c, c };
        s.append_border(rr, widths, colors);
    }

    void draw_tint_bar (Gtk.Snapshot s) {
        var c = tint_color();
        c.red   = (c.red   + 1f) / 2f;
        c.green = (c.green + 1f) / 2f;
        c.blue  = (c.blue  + 1f) / 2f;
        LumenCommon.Draw.fill_rounded(s, (e.get_width() - TINT_BAR_W) / 2f, edge_y(TINT_BAR_GAP, TINT_BAR_H), TINT_BAR_W, TINT_BAR_H, TINT_BAR_H / 2f, c);
    }

    void draw_ticks (Gtk.Snapshot s, bool active) {
        int n = int.min(e.window_ids.size, OPEN_TICK_MAX);
        if (n == 0) return;
        float first = active ? OPEN_TICK_ACTIVE_W : OPEN_TICK_D;
        float x = (e.get_width() - (first + (n - 1) * (OPEN_TICK_D + OPEN_TICK_GAP))) / 2f;
        float y = edge_y(OPEN_MARK_GAP, OPEN_TICK_D);
        for (int i = 0; i < n; i++) {
            float w = i == 0 ? first : OPEN_TICK_D;
            LumenCommon.Draw.fill_rounded(s, x, y, w, OPEN_TICK_D, OPEN_TICK_D / 2f, (active && i == 0) ? WHITE : OPEN_TICK_COLOR);
            x += w + OPEN_TICK_GAP;
        }
    }

    void draw_segments (Gtk.Snapshot s) {
        int n = int.min(e.window_ids.size, OPEN_TICK_MAX);
        if (n == 0) return;
        float seg = (e.get_width() - 2 * OPEN_SEG_INSET - (n - 1) * OPEN_TICK_GAP) / (float) n;
        for (int i = 0; i < n; i++)
            LumenCommon.Draw.fill_rounded(s, OPEN_SEG_INSET + i * (seg + OPEN_TICK_GAP), edge_y(0, OPEN_SEG_H), seg, OPEN_SEG_H, OPEN_SEG_H / 2f, OPEN_SEG_COLOR);
    }

    // Fades from the panel-side edge inward.
    void draw_shade (Gtk.Snapshot s) {
        var bounds = Graphene.Rect();
        bounds.init(0, edge_y(0, OPEN_SHADE_H), e.get_width(), OPEN_SHADE_H);
        var clear = OPEN; clear.alpha = 0f;
        var edge  = OPEN; edge.alpha = OPEN_SHADE_ALPHA;
        if (PanelConfig.at_top) sheen(s, bounds, 0, edge, clear);
        else                    sheen(s, bounds, 0, clear, edge);
    }

    void draw_glass (Gtk.Snapshot s) {
        float inset = OPEN_GLASS_INSET;
        var area = Graphene.Rect();
        area.init(inset, inset, e.get_width() - 2 * inset, e.get_height() - 2 * inset);
        sheen(s, area, OPEN_GLASS_RADIUS, OPEN_GLASS_TOP, OPEN_GLASS_BOT);
    }

    // Saturation then brightness, as one matrix. Gsk applies it to a row
    // vector (out_j = sum_i in_i * m[i][j]), so row i carries input i's weight.
    // Constant, so built once on first use.
    static bool desat_built = false;
    static Graphene.Matrix desat;
    static Graphene.Matrix desat_matrix () {
        if (!desat_built) {
            float sat = DIM_SATURATION, b = DIM_BRIGHTNESS;
            float[] lum = { 0.2126f, 0.7152f, 0.0722f };
            var m = new float[16];
            for (int i = 0; i < 3; i++)
                for (int j = 0; j < 3; j++)
                    m[i * 4 + j] = b * ((i == j ? sat : 0f) + (1f - sat) * lum[i]);
            m[15] = 1f;
            desat.init_from_float(m);
            desat_built = true;
        }
        return desat;
    }

    // The icon's dominant colour, computed once on first draw (it needs the
    // native's renderer); falls back to the underline accent.
    bool tint_done = false;
    Gdk.RGBA tint_val;
    Gdk.RGBA tint_color () {
        if (!tint_done) {
            tint_done = true;
            if (!compute_tint(out tint_val)) tint_val = ACCENT;
        }
        return tint_val;
    }

    // Alpha- and saturation-weighted mean over a tiny render of the icon, so
    // white/grey outlines and transparent margins don't wash the colour out.
    bool compute_tint (out Gdk.RGBA result) {
        result = {};
        var native = e.get_native();
        if (e.icon_paintable == null || native == null) return false;
        var renderer = native.get_renderer();
        if (renderer == null) return false;
        var snap = new Gtk.Snapshot();
        e.icon_paintable.snapshot(snap, TINT_SAMPLE, TINT_SAMPLE);
        var node = snap.free_to_node();
        if (node == null) return false;
        var vp = Graphene.Rect();
        vp.init(0, 0, TINT_SAMPLE, TINT_SAMPLE);
        var tex = renderer.render_texture(node, vp);

        int tw = tex.get_width(), th = tex.get_height();
        var px = new uint8[tw * th * 4];
        tex.download(px, tw * 4);   // premultiplied ARGB32, i.e. B,G,R,A bytes
        double r = 0, g = 0, b = 0, wsum = 0;
        for (int i = 0; i < tw * th * 4; i += 4) {
            double a = px[i + 3] / 255.0;
            if (a < 0.1) continue;
            double pb = px[i] / 255.0 / a, pg = px[i + 1] / 255.0 / a, pr = px[i + 2] / 255.0 / a;
            double mx = double.max(pr, double.max(pg, pb));
            double mn = double.min(pr, double.min(pg, pb));
            double sat = mx > 0 ? (mx - mn) / mx : 0;
            double wt = a * (0.1 + sat);
            r += pr * wt; g += pg * wt; b += pb * wt; wsum += wt;
        }
        if (wsum <= 0) return false;
        result = LumenCommon.Draw.rgba((float) double.min(r / wsum, 1), (float) double.min(g / wsum, 1), (float) double.min(b / wsum, 1), 1f);
        return true;
    }
}
