// MAINTENANCE_PLAN item 3/7: identical serial-less monitors must not share an ID.
int main() {
    var ids = new GenericArray<string>();
    var conns = new GenericArray<string>();
    foreach (var c in new string[] { "DP-1", "DP-2", "eDP-1" }) {
        ids.add(DisplayProfileStore.identity_for(c == "eDP-1" ? "BOE" : "Dell", "P2419H", "", "", c));
        conns.add(c);
    }
    DisplayProfileStore.disambiguate(ids, conns);
    assert(ids.get(0) == "edid:Dell:P2419H:@DP-1");
    assert(ids.get(1) == "edid:Dell:P2419H:@DP-2");
    assert(ids.get(2) == "edid:BOE:P2419H:");   // lone monitor keeps its saved ID

    assert(DisplayProfileStore.logical(2560, 1.5) == 1706);
    assert(DisplayProfileStore.logical(3840, 2.0) == 1920);
    assert(DisplayProfileStore.logical(1920, 0) == 1920);   // disabled head: scale unknown

    assert(DisplayProfileStore.default_scale(1920, 1080, 527, 296) == 1.0);    // Dell P2422H, 92 PPI
    assert(DisplayProfileStore.default_scale(2560, 1440, 597, 336) == 1.0);    // 27" 1440p, 109 PPI
    assert(DisplayProfileStore.default_scale(1920, 1200, 302, 189) == 1.25);   // 14" laptop, 161 PPI
    assert(DisplayProfileStore.default_scale(1200, 1920, 189, 302) == 1.25);   // same, rotated
    assert(DisplayProfileStore.default_scale(3840, 2160, 597, 336) == 1.25);   // 27" 4K, 163 PPI
    assert(DisplayProfileStore.default_scale(2880, 1800, 302, 189) == 2.0);    // 14" 2880×1800, 242 PPI
    assert(DisplayProfileStore.default_scale(1920, 1080, 0, 0) == 1.0);        // no physical size
    assert(DisplayProfileStore.default_scale(1920, 1080, 16, 9) == 1.0);       // aspect ratio only

    string[] docked = { "eDP-1", "DP-1" };
    var p = DisplayProfileStore.pick_fallback(docked, false);
    assert(p[0] && !p[1]);                       // lid open: the panel
    p = DisplayProfileStore.pick_fallback(docked, true);
    assert(!p[0] && p[1]);                       // lid closed: the external
    p = DisplayProfileStore.pick_fallback({ "eDP-1" }, true);
    assert(p[0]);                                // lone panel even with the lid shut
    p = DisplayProfileStore.pick_fallback({ "DP-1", "HDMI-A-1" }, false);
    assert(p[0] && p[1]);                        // desktop: every head
    return 0;
}
