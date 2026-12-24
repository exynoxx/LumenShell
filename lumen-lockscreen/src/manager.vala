using LumenCommon;

public class LockManager : GLib.Object {

    // Mirrored onto DBus by LockService.
    public signal void locked();
    public signal void unlocked();

    public bool is_locked { get; private set; default = false; }

    private Gtk.Application app;
    private LogindBridge    logind;
    private PamAuth         pam;
    private IdleWatcher     idle;

    private GtkSessionLock.Instance? instance = null;
    private HashTable<Gdk.Monitor, LockWindow> windows;
    private Gdk.Monitor? primary_monitor = null;
    private ulong monitors_handler = 0;
    private uint reconcile_id = 0;

    private bool authenticating = false;
    private int  failures = 0;
    private uint lock_gen = 0;          // bumped per lock; stale PAM verdicts are dropped
    private uint backoff_id = 0;        // 3-strike backoff timer; nonzero = input disabled
    private uint sleep_timeout_id = 0;  // nonzero = delay inhibitor held for a pending suspend
    private string fail_message = "Incorrect password";

    private Gdk.Texture? backdrop = null;       // cached blurred wallpaper (card backdrop)

    public LockManager(Gtk.Application app) {
        this.app = app;
        this.pam = new PamAuth(Utils.PAM_SERVICE);
        this.windows = new HashTable<Gdk.Monitor, LockWindow>(direct_hash, direct_equal);

        DiagLog.log("manager: idle_timeout_ms=%d", Theme.idle_timeout_ms);

        // Idle auto-lock. Arm immediately; disarm while locked so it can't
        // re-fire, re-arm on unlock.
        this.idle = new IdleWatcher((uint32) Theme.idle_timeout_ms);
        idle.idled.connect(() => { DiagLog.log("trigger: idle timeout"); lock_now(); });
        idle.arm();

        // Warm both session-long caches so the first lock doesn't pay the blur
        // or the AccountsService roundtrip.
        Idle.add(() => {
            BlurredWallpaper.get_texture();
            AccountsClient.load_current_user();
            return Source.REMOVE;
        });

        this.logind = new LogindBridge();
        logind.lock_requested.connect(() => { DiagLog.log("trigger: logind Lock"); lock_now(); });
        logind.unlock_requested.connect(() => { DiagLog.log("trigger: logind Unlock"); unlock_now(); });   // loginctl already authenticated
        logind.prepare_for_sleep.connect((starting) => {
            DiagLog.log("trigger: PrepareForSleep starting=%s", starting.to_string());
            if (starting) {
                // Hold the inhibitor until the compositor answers (on_locked /
                // on_failed); the timeout keeps a silent compositor from
                // stalling suspend (logind's InhibitDelayMaxSec caps it anyway).
                if (sleep_timeout_id != 0) Source.remove(sleep_timeout_id);
                sleep_timeout_id = Timeout.add_seconds(4, () => {
                    sleep_timeout_id = 0;
                    warning("lumen-lockscreen: lock not granted before suspend; releasing inhibitor");
                    logind.release_delay_inhibitor();
                    return Source.REMOVE;
                });
                if (lock_on_suspend_enabled()) lock_now();
                // Nothing in flight (disabled, already locked, unsupported, failed).
                if (instance == null || is_locked) release_sleep_inhibitor();
            } else {
                // Re-arm for the next sleep cycle.
                release_sleep_inhibitor();
                logind.take_delay_inhibitor();
            }
        });

        // A previous instance died while locked: the outputs stay blanked until we relock.
        if (logind.locked_hint) {
            DiagLog.log("trigger: LockedHint set at startup");
            Idle.add(() => { lock_now(); return Source.REMOVE; });
        }
    }

    public void set_idle_inhibited(bool on) {
        DiagLog.log("idle inhibit: %s", on.to_string());
        idle.set_inhibited(on);
        logind.set_idle_inhibited(on);
    }

    // No-op unless a suspend is waiting on the lock, so the startup inhibitor
    // is never dropped by an ordinary (non-suspend) lock.
    private void release_sleep_inhibitor() {
        if (sleep_timeout_id == 0) return;
        Source.remove(sleep_timeout_id);
        sleep_timeout_id = 0;
        logind.release_delay_inhibitor();
    }

