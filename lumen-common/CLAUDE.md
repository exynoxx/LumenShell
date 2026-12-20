# lumen-common/

Source-level shared code, compiled into consumers via the root `meson.build` groups (`common_base/gtk/system/net`, `display_ctl_source`); never a `.so`.

## Paths / theme

- `theme_file(env_var, basename, relpath)` precedence: **env → `~/.config/lumen-shell/<basename>` if exists → `$LUMEN_DATADIR` (env, else build-time `-DLUMEN_DATADIR`)`/<relpath>` if exists → `/usr/share/<relpath>`**. `relpath == null` (defaults in code: osd, notifications, lockscreen) ⇒ user path.
- `wayfire_ini`/`wf_shell_ini` deliberately sit beside `lumen-shell/`, not inside. `formats_env_conf` is environment.d because GDM imports the systemd user env and never sources profile.d (Fedora `~/.i18n` is dead).
- `Ini.get_str/get_int` (in paths.vala): one-key KeyFile reads, any error ⇒ null/def (drawer `DrawerConfig`, lockscreen power/wallpaper INIs).
- `ThemeJson` (themes, panel.json, search.json): missing/invalid ⇒ defaults. **Colours go straight to `Gdk.RGBA.parse()`, no `#` gate** — names and `rgb()`/`rgba()` accepted. `Palette` maps keys to `@define-color` names (`.`/`-` → `_`).

## Helpers (non-obvious bits)

- `css.vala` — `Css.install_resource(res, prefix)`: prefix (`@define-color`s) goes first so the sheet can use it. All GTK binaries.
- `draw.vala` — snapshot helpers for custom widgets (osd, panel, settings).
- `monitors.vala` — per-monitor windows (drawer, lockscreen, osd, panel): `or_unpinned()` yields one `null` while no monitor is reported so the surface still appears; `prune()`, `keep_primary()`.
- `lock_proxy.vala` — `org.lumenshell.Lock1` client (lumen-lockctl, panel Lock button).
- `dbus_cli.vala` — `name_has_owner()` + `connect<T>()` for CLIs (lockctl, osdctl): prints why on failure, **never auto-starts the daemon**.
- `diaglog.vala` — logs to **`$XDG_RUNTIME_DIR/<name>.log`, not /tmp** (0700, not world-readable); WARNING+ filed, still chains to `Log.writer_default`. Never pass secrets. lockscreen + settings.
- `desktop_exec.vala` — `strip_field_codes()` is a `%`-flag char scan (`%%` → `%`); don't regress to space-splitting.
  Pass `app_scope_context()` to every `AppInfo.launch*`, or the app stays in the launcher's `lumen@*.service` cgroup.
- `proc.vala` — `run_capture(argv, env?)`: env via `SubprocessLauncher.setenv` (no `env LC_ALL=C` wrapper process); nonzero exit not an error, null only on `GLib.Error`. `Coalescer`: 40 ms latest-wins for slider writes.
- `backlight.vala` — `Backlight.find(subsystem, suffix)`: picks by sysfs `type` firmware > platform > raw (GNOME's order; `ddcci*` = external monitor, ranked last; leds have no `type`), never readdir order. sysfs reads, writes via logind `Session.SetBrightness` on `session/auto` (no brightnessctl/udev rule; needs the caller inside the active session). `step()` moves ≥1 raw level so 3-level keyboard LEDs respond to a 5% step. Sync DBus call (fine for a 40 ms-coalesced slider and a one-shot CLI).
- `accounts.vala` setters clear the `load_current_user()` cache.

## DisplayCtl + display-profiles.json

`DisplayProfileStore` (`display-profiles.json`) is the shell's **one** layout memory, keyed by the **set** of connected-output identities. Writers/readers:
- **lumen-settings** Display page writes (on "Keep").
- **`DisplayCtl`** (osd picker + osdctl) saves the EXTEND layout before any `apply`/`cycle`/`current` (picker calls `current()` on open, capturing EXTEND before the user cycles away); restores it on re-entering EXTEND.
- **lumen-session** `match()`es on hotplug and re-applies.

Per-output state carries `scale` (wl_fixed as double); **`0` = unknown (pre-scale file, or a head disabled since connect) ⇒ keep the head's current scale** (`config_enable_scaled` skips `set_scale` for ≤ 0). Never default it to 1.0 — that would unscale a 2× panel.

**Scale is lumen's, per screen:** `scale_for(identity, …)` = the user's override from the file's top-level `"scales": {identity: factor}` (absent = automatic), else `default_scale(w_px, h_px, w_mm, h_mm)` (EDID size, 120 PPI per 1.0, 0.25 steps; unit-tested). `DisplayCtl.Head.lumen_scale()` wraps it; `Head.w_mm/h_mm` come from wlhooks `head_physical_size`. `save()` keeps `"scales"`; only `set_scale_override()` (lumen-settings Keep) changes it.

Positions are **logical** (mode px ÷ scale, transform-swapped): `DisplayProfileStore.logical()` truncates like wlroots' `wlr_output_effective_resolution`; DisplayCtl EXTEND and the lumen-settings arranger both use it. Also here: `is_internal(connector)` (eDP/LVDS/DSI, the one definition) and `pick_fallback()` (lumen-session's never-all-black pick; unit-tested in `tests/display_identity.vala`).

