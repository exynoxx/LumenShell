# lumen-lockscreen

Invisible-until-locked DBus daemon (`org.lumenshell.Lock`, `/org/lumenshell/Lock`, iface `org.lumenshell.Lock1`: `Lock`/`Unlock`/`IsLocked` + `Locked`/`Unlocked`). Locks via **ext-session-lock-v1** through gtk4-session-lock (compositor-enforced: desktop stays blanked even if the daemon dies), auths with **PAM**, honours logind `Lock`/`Unlock`/`PrepareForSleep`. Built only when `with_lockscreen` resolves (`gtk4-session-lock-0` + `pam`). logind/AccountsService/DiagLog/theme-colour parsing internals: see `lumen-common/CLAUDE.md`.

## Must / never

- **Never log the password buffer** anywhere (`auth.vala`, `pam_auth.c`).
- **Link order:** `gtk4_session_lock_dep` MUST precede `gtk4_dep`/`wayland_dep` (same rule/reason as gtk4-layer-shell: otherwise the lib silently no-ops at runtime).
- **No upstream vapi** — `vapi/gtk4-session-lock-0.vapi` is hand-maintained. gtk4-session-lock isn't packaged on stock Fedora (build from https://github.com/wmww/gtk4-session-lock); the Vala still type-checks against the vapi.
- **Lock surfaces are created in the `locked` signal**, never before `instance.lock()` — the protocol only permits `ext_session_lock_surface_v1` after the lock is granted. `failed` (another locker won) tears everything down.
- **Always pair a lock with an eventual unlock** — `unlock()` destroys the surfaces; on `failed`/teardown drop the instance. A locked instance with no surfaces leaks the compositor lock.
- DBus `Unlock` (and logind `Unlock`, `lumen-lockctl unlock`) drops the lock **without a password** — trusted callers only (loginctl already authenticated). The password path is never exposed on the bus.
- **Sole lock-on-suspend owner** (panel no longer reacts to `PrepareForSleep`/`Lock`); honours `power.ini [power] lock-on-suspend` (missing ⇒ on).
- Sleep **delay-inhibitor** dance (`manager.vala`): held from startup; on `PrepareForSleep(true)` lock, keep holding until the compositor answers (`locked`/`failed`) with a 4 s timeout so a silent compositor can't stall suspend; release immediately if nothing is in flight. On resume release + re-take for the next cycle. An ordinary (non-suspend) lock never drops it.
- **No-password users:** Enter/arrow submits whatever is typed, empty included; PAM `nullok` lets a passwordless account through.

## Notes

- `LockWindow` is a plain `Gtk.ApplicationWindow`, NOT layer-shell; gtk4-session-lock makes it a lock surface (`assign_window_to_monitor` + `present`). `reconcile_monitors()` keeps one surface per output across hotplug; one primary carries avatar/name/password pill/power menu, secondaries get backdrop + clock.
- Password Enter → PAM on a worker thread (`auth.vala`, verdict back via `Idle.add`) → unlock, or shake + 3-strike backoff (`failure-backoff-ms`).
- `pam_auth.c`: answers every secret/echo prompt with the password; `auth` + `acct_mgmt` + `setcred(REINITIALIZE)`; the stack also hands the password to pam_gnome_keyring. `data/pam.d/lumen-lockscreen.in` installs to `/etc/pam.d` always (never under prefix); `@PAM_AUTH@`/`@PAM_ACCOUNT@` from the `pam_base` option (auto: `system-auth` if `/etc/pam.d/system-auth` exists, else `common-*`).
- **Backdrop** = configured wallpaper blurred ONCE through GSK, downloaded to a `Gdk.MemoryTexture`, cached on path+mtime (`blurred_wallpaper.vala`; warmed before locking). Precedence: `Paths.wallpaper_ini()` `[wallpaper] image` → `~/.config/wf-shell.ini` `[background] image` → theme `background-image` (INIs via `GLib.KeyFile`). A live wlr-screencopy backdrop was tried: sharing GDK's wl_display crashed the daemon on every lock — don't revisit.
- **Idle auto-lock built in** (`idle.vala`): ext-idle-notify-v1 via `WLHooks.idle_notify_*` on GDK's wl_display, timeout `idle-timeout-ms` (0 disables); disarmed while locked, re-armed on unlock; fail-soft without the protocol. No external idle daemon.
- Theme: flat `lockscreen.*` keys in `src/theme.vala` (env `LUMEN_LOCKSCREEN_THEME_FILE` → `~/.config/lumen-shell/lockscreen.json` (not theme.json — the Lockscreen settings page edits lockscreen.json; the light/dark preset leaves it alone since every element sits on the wallpaper) → in-code defaults = dark); `generate_root_css()` emits `@define-color` for `res/style.css` — every colour there must be a `@lockscreen_*` token. **Never restarted for a theme change** (restarting while locked would drop the lock): `Theme.apply()` re-reads lockscreen.json and reloads the one CSS provider in place on every `begin_lock()`. Same rule for lumen-polkit-agent (`apply_theme()` in `dialog.vala`, `polkit.*` keys from theme.json, run per auth prompt).
