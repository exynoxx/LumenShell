using LumenCommon;

[DBus(name = "org.lumenshell.Lock1")]
public class LockService : Object {

    public signal void Locked();
    public signal void Unlocked();

    private LockManager manager;

    public LockService(LockManager manager) {
        this.manager = manager;
        manager.locked.connect(()   => Locked());
        manager.unlocked.connect(() => Unlocked());
    }

    public void Lock() throws DBusError, IOError {
        DiagLog.log("trigger: DBus Lock");
        manager.lock_now();
    }

    // Drops the lock WITHOUT a password — callers are trusted. The password path
    // (LockManager.try_auth) is never exposed on the bus.
    public void Unlock() throws DBusError, IOError {
        DiagLog.log("trigger: DBus Unlock");
        manager.unlock_now();
    }

    public bool IsLocked() throws DBusError, IOError {
        return manager.is_locked;
    }
}

// Inhibit/UnInhibit for apps that keep the screen awake (browsers, Slack,
// Zoom). Exported on /org/freedesktop/ScreenSaver and /ScreenSaver. Cookies
// are tracked per sender and dropped when the sender leaves the bus, so a
// crashed app can't pin the inhibit forever.
[DBus(name = "org.freedesktop.ScreenSaver")]
public class ScreenSaverService : Object {

    private LockManager manager;
    private DBusConnection conn;
    private HashTable<uint32, string> cookies = new HashTable<uint32, string>(direct_hash, direct_equal);
    private HashTable<string, uint> watches = new HashTable<string, uint>(str_hash, str_equal);
    private uint32 next_cookie = 1;

    public ScreenSaverService(LockManager manager, DBusConnection conn) {
        this.manager = manager;
        this.conn = conn;
    }

    public uint32 Inhibit(string application_name, string reason_for_inhibit, BusName sender)
            throws DBusError, IOError {
        uint32 cookie = next_cookie++;
        DiagLog.log("screensaver: Inhibit #%u by %s (%s): %s",
            cookie, sender, application_name, reason_for_inhibit);
        if (!watches.contains(sender)) {
            string name = sender;
            // Fires right away if the sender is already gone.
            watches.set(name, Bus.watch_name_on_connection(conn, name, BusNameWatcherFlags.NONE,
                null, () => drop_sender(name)));
        }
        cookies.set(cookie, sender);
        if (cookies.size() == 1) manager.set_idle_inhibited(true);
        return cookie;
    }

    public void UnInhibit(uint32 cookie, BusName sender) throws DBusError, IOError {
        if (cookies.get(cookie) != sender) return;
        DiagLog.log("screensaver: UnInhibit #%u", cookie);
        cookies.remove(cookie);
        if (cookies.size() == 0) manager.set_idle_inhibited(false);
    }

    public bool GetActive() throws DBusError, IOError {
        return manager.is_locked;
    }

    private void drop_sender(string sender) {
        Bus.unwatch_name(watches.get(sender));
        watches.remove(sender);
        bool had = cookies.size() > 0;
        cookies.foreach_remove((c, s) => s == sender);
        DiagLog.log("screensaver: %s left the bus; its inhibits dropped", sender);
        if (had && cookies.size() == 0) manager.set_idle_inhibited(false);
    }
}