    // power.ini [power] lock-on-suspend, written by lumen-settings; default on.
    private static bool lock_on_suspend_enabled() {
        var v = LumenCommon.Ini.get_str(Paths.power_ini(), "power", "lock-on-suspend");
        return v == null || v.strip() == "true";
    }

    // ---- lock --------------------------------------------------------------

    public void lock_now() {
        DiagLog.log("lock requested: (is_locked=%s instance=%s)",
            is_locked.to_string(), (instance != null).to_string());

        if (is_locked || instance != null) {
            DiagLog.log("lock ignored: re-entrancy guard");
            return;
        }

        if (!GtkSessionLock.is_supported()) {
            warning("lumen-lockscreen: compositor lacks ext-session-lock-v1; cannot lock");
            return;
        }

        begin_lock();
    }

    private void begin_lock() {
        Theme.apply();   // pick up theme.json edits without a restart
        // Null falls back to the theme image / a solid scrim.
        backdrop = BlurredWallpaper.get_texture();
        lock_gen++;

        instance = new GtkSessionLock.Instance();
        instance.locked.connect(on_locked);
        instance.failed.connect(on_failed);
        instance.unlocked.connect(on_unlocked);

        DiagLog.log("begin_lock: requesting ext-session-lock");
        if (!instance.@lock()) {
            warning("lumen-lockscreen: lock request could not be sent");
            on_failed();
            return;
        }

        // Don't wait for `locked`: Wayfire withholds it, desktop still live, until
        // every output has a lock surface or 1 s has passed. Track hotplug from
        // here on, since the protocol requires a surface per output.
        monitors_handler = Gdk.Display.get_default().get_monitors().items_changed.connect(
            (pos, removed, added) => queue_reconcile());
        reconcile_monitors();
    }

    // May run inside make_window(), whose roundtrip can deliver the verdict.
    private void on_locked() {
        is_locked = true;
        failures = 0;
        DiagLog.log("locked: compositor granted lock");
        idle.disarm();   // already locked — don't let idle re-fire

        focus_primary();
        logind.set_locked_hint(true);
        locked();
        release_sleep_inhibitor();   // surfaces exist; safe to sleep now
    }

    // Idempotent: `failed` may fire inside lock() before begin_lock's own
    // failure path runs. The library destroys the lock surfaces after the signal.
    private void on_failed() {
        if (instance == null) return;
        warning("lumen-lockscreen: lock not granted (another locker, or request failed); aborting");
        release_bookkeeping();
        drop_instance();
        is_locked = false;
        release_sleep_inhibitor();
    }

    // ---- unlock ------------------------------------------------------------

    // Pre-authenticated unlock: PAM success or logind Unlock (loginctl unlock-session).
    public void unlock_now() {
        if (!is_locked || instance == null) return;
        instance.unlock();   // → on_unlocked tears everything down
    }

    private void on_unlocked() {
        // `unlocked` fires inside unlock() BEFORE unlock_and_destroy is sent.
        // Destroying the windows here leaves Wayfire locked with no surface (a
        // stale-frame flash); the library destroys them afterwards. Bookkeeping only.
        release_bookkeeping();
        drop_instance();
        is_locked = false;
        failures = 0;
        idle.arm();      // re-arm idle auto-lock for the unlocked session
        logind.set_locked_hint(false);
        DiagLog.log("unlocked: session unlocked, idle re-armed");
        unlocked();
    }

    // Does NOT destroy the windows: gtk4-session-lock owns lock surfaces, and the
    // GtkApplication keeps them alive until the library destroys them.
    private void release_bookkeeping() {
        if (monitors_handler != 0) {
            SignalHandler.disconnect(Gdk.Display.get_default().get_monitors(), monitors_handler);
            monitors_handler = 0;
        }
        if (reconcile_id != 0) { Source.remove(reconcile_id); reconcile_id = 0; }
        windows.remove_all();
        primary_monitor = null;
        if (backoff_id != 0) { Source.remove(backoff_id); backoff_id = 0; }
        backdrop = null;        // release the blurred-wallpaper texture
    }

