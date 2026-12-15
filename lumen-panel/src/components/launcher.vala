public class LauncherButton : Gtk.Button {

    public static int ICON_SIZE;

    public static void init_sizes () {
        ICON_SIZE = PanelConfig.px(40);
    }

    public LauncherButton () {
        add_css_class("launcher-button");
        set_size_request(AppEntry.SLOT_WIDTH, AppEntry.SLOT_HEIGHT);
        // Edge-anchored like AppBar so it doesn't drift when the tray grows the row.
        valign = PanelConfig.at_top ? Gtk.Align.START : Gtk.Align.END;
        tooltip_text = "Apps";

        var image = new Gtk.Image() {
            pixel_size = ICON_SIZE,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
        };
        image.set_from_resource("/dev/lumen/panel/icons/app.svg");
        set_child(image);

        clicked.connect(() => PeekIpc.app_drawer());
    }
}
