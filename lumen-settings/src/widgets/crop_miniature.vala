namespace LumenSettings {

    // Without `picker`: the screen as lumen-background draws it. With it: the
    // whole picture plus a screen-shaped outline you drag to set focus-x/y.
    public class CropMiniature : Gtk.Widget {
        public Gdk.Texture? tex;
        public LumenCommon.WallpaperView view;
        public float screen_ratio;
        public signal void moved();
        bool picker;
        double drag_x;
        double drag_y;

        public CropMiniature(LumenCommon.WallpaperView view, float screen_ratio, bool picker) {
            this.view = view;
            this.screen_ratio = screen_ratio;
            this.picker = picker;
            hexpand = true;
            overflow = Gtk.Overflow.HIDDEN;
            if (!picker) return;
            cursor = new Gdk.Cursor.from_name("move", null);
            var drag = new Gtk.GestureDrag();
            drag.drag_begin.connect(() => { drag_x = view.fx; drag_y = view.fy; });
            drag.drag_update.connect((ox, oy) => {
                double x, y, vw, vh;
                outline(out x, out y, out vw, out vh);
                // A pinned axis (no slack) keeps its value.
                if (get_width() - vw > 0.5) view.fx = (drag_x + ox / (get_width() - vw)).clamp(0, 1);
                if (get_height() - vh > 0.5) view.fy = (drag_y + oy / (get_height() - vh)).clamp(0, 1);
                queue_draw();
                moved();
            });
            add_controller(drag);
        }

        // The output's view of the picture, in this widget's (picture-shaped) coordinates.
        void outline(out double x, out double y, out double vw, out double vh) {
            view.source(get_width(), get_height(), 1000 * screen_ratio, 1000, out x, out y, out vw, out vh);
        }

        public override void snapshot(Gtk.Snapshot s) {
            if (tex == null) return;
            float w = get_width(), h = get_height();
            if (!picker) { view.draw(s, tex, w, h); return; }
            s.append_texture(tex, Graphene.Rect().init(0, 0, w, h));
            double x, y, vw, vh;
            outline(out x, out y, out vw, out vh);
            var r = Gsk.RoundedRect().init_from_rect(Graphene.Rect().init((float) x, (float) y, (float) vw, (float) vh), 0);
            Gdk.RGBA black = { 0, 0, 0, 0.6f }, white = { 1, 1, 1, 1 };
            s.append_border(r, { 3, 3, 3, 3 }, { black, black, black, black });   // seen on white pictures too
            s.append_border(r, { 2, 2, 2, 2 }, { white, white, white, white });
        }
    }
}
