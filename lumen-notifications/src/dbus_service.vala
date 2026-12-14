[DBus(name = "org.freedesktop.Notifications")]
public class NotificationsService : Object {

    private NotificationManager manager;

    public NotificationsService(NotificationManager manager) {
        this.manager = manager;
    }

    public signal void notification_closed(uint32 id, uint32 reason);
    public signal void action_invoked(uint32 id, string action_key);

    [DBus (name = "Notify")]
    public uint32 notify_(string app_name, uint32 replaces_id, string app_icon,
                          string summary, string body, string[] actions,
                          HashTable<string, Variant> hints,
                          int32 expire_timeout) throws DBusError, IOError {
        string image_path = "";
        var ip = hints.lookup("image-path");
        if (ip != null && ip.is_of_type(VariantType.STRING)) {
            image_path = ip.get_string();
        } else {
            var ip2 = hints.lookup("image_path");
            if (ip2 != null && ip2.is_of_type(VariantType.STRING)) {
                image_path = ip2.get_string();
            }
        }

        var urgency = hints.lookup("urgency");
        bool critical = urgency != null && urgency.is_of_type(VariantType.BYTE)
                        && urgency.get_byte() == 2;

        return manager.submit(replaces_id, app_name, app_icon, summary, body,
                              actions, image_path, critical, expire_timeout);
    }

    public void close_notification(uint32 id) throws DBusError, IOError {
        manager.close(id, REASON_CLOSED);
    }

    public string[] get_capabilities() throws DBusError, IOError {
        return { "body", "body-markup", "actions", "icon-static" };
    }

    public void get_server_information(out string name, out string vendor,
                                       out string version,
                                       out string spec_version)
        throws DBusError, IOError {
        name = "lumen-notifications";
        vendor = "LumenShell";
        version = "0.1";
        spec_version = "1.2";
    }
}

// Lives on the same connection as org.freedesktop.Notifications, at
// /org/lumenshell/Notifications. Vala never emits PropertiesChanged for a
// server-side property; NotifApp does it on notify.
[DBus(name = "org.lumenshell.Notifications1")]
public class LumenNotificationsService : Object {
    public bool do_not_disturb { get; set; default = false; }
}
