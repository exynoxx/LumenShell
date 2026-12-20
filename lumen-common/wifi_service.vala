using GLib;

public enum WifiConnectResult {
    SUCCESS,
    BAD_PASSWORD,
    FAILED
}

public class WifiNet : GLib.Object {
    public string ssid;
    public int    signal;
    public string security;   // "" = open
    public bool   is_saved;   // a NetworkManager profile already exists for this SSID

    public WifiNet(string ssid, int signal, string security, bool is_saved) {
        this.ssid     = ssid;
        this.signal   = signal;
        this.security = security;
        this.is_saved = is_saved;
    }

    public bool is_secured() {
        return security != "";
    }

    // 0 (none) .. 4 (excellent). Lists compare and sort by this, so a percent
    // of jitter doesn't rebuild rows mid-click.
    public int level() {
        return signal >= 80 ? 4 : signal >= 55 ? 3 : signal >= 35 ? 2 : signal >= 15 ? 1 : 0;
    }
}

public class NetDetails : GLib.Object {
    public string   ip4      = "";
    public string   gateway  = "";
    public string[] dns      = {};
    public string   mac      = "";
    public string   security = "";
    public string   band     = "";
    public string   password = "";
}

// libnm client on the main loop. NM.Client mirrors NetworkManager's state, so
// sync() only reads memory; every write is an async D-Bus call.
public class WifiService : GLib.Object {

    public signal void state_changed();

    public signal void connect_result(string ssid, WifiConnectResult result);

    public signal void details_ready(NetDetails wifi, NetDetails eth);

    public string    connected_ssid     { get; private set; default = ""; }
    public string    connecting_ssid    { get; private set; default = ""; }
    public WifiNet[] nets               = {};
    public bool      scanning           { get; private set; default = false; }
    public bool      enabled            { get; private set; default = true; }
    public bool      ethernet_connected { get; private set; default = false; }
    public string    ethernet_device    { get; private set; default = ""; }

    public bool connected { get { return connected_ssid != ""; } }

    private const uint SYNC_DELAY_MS       = 100;
    private const uint SCAN_TIMEOUT_SEC    = 10;
    private const uint CONNECT_TIMEOUT_SEC = 90;   // nmcli's default

    private NM.Client? client     = null;   // null until connected to NetworkManager
    private uint       sync_timer = 0;
    private string     shown      = "";     // last published state
    // Radio writes in flight: sync() publishes the requested state, not the
    // client's not-yet-updated one, so the switch doesn't bounce.
    private uint       radio_writes = 0;
    private bool       radio_want   = true;

    // Radio state persists without us: NetworkManager keeps WirelessEnabled
    // in its own state file.
    public WifiService() {
        init.begin();
    }

    private async void init() {
        try {
            client = yield new NM.Client.async(null);
        } catch (GLib.Error e) {
            warning("NetworkManager unavailable: %s", e.message);
            enabled = false;
            state_changed();
            return;
        }
        client.notify.connect(() => queue_sync());
        client.device_added.connect(watch_device);
        foreach (var d in client.get_devices()) watch_device(d);
        sync();
    }

    private void watch_device(NM.Device d) {
        d.state_changed.connect(() => queue_sync());
        if (d is NM.DeviceWifi) {
            d.notify["access-points"].connect(() => queue_sync());
            d.notify["last-scan"].connect(() => queue_sync());
        }
        queue_sync();
    }

    // NetworkManager changes arrive in bursts.
    private void queue_sync() {
        if (sync_timer != 0) return;
        sync_timer = GLib.Timeout.add(SYNC_DELAY_MS, () => {
            sync_timer = 0;
            sync();
            return Source.REMOVE;
        });
    }

