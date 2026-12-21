public class LockBackdrop : Gtk.Widget {

    private Gdk.Texture? blurred;   // null (no usable wallpaper): just the scrim
    // Same crop as lumen-background, so the blur sits over what the desktop showed.
    private LumenCommon.WallpaperView view = new LumenCommon.WallpaperView(LumenCommon.Paths.wallpaper_ini());

    public LockBackdrop(Gdk.Texture? blurred) {
        this.blurred = blurred;
        add_css_class("lockscreen-backdrop");
        hexpand = true;
        vexpand = true;
    }

    public override void snapshot(Gtk.Snapshot s) {
        float w = get_width(), h = get_height();
        // The texture is already blurred (BlurredWallpaper); paint it as-is.
        if (blurred != null) view.draw(s, blurred, w, h);
        s.append_color(Theme.scrim, Graphene.Rect().init(0, 0, w, h));
    }
}
