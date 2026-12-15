// xdg-desktop-portal-wlr chooser. stdout is the contract: "Monitor: <connector>\n"
// and exit 0 to share; nothing and exit 1 to decline.
public static int main(string[] args) {
    Gtk.init();
    if (!GtkLayerShell.is_supported()) {
        stderr.printf("lumen-screenpicker: gtk4-layer-shell is not supported by this compositor\n");
        return 1;
    }

    var picker = new Picker();
    if (picker.empty) {
        stderr.printf("lumen-screenpicker: no monitor with a connector name\n");
        return 1;
    }

    string? choice = null;
    var loop = new MainLoop();
    picker.done.connect((c) => { choice = c; loop.quit(); });
    picker.present();
    loop.run();

    if (choice == null) return 1;
    stdout.printf("Monitor: %s\n", choice);
    stdout.flush();
    return 0;
}