Identity: `edid:make:model:serial` → `desc:` → `conn:` (port-independent unless it falls back). Identical serial-less monitors: `disambiguate()` suffixes `@<connector>` on the colliding ones only, so a lone monitor keeps its saved ID.

`DisplayCtl` (Win+P; one implementation linked by both osd and osdctl):
- wlr-output-management via wlhooks (no `wlr-randr`). Internal = eDP/LVDS/DSI. `INTERNAL_ONLY`/`EXTEND`/`EXTERNAL_ONLY`, left-to-right, one atomic config; never blanks all screens.
- **`Mode.key()`/`parse()` are inverses — the osd↔osdctl contract** (`internal`/`extend`/`external`).
- Refresh = protocol **millihertz ints** end to end, JSON included — no float, no locale decimal comma.
- **Every Wayland step synchronous**, no main loop (`output_mgmt_init` drains the burst, `config_apply` blocks for the verdict). That's why lumen-osd spawns `lumen-osdctl --display-mode` rather than calling `apply()`. `config_begin` retries once after a refresh (no serial before the first `done`).
- Live-only: never writes `wayfire.ini` `[output:*]`, so it can't fight lumen-settings' persistent layout.

## Network + sound backends (`common_net`, panel + settings)

- **`SoundService`** — libpulse context on the GLib main loop (`libpulse-mainloop-glib`; PipeWire via pipewire-pulse), reconnects after 2 s if the server goes away. Any subscribed event re-reads everything, at most once per main-loop pass. Sources, streams and input volume only with `track_streams`. **libpulse holds callbacks unowned: they may capture only `this`.** While a default-device write is in flight (`writes`) read-back volume/mute is ignored, so a drag doesn't bounce. The input meter is a `PEAK_DETECT` record stream, opened only by lumen-settings' Sound page.
- **`BtctlClient`** — reads BlueZ DBus (ObjectManager + PropertiesChanged → `changed`). Writes are blocking DBus calls on worker threads (`Proc.off_main`): Adapter1 `StartDiscovery`/`StopDiscovery`/`RemoveDevice`, Device1 `Connect`/`Disconnect`/`Pair` + `Trusted`. Power off is an `rfkill block` (persists across boot; AutoEnable can't override), on = `rfkill unblock` + `Powered=true`. `pair()` exports a tiny `BtAgent` (`NoInputNoOutput`) and `RegisterAgent`s it only for that call — BlueZ routes a Pair's prompts to the caller's agent, so no `RequestDefaultAgent`; yes/no prompts accepted, PIN/passkey entry rejected. Agent methods dispatch on the main loop while the worker blocks in Pair. `BluetoothService` coalesces 300 ms (scans report one device at a time), no poll.
- **`WifiService`** — libnm `NM.Client` on the main loop, no threads, polling or `nmcli`. The client mirrors NetworkManager, so `sync()` only reads memory; events coalesce 100 ms and `state_changed` fires only when something published changed. Networks and profiles are matched by **SSID**, not profile name; `forget()` deletes every profile for the SSID. `activate()` reuses the saved profile (a given password replaces only its secret, written to disk once it connects) and deletes a profile it created if the attempt fails.
