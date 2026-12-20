public class PagedGrid : Gtk.Box {

    public int page_count { get; private set; }

    public signal void page_changed(int page);

    private Adw.Carousel carousel;
    private int active_page = 0;
    private int last_x = -1; private int last_y = -1; private int last_w = -1; private int last_h = -1;

    public PagedGrid(AppEntry[] apps) {
        Object(orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        hexpand = true;
        vexpand = true;
        // Off-screen pages must never bleed past the viewport mid-slide.
        overflow = Gtk.Overflow.HIDDEN;

        carousel = new Adw.Carousel() {
            hexpand = true,
            vexpand = true,
        };
        // Also fires for our own scroll_to(); filtered via active_page.
        carousel.page_changed.connect(on_carousel_page_changed);

        int per_page = LumenDrawer.DrawerConfig.per_page;
        page_count = (apps.length + per_page - 1) / per_page;
        if (page_count < 1) page_count = 1;
        for (int p = 0; p < page_count; p++) carousel.append(build_page(apps, p));

        append(carousel);
    }

    // Tell fly-peek where the cells are (surface-local) so it can slice them.
    // From snapshot, not size_allocate: Gtk.Box allocates through its layout
    // manager, so a size_allocate override never runs. Sent only on change, and
    // from an idle because blocking IPC has no place inside a frame.
    public override void snapshot(Gtk.Snapshot s) {
        base.snapshot(s);
        var root = get_root() as Gtk.Widget;
        Graphene.Rect b = Graphene.Rect();
        if (root == null || !compute_bounds(root, out b)) return;
        var pg = carousel.get_nth_page(0);
        int mx = pg.margin_start, my = pg.margin_top;
        int x = (int) b.origin.x + mx, y = (int) b.origin.y + my, w = (int) b.size.width - 2 * mx, h = (int) b.size.height - 2 * my;
        if (x == last_x && y == last_y && w == last_w && h == last_h) return;
        last_x = x; last_y = y; last_w = w; last_h = h;
        // cols/rows are fixed after DrawerConfig.load(), so the rect alone decides.
        // One drawer per monitor: fly-peek keys grids by output name. Ask layer-shell
        // for the pinned monitor: get_monitor_at_surface() answers the first monitor
        // until the surface has entered one, so every drawer claimed the same output.
        var mon = GtkLayerShell.get_monitor((Gtk.Window) root) ?? get_display().get_monitor_at_surface(get_native().get_surface());
        var conn = mon != null ? (mon.get_connector() ?? "") : "";
        var data = "{\"x\":%d,\"y\":%d,\"w\":%d,\"h\":%d,\"cols\":%d,\"rows\":%d,\"output\":\"%s\"}".printf(
            x, y, w, h, LumenDrawer.DrawerConfig.cols, LumenDrawer.DrawerConfig.rows, conn);
        Idle.add(() => { LumenCommon.WayfireIpc.send_method("lumen-peek/grid", data); return Source.REMOVE; });
    }

    public void set_layout(int icon, int margin_y) {
        for (uint i = 0; i < carousel.n_pages; i++) {
            var pg = carousel.get_nth_page(i);
            pg.margin_top = pg.margin_bottom = margin_y;
            for (var t = pg.get_first_child().get_first_child(); t != null; t = t.get_next_sibling()) ((AppTile) t).icon_size = icon;
        }
    }

    private void on_carousel_page_changed(uint index) {
        if ((int) index == active_page) return;
        active_page = (int) index;
        page_changed(active_page);
    }

    public void reset_to_first_page() {
        scroll_to_page(0, false);
    }

    public void next_page() {
        scroll_to_page(active_page + 1, true);
    }

    public void prev_page() {
        scroll_to_page(active_page - 1, true);
    }

    public void goto_page(int page) {
        scroll_to_page(page, true);
    }

    private void scroll_to_page(int page, bool animate) {
        if (page < 0 || page >= page_count || page == active_page) return;
        // Announce up front so the dots track the keypress, not the animation end.
        active_page = page;
        page_changed(page);
        carousel.scroll_to(carousel.get_nth_page(page), animate);
    }

    private Gtk.Widget build_page(AppEntry[] apps, int page_index) {
        var grid = new Gtk.Grid() {
            halign             = Gtk.Align.FILL,
            valign             = Gtk.Align.FILL,
            hexpand            = true,
            vexpand            = true,
            column_homogeneous = true,
            row_homogeneous    = true,
            row_spacing        = 16,
        };
        grid.add_css_class("page");

        int per_page = LumenDrawer.DrawerConfig.per_page;
        int cols     = LumenDrawer.DrawerConfig.cols;

        int start = page_index * per_page;
        for (int i = 0; i < per_page; i++) {
            int idx = start + i;
            if (idx >= apps.length) break;

            var tile = new AppTile();
            tile.bind(apps[idx]);
            grid.attach(tile, i % cols, i / cols, 1, 1);
        }

        var page = new Gtk.Box(Gtk.Orientation.VERTICAL, 0) {
            hexpand       = true,
            vexpand       = true,
            halign        = Gtk.Align.FILL,
            valign        = Gtk.Align.FILL,
            margin_start  = LumenDrawer.DrawerConfig.margin_x,
            margin_end    = LumenDrawer.DrawerConfig.margin_x,
            margin_top    = LumenDrawer.DrawerConfig.margin_y,
            margin_bottom = LumenDrawer.DrawerConfig.margin_y,
        };
        page.append(grid);
        return page;
    }
}