    private void sync() {
        if (client == null) return;

        var wifi = find_device(NM.DeviceType.WIFI) as NM.DeviceWifi;
        var eth  = find_device(NM.DeviceType.ETHERNET);

        enabled            = radio_writes > 0 ? radio_want : client.wireless_enabled;
        connected_ssid     = is_up(wifi) ? active_ssid(wifi) : "";
        nets               = enabled && wifi != null ? read_nets(wifi) : new WifiNet[0];
        ethernet_connected = is_up(eth);
        ethernet_device    = eth != null ? eth.get_iface() : "";

        var key = new StringBuilder();
        key.append_printf("%s|%s|%s|%s", enabled.to_string(), connected_ssid, ethernet_connected.to_string(), ethernet_device);
        foreach (var n in nets) key.append_printf("|%s\t%d\t%s\t%s", n.ssid, n.level(), n.security, n.is_saved.to_string());
        if (key.str == shown) return;
        shown = key.str;
        state_changed();
    }

    // The connected device of this type, else the first usable one (cable in,
    // radio working), else the first.
    private NM.Device? find_device(NM.DeviceType type) {
        NM.Device? first = null;
        foreach (var d in client.get_devices()) {
            if (d.get_device_type() != type) continue;
            if (is_up(d)) return d;
            if (first == null || (first.get_state() < NM.DeviceState.DISCONNECTED && d.get_state() >= NM.DeviceState.DISCONNECTED)) first = d;
        }
        return first;
    }

    private static bool is_up(NM.Device? d) {
        return d != null && d.get_state() == NM.DeviceState.ACTIVATED;
    }

    private static string ssid_text(GLib.Bytes? ssid) {
        return ssid != null ? NM.Utils.ssid_to_utf8(ssid.get_data()) : "";
    }

    // "" for a profile that isn't a Wi-Fi client (wired, own hotspot).
    private static string profile_ssid(NM.Connection c) {
        unowned NM.SettingWireless? s = c.get_setting_wireless();
        if (s == null || s.mode == "ap") return "";
        return ssid_text(s.get_ssid());
    }

    private static string active_ssid(NM.DeviceWifi wifi) {
        unowned NM.ActiveConnection? active = wifi.get_active_connection();
        if (active == null) return "";
        unowned NM.RemoteConnection? profile = active.get_connection();
        string ssid = profile != null ? profile_ssid(profile) : "";
        return ssid != "" ? ssid : active.get_id();
    }

    // The most recently used profile this adapter can join with, else any.
    private NM.RemoteConnection? best_profile(NM.DeviceWifi wifi, string ssid) {
        NM.RemoteConnection? best = null;
        foreach (var c in wifi.get_available_connections())
            if (profile_ssid(c) == ssid && (best == null || last_used(c) > last_used(best))) best = c;
        if (best != null) return best;
        foreach (var c in profiles_for(ssid))
            if (best == null || last_used(c) > last_used(best)) best = c;
        return best;
    }

    private static uint64 last_used(NM.Connection c) {
        return c.get_setting_connection().get_timestamp();
    }

    private NM.RemoteConnection[] profiles_for(string ssid) {
        NM.RemoteConnection[] found = {};
        foreach (var c in client.get_connections())
            if (profile_ssid(c) == ssid) found += c;
        return found;
    }

    private static NM.AccessPoint? strongest_ap(NM.DeviceWifi wifi, string ssid) {
        NM.AccessPoint? best = null;
        foreach (var ap in wifi.get_access_points())
            if (ssid_text(ap.get_ssid()) == ssid && (best == null || ap.get_strength() > best.get_strength())) best = ap;
        return best;
    }

    // One entry per SSID (its strongest access point), best level first.
    private WifiNet[] read_nets(NM.DeviceWifi wifi) {
        var saved = new GLib.GenericSet<string>(str_hash, str_equal);
        foreach (var c in client.get_connections()) saved.add(profile_ssid(c));

        var aps = new GLib.GenericArray<NM.AccessPoint>();
        foreach (var ap in wifi.get_access_points()) aps.add(ap);
        aps.sort((a, b) => (int) b.get_strength() - (int) a.get_strength());

        var found = new GLib.GenericArray<WifiNet>();
        var seen = new GLib.GenericSet<string>(str_hash, str_equal);
        foreach (var ap in aps) {
            string ssid = ssid_text(ap.get_ssid());
            if (ssid == "" || !seen.add(ssid)) continue;
            found.add(new WifiNet(ssid, ap.get_strength(), security_label(ap), saved.contains(ssid)));
        }
        found.sort((a, b) => a.level() != b.level() ? b.level() - a.level() : strcmp(a.ssid, b.ssid));
        return found.data;
    }

