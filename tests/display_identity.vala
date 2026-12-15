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
