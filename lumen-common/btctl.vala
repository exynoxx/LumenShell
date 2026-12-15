using GLib;

public class BtDevice : GLib.Object {
    public string mac;        // AA:BB:CC:DD:EE:FF
    public string name;       // friendly name (falls back to mac)
    public string dev_icon;   // bluez "Icon" property — audio-card, input-mouse, phone, …
    public bool   paired;
    public bool   connected;
    public int    battery = -1;   // percent; -1 when the device doesn't report it

    public BtDevice(string mac, string name, string dev_icon, bool paired, bool connected) {
        this.mac       = mac;
        this.name      = name;
        this.dev_icon  = dev_icon;
        this.paired    = paired;
        this.connected = connected;
    }
}

public class BtDeviceDetails : GLib.Object {
    public string mac          = "";
    public string name         = "";
    public string dev_icon     = "";
    public bool   paired       = false;
    public bool   bonded       = false;
    public bool   connected    = false;
    public int    battery      = -1;   // -1 when absent
}

// BlueZ over DBus: reads via ObjectManager, writes via Adapter1/Device1 calls.
public class BtctlClient : GLib.Object {

    public signal void changed();

    const string BLUEZ         = "org.bluez";
    const string OBJMGR_IFACE  = "org.freedesktop.DBus.ObjectManager";
    const string PROPS_IFACE   = "org.freedesktop.DBus.Properties";
    const string ADAPTER_IFACE = "org.bluez.Adapter1";
    const string DEVICE_IFACE  = "org.bluez.Device1";
    const string BATTERY_IFACE = "org.bluez.Battery1";

    DBusProxy? objmgr = null;

    public BtctlClient() {
        try {
            objmgr = new DBusProxy.for_bus_sync(
                BusType.SYSTEM, DBusProxyFlags.DO_NOT_LOAD_PROPERTIES, null,
                BLUEZ, "/", OBJMGR_IFACE, null);
        } catch (Error e) {
            warning("btctl: cannot reach BlueZ ObjectManager: %s", e.message);
            return;
        }

        objmgr.g_signal.connect((sender, signal_name, parameters) => {
            if (signal_name == "InterfacesAdded" || signal_name == "InterfacesRemoved")
                changed();
        });

        var conn = objmgr.get_connection();
        foreach (var iface in new string[]{ ADAPTER_IFACE, DEVICE_IFACE, BATTERY_IFACE }) {
            conn.signal_subscribe(BLUEZ, PROPS_IFACE, "PropertiesChanged", null, iface,
                                  DBusSignalFlags.NONE,
                                  (c, s, path, i, sig, parameters) => {
                if (!only_noise(parameters)) changed();
            });
        }
    }

    // Keys nothing displays; a nearby device's RSSI ticks would otherwise
    // trigger a full GetManagedObjects pass every few seconds during a scan.
    const string[] NOISE_KEYS = { "RSSI", "ManufacturerData", "ServiceData", "TxPower" };

    // PropertiesChanged is (s interface, a{sv} changed, as invalidated).
    static bool only_noise(Variant parameters) {
        var changed_props = parameters.get_child_value(1);
        for (size_t i = 0; i < changed_props.n_children(); i++) {
            var key = changed_props.get_child_value(i).get_child_value(0).get_string();
            if (!(key in NOISE_KEYS)) return false;
        }
        var invalidated = parameters.get_child_value(2);
        for (size_t i = 0; i < invalidated.n_children(); i++) {
            if (!(invalidated.get_child_value(i).get_string() in NOISE_KEYS)) return false;
        }
        return true;
    }

    // ---- reads (DBus) -------------------------------------------------------

    // path -> interface -> properties, for every object BlueZ exposes.
    Variant? managed_objects() {
        if (objmgr == null) return null;
        try {
            var reply = objmgr.call_sync("GetManagedObjects", null,
                                         DBusCallFlags.NONE, 3000, null);
            return reply.get_child_value(0);
        } catch (Error e) {
            return null;
        }
    }

    static string str_prop(Variant props, string key) {
        var v = props.lookup_value(key, VariantType.STRING);
        return v == null ? "" : v.get_string();
    }

    static bool bool_prop(Variant props, string key) {
        var v = props.lookup_value(key, VariantType.BOOLEAN);
        return v != null && v.get_boolean();
    }

    // `ifaces` is one object's a{sa{sv}}; null when it isn't a device.
    static BtDeviceDetails? parse_device(Variant ifaces) {
        var props = ifaces.lookup_value(DEVICE_IFACE, VariantType.VARDICT);
        if (props == null) return null;

        var d = new BtDeviceDetails();
        d.mac          = str_prop(props, "Address");
        d.name         = str_prop(props, "Name");
        d.dev_icon     = str_prop(props, "Icon");
        d.paired       = bool_prop(props, "Paired");
        d.bonded       = bool_prop(props, "Bonded");
        d.connected    = bool_prop(props, "Connected");

        // Battery level lives on a sibling interface of the same object.
        var batt = ifaces.lookup_value(BATTERY_IFACE, VariantType.VARDICT);
        if (batt != null) {
            var pct = batt.lookup_value("Percentage", VariantType.BYTE);
            if (pct != null) d.battery = pct.get_byte();
        }

        if (d.name == "") d.name = d.mac;
        return d;
    }