    // The library still uses the instance after emitting `failed`/`unlocked`, so
    // the last reference must outlive the signal.
    private void drop_instance() {
        GtkSessionLock.Instance? keep = instance;
        instance = null;
        Idle.add(() => { keep = null; return Source.REMOVE; });
    }

    // ---- auth --------------------------------------------------------------

    private void try_auth(string password) {
        if (authenticating) return;
        var primary = current_primary();
        if (primary == null) return;   // the primary window always has a password field

        authenticating = true;
        primary.password.set_busy(true);

        uint gen = lock_gen;
        pam.authenticate_async(password, (ok, message) => {
            authenticating = false;
            // Outcome only — the password buffer is never logged anywhere.
            DiagLog.log("auth: %s", ok ? "success" : "failure");
            // The lock this attempt was for is gone (unlocked, maybe re-locked).
            if (gen != lock_gen || !is_locked) {
                DiagLog.log("auth: stale result ignored");
                return;
            }
            if (ok) {
                unlock_now();
            } else {
                on_auth_fail(message);
            }
        });
    }

    private void on_auth_fail(string? message) {
        failures++;
        fail_message = message != null ? message.strip() : "Incorrect password";
        var primary = current_primary();
        if (primary == null) return;   // the primary window always has a password field

        primary.password.clear();
        primary.password.set_error(fail_message);

        if (failures >= 3) {
            // Backoff: lock input for the configured window, then reset.
            primary.password.set_input_enabled(false);
            if (backoff_id != 0) Source.remove(backoff_id);
            backoff_id = Timeout.add(Theme.failure_backoff_ms, () => {
                backoff_id = 0;
                failures = 0;
                var p = current_primary();
                if (p != null) {
                    p.password.clear_status();
                    p.password.set_input_enabled(true);
                }
                return Source.REMOVE;
            });
        } else {
            primary.password.set_input_enabled(true);
        }
    }

    // ---- per-output windows -------------------------------------------------

    // Deferred: mapping a lock surface roundtrips, so items_changed can fire inside
    // make_window(); reconciling there would give one output two lock surfaces.
    private void queue_reconcile() {
        if (reconcile_id != 0) return;
        reconcile_id = Idle.add(() => {
            reconcile_id = 0;
            reconcile_monitors();
            return Source.REMOVE;
        });
    }

    // Idempotent: exactly one window per output, the card on a single primary.
    private void reconcile_monitors() {
        if (instance == null) return;
        var live = LumenCommon.Monitors.live();
        LumenCommon.Monitors.prune(windows, live);
        if (live.length == 0) return;

        primary_monitor = LumenCommon.Monitors.keep_primary(primary_monitor, live);

        for (int i = 0; i < live.length; i++) {
            var mon = live.get(i);
            bool want_primary = (mon == primary_monitor);
            var existing = windows.get(mon);
            if (existing == null) {
                make_window(mon, want_primary);
            } else if (existing.is_primary != want_primary) {
                existing.destroy();
                windows.remove(mon);
                make_window(mon, want_primary);
            }
            if (instance == null) return;   // refused while mapping
        }
        focus_primary();
    }

    private void make_window(Gdk.Monitor mon, bool is_primary) {
        var user = AccountsClient.load_current_user();
        var win = new LockWindow(app, is_primary, user, logind, backdrop);
        // Assign to the output BEFORE present() so gtk4-session-lock makes it a
        // lock surface on that monitor.
        instance.assign_window_to_monitor(win, mon);
        if (instance == null) return;   // refused while mapping; the library destroyed win
        if (is_primary) {
            win.password.submitted.connect((pw) => try_auth(pw));
            // A replacement primary (old one unplugged) inherits the lockout.
            if (backoff_id != 0) {
                win.password.set_input_enabled(false);
                win.password.set_error(fail_message);
            } else if (authenticating) {
                win.password.set_busy(true);
            }
        }
        win.present();
        windows.set(mon, win);
    }

    private LockWindow? current_primary() {
        if (primary_monitor == null) return null;
        return windows.get(primary_monitor);
    }

    private void focus_primary() {
        var primary = current_primary();
        if (primary != null)
            primary.password.focus_entry();
    }
}
