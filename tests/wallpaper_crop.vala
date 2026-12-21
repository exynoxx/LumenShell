// LumenCommon.WallpaperView.source: the crop rule the background, settings and lock screen share.
void check(LumenCommon.WallpaperView v, double iw, double ih, double w, double h,
           double ex, double ey, double evw, double evh) {
    double x, y, vw, vh;
    v.source(iw, ih, w, h, out x, out y, out vw, out vh);
    assert((x - ex).abs() < 1e-6 && (y - ey).abs() < 1e-6);
    assert((vw - evw).abs() < 1e-6 && (vh - evh).abs() < 1e-6);
}

int main() {
    var v = new LumenCommon.WallpaperView("/nonexistent");
    assert(v.mode == "cover" && v.fx == 0.5 && v.zoom == 1);   // missing file: defaults

    // 1920×1280 (3:2) on 1920×1080: full width, 1080 of 1280 rows.
    check(v, 1920, 1280, 1920, 1080, 0, 100, 1920, 1080);      // centred
    v.fy = 0;
    check(v, 1920, 1280, 1920, 1080, 0, 0, 1920, 1080);        // top edge
    v.fy = 1;
    check(v, 1920, 1280, 1920, 1080, 0, 200, 1920, 1080);      // bottom edge
    v.fx = 0;                                                  // no horizontal slack: fx is moot
    check(v, 1920, 1280, 1920, 1080, 0, 200, 1920, 1080);

    v.fx = 0.5; v.fy = 0.5; v.zoom = 2;                        // zoom halves the view, still centred
    check(v, 1920, 1280, 1920, 1080, 480, 370, 960, 540);

    v.zoom = 1;                                                // picture smaller than the output: scaled up
    check(v, 960, 640, 1920, 1080, 0, 50, 960, 540);
    check(v, 960, 640, 2560, 1440, 0, 50, 960, 540);           // same shape, other size: same view

    v.mode = "contain"; v.fx = 0; v.zoom = 3;                  // focus and zoom ignored; bars left and right
    double cw = 1920.0 * 1280 / 1080;                          // view wider than the picture
    check(v, 1920, 1280, 1920, 1080, (1920 - cw) / 2, 0, cw, 1280);
    v.mode = "stretch";
    check(v, 1920, 1280, 1920, 1080, 0, 0, 1920, 1280);        // whole picture
    return 0;
}