    private static bool is_wep(NM.AccessPoint ap) {
        return (ap.get_flags() & NM.80211ApFlags.PRIVACY) != 0 && ap.get_wpa_flags() == 0 && ap.get_rsn_flags() == 0;
    }

    // Same labels as nmcli's SECURITY column.
    private static string security_label(NM.AccessPoint ap) {
        var wpa = ap.get_wpa_flags();
        var rsn = ap.get_rsn_flags();
        var all = wpa | rsn;
        string[] l = {};
        if (is_wep(ap)) l += "WEP";
        if (wpa != 0)   l += "WPA1";
        if ((rsn & (NM.80211ApSecurityFlags.KEY_MGMT_PSK | NM.80211ApSecurityFlags.KEY_MGMT_802_1X)) != 0) l += "WPA2";
        if ((rsn & NM.80211ApSecurityFlags.KEY_MGMT_SAE) != 0)    l += "WPA3";
        if ((rsn & NM.80211ApSecurityFlags.KEY_MGMT_OWE) != 0)    l += "OWE";
        if ((all & NM.80211ApSecurityFlags.KEY_MGMT_802_1X) != 0) l += "802.1X";
        return string.joinv(" ", l);
    }

    private static string band_label(uint32 mhz) {
        if (mhz == 0)   return "";
        if (mhz < 3000) return "2.4 GHz";
        if (mhz < 5925) return "5 GHz";
        return "6 GHz";
    }

    // Optimistic first so the toggle doesn't bounce back during the call.
    public void set_radio(bool on) {
        enabled = on;
        if (!on) { nets = {}; connected_ssid = ""; }
        shown = "";
        state_changed();
        write_radio.begin(on);
    }

    private async void write_radio(bool on) {
        if (client == null) return;
        radio_want = on;
        radio_writes++;
        try {
            // A soft-blocked radio can't be enabled through NetworkManager.
            if (on) yield new GLib.Subprocess(GLib.SubprocessFlags.STDERR_SILENCE, "rfkill", "unblock", "wifi").wait_async();
        } catch (GLib.Error e) {
            debug("rfkill: %s", e.message);
        }
        try {
            yield client.dbus_set_property(NM.DBUS_PATH, NM.DBUS_INTERFACE, "WirelessEnabled", new Variant.boolean(on), -1, null);
        } catch (GLib.Error e) {
            warning("Wi-Fi radio: %s", e.message);
        }
        radio_writes--;
        queue_sync();
    }

    public void rescan() {
        scan.begin();
    }

    private async void scan() {
        if (scanning || client == null || !enabled) return;
        var wifi = find_device(NM.DeviceType.WIFI) as NM.DeviceWifi;
        if (wifi == null) return;

        scanning = true;
        state_changed();
        int64 before = wifi.get_last_scan();
        try {
            yield wifi.request_scan_async(null);
            int64 deadline = GLib.get_monotonic_time() + SCAN_TIMEOUT_SEC * TimeSpan.SECOND;
            while (wifi.get_last_scan() == before && GLib.get_monotonic_time() < deadline) yield pause_ms(250);
        } catch (GLib.Error e) {
            debug("scan: %s", e.message);   // refused right after another scan
        }
        scanning = false;
        sync();
        state_changed();
    }

    private static async void pause_ms(uint ms) {
        GLib.Timeout.add(ms, () => { pause_ms.callback(); return Source.REMOVE; });
        yield;
    }

    // An empty password uses the saved profile, or joins an open network.
    public void connect_to(string ssid, string password) {
        start_connect.begin(ssid, password, false);
    }

    public void connect_to_hidden(string ssid, string password) {
        start_connect.begin(ssid, password, true);
    }