    // One GetManagedObjects pass for both the adapter's power and the device list.
    public BtDevice[] fetch_state(out bool powered) {
        powered = false;
        BtDevice[] result = {};
        var objects = managed_objects();
        if (objects == null) return result;

        bool seen_adapter = false;
        for (size_t i = 0; i < objects.n_children(); i++) {
            var ifaces = objects.get_child_value(i).get_child_value(1);
            var adapter = ifaces.lookup_value(ADAPTER_IFACE, VariantType.VARDICT);
            if (adapter != null && !seen_adapter) {
                seen_adapter = true;
                powered = bool_prop(adapter, "Powered");
            }
            var d = parse_device(ifaces);
            if (d == null) continue;
            var dev = new BtDevice(d.mac, d.name, d.dev_icon, d.paired, d.connected);
            dev.battery = d.battery;
            result += dev;
        }
        return result;
    }

    public BtDeviceDetails device_details(string mac) {
        var objects = managed_objects();
        if (objects != null) {
            for (size_t i = 0; i < objects.n_children(); i++) {
                var d = parse_device(objects.get_child_value(i).get_child_value(1));
                if (d != null && d.mac.up() == mac.up()) return d;
            }
        }

        var missing = new BtDeviceDetails();
        missing.mac  = mac;
        missing.name = mac;
        return missing;
    }

    // ---- writes (DBus; blocking, so worker threads only) -------------------

    // Object path of the first adapter (mac == null) or of the device with that address.
    string? object_path(string? mac) {
        var objects = managed_objects();
        if (objects == null) return null;
        for (size_t i = 0; i < objects.n_children(); i++) {
            var entry  = objects.get_child_value(i);
            var ifaces = entry.get_child_value(1);
            var d      = parse_device(ifaces);
            if (mac == null ? ifaces.lookup_value(ADAPTER_IFACE, VariantType.VARDICT) != null : d != null && d.mac.up() == mac.up())
                return entry.get_child_value(0).get_string();
        }
        return null;
    }

    bool call(string? path, string iface, string method, Variant? args = null, int timeout = 30000) {
        if (path == null) return false;
        try {
            objmgr.get_connection().call_sync(BLUEZ, path, iface, method, args, null, DBusCallFlags.NONE, timeout, null);
            return true;
        } catch (Error e) {
            warning("btctl: %s.%s on %s: %s", iface, method, path, e.message);
            return false;
        }
    }

    bool set_bool(string? path, string iface, string prop, bool val) {
        return call(path, PROPS_IFACE, "Set", new Variant("(ssv)", iface, prop, new Variant.boolean(val)));
    }

    public void scan(uint secs) {
        var adapter = object_path(null);
        if (!call(adapter, ADAPTER_IFACE, "StartDiscovery")) return;
        Thread.usleep((ulong) secs * 1000000);
        call(adapter, ADAPTER_IFACE, "StopDiscovery");
    }

    // Off is an rfkill soft-block (as GNOME does): systemd-rfkill persists it
    // across reboots and BlueZ AutoEnable can't power past it, which a plain
    // Powered=false loses at boot. On unblocks first, or Powered=true fails.
    public void set_powered(bool on) {
        LumenCommon.Proc.run_capture(new string[] { "rfkill", on ? "unblock" : "block", "bluetooth" });
        if (on) set_bool(object_path(null), ADAPTER_IFACE, "Powered", true);
    }

    public new void connect(string mac) {
        call(object_path(mac), DEVICE_IFACE, "Connect");
    }

    public new void disconnect(string mac) {
        call(object_path(mac), DEVICE_IFACE, "Disconnect");
    }

    // BlueZ routes a Pair's prompts to the caller's own agent, so one registered
    // just for this call answers them without becoming the system default agent.
    public void pair(string mac) {
        var path = object_path(mac);
        if (path == null) return;
        var conn = objmgr.get_connection();
        uint id;
        try {
            id = conn.register_object(AGENT_PATH, new BtAgent());
        } catch (Error e) {
            warning("btctl: cannot export pairing agent: %s", e.message);
            return;
        }
        if (call("/org/bluez", "org.bluez.AgentManager1", "RegisterAgent", new Variant("(os)", AGENT_PATH, "NoInputNoOutput"))) {
            if (call(path, DEVICE_IFACE, "Pair", null, 60000) && set_bool(path, DEVICE_IFACE, "Trusted", true))
                call(path, DEVICE_IFACE, "Connect");
            call("/org/bluez", "org.bluez.AgentManager1", "UnregisterAgent", new Variant("(o)", AGENT_PATH));
        }
        conn.unregister_object(id);
    }

    public void remove(string mac) {
        var path = object_path(mac);
        if (path != null) call(Path.get_dirname(path), ADAPTER_IFACE, "RemoveDevice", new Variant("(o)", path));
    }

    const string AGENT_PATH = "/org/lumenshell/BtAgent";
}

[DBus (name = "org.bluez.Error")]
public errordomain BluezError { REJECTED }

// Pairing prompts for a Pair the user started from our UI: yes/no prompts are
// accepted, typed PIN/passkey entry is rejected (not supported). BlueZ calls
// these on the main loop while the worker thread blocks in Pair.
[DBus (name = "org.bluez.Agent1")]
public class BtAgent : GLib.Object {
    public void release() throws GLib.Error {}
    public void cancel() throws GLib.Error {}
    public string request_pin_code(ObjectPath device) throws GLib.Error { throw new BluezError.REJECTED("PIN entry not supported"); }
    public uint32 request_passkey(ObjectPath device) throws GLib.Error { throw new BluezError.REJECTED("Passkey entry not supported"); }
    public void request_confirmation(ObjectPath device, uint32 passkey) throws GLib.Error {}
    public void request_authorization(ObjectPath device) throws GLib.Error {}
    public void authorize_service(ObjectPath device, string uuid) throws GLib.Error {}
}
