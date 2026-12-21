// wallpaper.ini [wallpaper] and the one crop rule shared by lumen-background,
// the settings preview/miniature and the lock screen, so all three agree.
namespace LumenCommon {
    public class WallpaperView {
        public string image = "";
        public string mode = "cover";   // cover | contain | stretch
        public double fx = 0.5;         // 0..1: share of the horizontal slack left of the view
        public double fy = 0.5;
        public double zoom = 1;         // >= 1, cover only

        // Missing or bad keys keep their defaults.
        public WallpaperView(string path) {
            var kf = new KeyFile();
            try {
                kf.load_from_file(path, KeyFileFlags.NONE);
                image = kf.get_string("wallpaper", "image");
            } catch (Error e) {}
            try {
                var m = kf.get_string("wallpaper", "fill-mode");
                if (m == "contain" || m == "stretch") mode = m;
            } catch (Error e) {}
            fx = num(kf, "focus-x", 0.5).clamp(0, 1);
            fy = num(kf, "focus-y", 0.5).clamp(0, 1);
            zoom = double.max(num(kf, "zoom", 1), 1);
        }

        static double num(KeyFile kf, string key, double dflt) {
            try { return kf.get_double("wallpaper", key); } catch (Error e) { return dflt; }
        }

        // The part of an iw×ih picture a w×h output shows, in picture pixels.
        // Contain reaches past the picture (the bars); stretch is the whole picture.
        public void source(double iw, double ih, double w, double h,
                           out double x, out double y, out double vw, out double vh) {
            if (mode == "stretch") { x = 0; y = 0; vw = iw; vh = ih; return; }
            var s = mode == "contain" ? double.min(w / iw, h / ih) : double.max(w / iw, h / ih) * zoom;
            vw = w / s;
            vh = h / s;
            x = (mode == "contain" ? 0.5 : fx) * (iw - vw);
            y = (mode == "contain" ? 0.5 : fy) * (ih - vh);
        }

        public void draw(Gtk.Snapshot s, Gdk.Texture tex, float w, float h) {
            double x, y, vw, vh;
            source(tex.width, tex.height, w, h, out x, out y, out vw, out vh);
            var sx = w / vw;
            var sy = h / vh;
            var out_rect = Graphene.Rect().init(0, 0, w, h);
            s.append_color({ 0, 0, 0, 1 }, out_rect);   // contain's bars
            s.push_clip(out_rect);
            s.append_scaled_texture(tex, Gsk.ScalingFilter.TRILINEAR, Graphene.Rect().init(
                (float) (-x * sx), (float) (-y * sy), (float) (tex.width * sx), (float) (tex.height * sy)));
            s.pop();
        }
    }
}