    private async void start_connect(string ssid, string password, bool hidden) {
        if (connecting_ssid != "") return;   // one attempt at a time
        connecting_ssid = ssid;
        state_changed();

        var res = WifiConnectResult.FAILED;
        try {
            if (client != null) res = yield activate(ssid, password, hidden);
        } catch (GLib.Error e) {
            warning("Wi-Fi connect: %s", e.message);
        }

        connecting_ssid = "";
        sync();
        connect_result(ssid, res);
        state_changed();
    }

    // Reuses the saved profile, updating its password if one is given. A profile
    // created here is removed again when the attempt fails.
    private async WifiConnectResult activate(string ssid, string password, bool hidden) throws GLib.Error {
        var wifi = find_device(NM.DeviceType.WIFI) as NM.DeviceWifi;
        if (wifi == null) return WifiConnectResult.FAILED;
        var ap = strongest_ap(wifi, ssid);

        NM.SettingWirelessSecurity? sec = null;
        if (password != "") {
            sec = security_for(ap, password);
            if (sec != null && sec.key_mgmt == "wpa-psk" && !NM.Utils.wpa_psk_valid(password)) return WifiConnectResult.BAD_PASSWORD;
        }

        // The failed state is gone by the time the wait below looks.
        bool no_secrets = false;
        ulong watch = wifi.state_changed.connect((now, old, reason) => {
            if (reason == NM.DeviceStateReason.NO_SECRETS) no_secrets = true;
        });

        var saved = best_profile(wifi, ssid);
        bool created = saved == null;
        NM.ActiveConnection active;
        try {
            if (created) {
                var partial = NM.SimpleConnection.@new();
                var s = (NM.SettingWireless) new NM.SettingWireless();
                s.ssid   = ap != null ? ap.get_ssid() : new GLib.Bytes(ssid.data);
                s.hidden = hidden;
                partial.add_setting(s);
                if (sec != null) partial.add_setting(sec);
                active = yield client.add_and_activate_connection_async(partial, wifi, ap != null ? ap.get_path() : null, null);
            } else {
                if (sec != null) {
                    // Only the secret changes, keeping key-mgmt (sae stays sae), proto, ciphers and flags.
                    // In memory until it works, so a wrong password never reaches disk.
                    unowned NM.SettingWirelessSecurity? cur = saved.get_setting_wireless_security();
                    if (cur == null)                 saved.add_setting(sec);
                    else if (cur.key_mgmt == "none") cur.set_wep_key(cur.wep_tx_keyidx, password);
                    else                             cur.psk = password;
                    yield saved.commit_changes_async(false, null);
                }
                active = yield client.activate_connection_async(saved, wifi, null, null);
            }
        } catch (GLib.Error e) {
            ((GLib.Object) wifi).disconnect(watch);
            throw e;
        }

        NM.RemoteConnection? profile = active.get_connection();
        bool ok = yield wait_active(active);
        ((GLib.Object) wifi).disconnect(watch);
        if (ok) {
            if (!created && sec != null) {
                try {
                    yield saved.commit_changes_async(true, null);
                } catch (GLib.Error e) {
                    warning("Wi-Fi save: %s", e.message);
                }
            }
            return WifiConnectResult.SUCCESS;
        }

        if (created && profile != null) yield profile.delete_async(null);
        return no_secrets || active.get_state_reason() == NM.ActiveConnectionStateReason.NO_SECRETS
            ? WifiConnectResult.BAD_PASSWORD : WifiConnectResult.FAILED;
    }

    // null when the network takes no password. An unseen (hidden) network is
    // assumed WPA-PSK: NetworkManager can't derive it without an access point.
    private static NM.SettingWirelessSecurity? security_for(NM.AccessPoint? ap, string password) {
        var sec = new NM.SettingWirelessSecurity();
        var all = ap != null ? ap.get_wpa_flags() | ap.get_rsn_flags() : NM.80211ApSecurityFlags.KEY_MGMT_PSK;
        if ((all & NM.80211ApSecurityFlags.KEY_MGMT_PSK) != 0) {
            sec.key_mgmt = "wpa-psk";
            sec.psk = password;
        } else if ((all & NM.80211ApSecurityFlags.KEY_MGMT_SAE) != 0) {
            sec.key_mgmt = "sae";
            sec.psk = password;
        } else if (is_wep(ap)) {
            sec.key_mgmt = "none";
            sec.set_wep_key(0, password);
        } else {
            return null;
        }
        return sec;
    }

