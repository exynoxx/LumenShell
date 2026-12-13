public class LockBackdrop : Gtk.Widget {

    private Gtk.Picture pic;

    public LockBackdrop(Gdk.Texture? blurred) {
        layout_manager = new Gtk.BinLayout();
        add_css_class("lockscreen-backdrop");

        pic = new Gtk.Picture() {
            content_fit = Gtk.ContentFit.COVER,
            hexpand = true,
            vexpand = true,
        };
        pic.set_paintable(blurred);   // null (no usable wallpaper): just the scrim
        pic.set_parent(this);
    }

    ~LockBackdrop() {
        if (pic != null) pic.unparent();
    }

    public override void snapshot(Gtk.Snapshot s) {
        int w = get_width();
        int h = get_height();

        Graphene.Rect bounds = {};
        bounds.init(0, 0, (float) w, (float) h);

        // The texture is already blurred (BlurredWallpaper); paint it as-is.
        snapshot_child(pic, s);

        s.append_color(Theme.scrim, bounds);
    }
}