    private async bool wait_active(NM.ActiveConnection active) {
        int64 deadline = GLib.get_monotonic_time() + CONNECT_TIMEOUT_SEC * TimeSpan.SECOND;
        while (GLib.get_monotonic_time() < deadline) {
            var st = active.get_state();
            if (st == NM.ActiveConnectionState.ACTIVATED) return true;
            if (st == NM.ActiveConnectionState.DEACTIVATED) return false;
            // Dropped from the bus: its last state may never be updated.
            if (!client.get_active_connections().find(active)) return false;
            yield pause_ms(200);
        }
        return false;
    }

    public void disconnect_active() {
        if (client != null) disconnect_device.begin(find_device(NM.DeviceType.WIFI));
    }

    private async void disconnect_device(NM.Device? d) {
        if (d == null) return;
        try {
            yield d.disconnect_async(null);
        } catch (GLib.Error e) {
            warning("disconnect: %s", e.message);
            republish();
        }
    }

    public void forget(string ssid) {
        if (client != null) delete_profiles.begin(ssid);
    }

    private async void delete_profiles(string ssid) {
        foreach (var c in profiles_for(ssid)) {
            try {
                yield c.delete_async(null);
            } catch (GLib.Error e) {
                warning("forget: %s", e.message);
            }
        }
    }

    public void set_ethernet(bool on) {
        if (client == null) return;
        var d = find_device(NM.DeviceType.ETHERNET);
        if (on) connect_ethernet.begin(d);
        else    disconnect_device.begin(d);
    }

    private async void connect_ethernet(NM.Device? d) {
        if (d == null) return;
        try {
            NM.ActiveConnection active;
            if (d.get_available_connections().length > 0) active = yield client.activate_connection_async(null, d, null, null);
            else                                          active = yield client.add_and_activate_connection_async(null, d, null, null);
            yield wait_active(active);
        } catch (GLib.Error e) {
            warning("ethernet: %s", e.message);
        }
        republish();
    }

    // Emits even when nothing changed, so a switch whose request failed flips back.
    private void republish() {
        shown = "";
        sync();
    }

    public void request_details() {
        if (client != null) read_details.begin();
    }

    private async void read_details() {
        var wifi = find_device(NM.DeviceType.WIFI) as NM.DeviceWifi;
        var wifi_det = device_details(wifi);
        var eth_det  = device_details(find_device(NM.DeviceType.ETHERNET));
        if (wifi != null) {
            unowned NM.AccessPoint? ap = wifi.get_active_access_point();
            if (ap != null) {
                wifi_det.security = security_label(ap);
                wifi_det.band     = band_label(ap.get_frequency());
            }
            wifi_det.password = yield read_psk(wifi.get_active_connection());
        }
        details_ready(wifi_det, eth_det);
    }

    private static NetDetails device_details(NM.Device? d) {
        var det = new NetDetails();
        if (d == null) return det;
        det.mac = d.get_hw_address() ?? "";
        unowned NM.IPConfig? ip = d.get_ip4_config();
        if (ip == null) return det;
        var addrs = ip.get_addresses();
        if (addrs.length > 0) det.ip4 = "%s/%u".printf(addrs[0].get_address(), addrs[0].get_prefix());
        det.gateway = ip.get_gateway() ?? "";
        det.dns     = ip.get_nameservers();
        return det;
    }

    private static async string read_psk(NM.ActiveConnection? active) {
        NM.RemoteConnection? c = active != null ? active.get_connection() : null;
        if (c == null || c.get_setting_wireless_security() == null) return "";
        try {
            var secrets = yield c.get_secrets_async("802-11-wireless-security", null);
            var sec = secrets.lookup_value("802-11-wireless-security", VariantType.VARDICT);
            var psk = sec != null ? sec.lookup_value("psk", VariantType.STRING) : null;
            if (psk != null) return psk.get_string();
        } catch (GLib.Error e) {
            debug("secrets: %s", e.message);
        }
        return "";
    }
}
