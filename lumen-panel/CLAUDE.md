# lumen-panel

GTK4 layer-shell panel: launcher, app entries, a tray that expands into one Control Center. Plain `Gtk.Application`, **no libadwaita**; only GTK4 target still on **Gee**. Link order + Wayfire IPC framing: root CLAUDE.md. WiFi/BT/sound backends: `lumen-common/CLAUDE.md`. Plugin side of IPC verbs: `wayfire-plugins/CLAUDE.md`.

## Structure / why

- `main.vala` builds `SniWatcher`, `LogindBridge(false)` (power + caffeine; no sleep inhibitor — lock-on-suspend is lumen-lockscreen's) and every service (wifi/bt/sound/battery/power-profile/brightness) **exactly once**: applets are created per output, so per-applet services would multiply polling by the monitor count. `ToplevelStore.bind()` runs before any AppBar so replay is synchronous on subscribe.
- Multi-monitor: first monitor's window is the **tray host** (shared `TrayBar`; catches windows with unresolved output); secondaries get a tray only with `behavior.tray-all-monitors`. `rebuild_windows()` runs on **every** monitors `items_changed`, single-monitor mode included (its window dies with its output), and `app.hold()` keeps the app alive while no window exists. It must `release_tray()` first so destroying a window doesn't tear down the singleton SNI watcher.
- `panel_service.vala` — `org.lumenshell.Panel1.ToggleTray`. An `ON_DEMAND` layer surface only gets keys after a click, so a global hotkey must arrive via Wayfire `[command]` → `dbus-send`.
- **Sizes are fixed, in logical px:** strip 48 px (`App.ICON_ROW_HEIGHT`), CC 560×560 (deliberately roomier than the strip), every length a plain literal/`const`. No panel size setting; a high-DPI screen gets an output scale instead (the push plugin's `push_px` default must stay 48).
- `panel_config.vala` — `panel.json` read once via `LumenCommon.ThemeJson` (flat dotted keys). `behavior.mode` absent vs present-but-unknown differ: only absent falls back to legacy `behavior.auto-hide`. `tray_enabled_order()` inserts catalog ids missing from `tray.order` after their catalog predecessor (new applets appear after upgrade).
- `panel_window.vala` — PUSH mode = HIDDEN + `PeekIpc.push_start/stop`. One pointer-leave debounce (`COLLAPSE_DELAY_MS`, lenient for diagonal paths across the strip/tray corner) collapses the tray and auto-hides; panel hides only once the tray is closed. Input region = strip ∪ tray bbox while expanded/animating; recomputed in `size_allocate` because the surface shrinks a frame *after* the collapse animation (stale height puts the strip off-surface); pushed only on change.
- `peek_ipc.vala`/`launcher.vala` are `PANEL_PEEK`-only. Launcher sends generic `lumen-peek/toggle` (panel never names the reveal plugin). Nothing here calls `wayfire-desktop-peek`.
- `components/panel.vala` — pinned apps in `~/.config/lumen-panel/pinned-apps.txt` (predates `Paths`, *not* under `lumen-shell/`).
- `components/app.vala` `AppEntry` = window tracking, launch, drag, lift/press/pill animation; all indicator drawing (hover chip, active/open styles, dim-closed, tint sampling) is `components/indicators.vala` `AppIndicators`, a switch on the startup-fixed `PanelConfig` styles. Marks go through `edge_y()` and always sit at the bottom edge, also with `position: top` (user choice — don't flip them). `active` is **pushed** by `AppBar.on_focused` (only the old + new entry repaint) — never look up `ToplevelStore` or start animations from `snapshot()`.
- `utils.vala` app lookup: `DesktopAppInfo(id.desktop)` then case-insensitive prefix match over `AppInfo.get_all()`; no own XDG walk.

## Tray + Control Center

- `widgets/tray.vala` `TrayBar`: icon row is one click target toggling the CC; SNI/search buttons claim their own press (search **must** `CLAIMED` or the row also opens the CC; hover check skips `systray`/`tray-search`). Row is an `Overlay` floor so the surface never dips to zero height; `can_target=false` while expanded. Box painted in `snapshot()`, lerped from the row's `measure()`d natural size (`get_width()` drops padding, clips first icon).
- `widgets/tray_reveal.vala` `TrayReveal`: child at full natural size at a fixed corner, one eased fraction; surface grows in one step, shrinks once after close. Don't go back to nested `Gtk.Revealer`s (independent clocks, per-frame re-measure).
- `control_module.vala`: `ITrayApplet` (icon row) + `IControlModule` (applets with a CC surface implement both; Clock/SysTray only the former). List details derive `CcListDetail` (selection via `CcRow`); `SoundDetail` is plain `CcDetail` (sink card rebuilt when the sinks or default change).
- **`CcStyle` colours are static methods (or `const` brace literals), never `static` fields initialised from a call.** Such a field is emitted into `class_init`; nothing instantiates `CcStyle`, so `class_init` never runs and every colour reads transparent. (`static Gdk.RGBA x = Theme.rgba(...)` is fine in classes instantiated after `Theme.install()`, e.g. `Gtk.Widget` subclasses and `AppIndicators`.)
- **Theming:** every non-status colour is a `theme.json` key (defaults in `Theme.install()` + `default-theme.json`); CSS uses `@key` / `alpha(@key, f)`, Vala `Theme.rgba(key, f)`. Variants are alpha multiples of one role key, so a preset only sets the roles. Status red/green/amber, accent hover/pressed shades, text-field caret/selection/glow and the slider knob stay literal.
- **Icons recolour via CSS `color`:** `res/*.svg` paint with `url(#gpa:foreground) #ffffff` and load through `CcStyle.icon()` → `Gtk.Svg` (GTK ≥ 4.22), a symbolic paintable GtkImage tints with its `color`. Not `-symbolic` icon-theme names: GTK's legacy symbolic loader force-fills every path, so stroke icons turn into blobs. `app.svg` (launcher/fallback, on the bar) stays plain white.
- CC DND button (`build_dnd_button`, beside caffeine/moon in the brightness row — so, like them, absent without a backlight): `DBusProxy` on `org.freedesktop.Notifications` `/org/lumenshell/Notifications` `org.lumenshell.Notifications1`. GDBusProxy reloads its cache on owner change, so a daemon restart re-syncs it; writes via `Properties.Set`, no optimistic flip.
- `exit.vala` — Lock is fire-and-forget DBus to `org.lumenshell.Lock1.Lock`; other power actions via `LogindBridge`.
- `wifi_arc.vala` — weak signal **dims** outer arcs, doesn't drop them.

## Panel-local services

- `battery_service.vala` — UPower over system bus, not sysfs; proxies with NONE flags so GLib keeps the property cache live. `icon_name()` is the one icon ladder.
- `power_profile*.vala` — PPD (`org.freedesktop.UPower.PowerProfiles`, fallback `net.hadess.PowerProfiles`), `PropertiesChanged`-driven. TLP fallback has no change signal: re-queried when AC flips; `tlp-stat` off main thread.
- `brightness_service.vala` — reads `/sys/class/backlight` on a 1 s poll **only while a slider is mapped** (`watch()`/`unwatch()` refcount); writes via `LumenCommon.Backlight` (logind `SetBrightness`) through a `Coalescer`. No device ⇒ tile hidden.
- `sni/` — watcher owns `org.kde.StatusNotifierWatcher`; if a full DE already owns it, **attaches as a host** (`attach_foreign`) instead of fighting. `sni_item` proxy uses `DO_NOT_LOAD_PROPERTIES` (the construction `GetAll` duplicates `refresh()`). `sni_menu`: `AboutToShow` before open, submenus re-fetched each open.

## Quirks

- `EventControllerMotion.leave` on TrayBar misfires during the reveal animation — use `notify["contains-pointer"]` on the **window**.
- **TODO cleanup:** `CcStyle.icon()` calls `gtk_svg_new_from_resource` through a hand-written `extern` because Ubuntu 26.04's valac 0.56.18 vapi has no `Gtk.Svg` (GTK itself is 4.22). Once every target distro ships valac ≥ 0.56.19, delete the extern and use `new Gtk.Svg.from_resource`.
- `Pango.attr_size_new` isn't in the vapi; use `Pango.AttrSize.new_absolute(pt * Pango.SCALE)`.
- Offset a child: `child.allocate(w, h, b, new Gsk.Transform().translate({x, y}))`.
- Nested-Wayfire dev: input region is computed against the output size at map time and doesn't follow host-window resizes; restart the panel after resizing (or test on real Wayfire).

## `tray-depth-reveal` branch (not master)

`TrayReveal` = circular reveal from the anchored corner, painting the box inside the circle (TrayBar paints only the resting row); `toggle()`/`collapse()` drive `wayfire-depth-push/{start,stop}`, plus `stop` on TrayBar construction so a restarted panel never leaves the desktop sunk.

## Extensions (liblumen-ext — on the `extensions` branch, not master)

Panel loads user extensions: Vala sources in `~/.config/lumen-shell/extensions/<id>/`, compiled with valac at startup against `liblumen-ext`, cached by content hash. Docs: `docs/extensions/README.md`; `EXTENSIONS_PLAN.md` (amended: panel is the host, no `lumen-shell` process).

- **`liblumen-ext` is the one real shared library** (exception to source-level sharing): host and extensions must share one copy of every slot GType. **Never compile `lumen-common/` sources into it** — `Paths` etc. would exist twice in lumen-panel; the host passes paths in.
- `api.vala` — `Extension.enable(ctx)`; **no disable** (modules are resident). `Context.param_*` = extensions.json value → manifest default, clamped.
- `manifest.vala` — `type_namespace()`/`symbol_prefix()`: every extension type must live in the id-derived namespace (`tray-wedge` → `TrayWedge`, `tray_wedge_`).
- Registry: `ONE` slots pick `slots.<slot>` from config, else first. Slots: `tray.applet` (MANY, `TrayAppletFactory`, applet id = provider id), `tray.presenter` (ONE, built-in `tray-classic`).
- `compiler.vala` — `.so` in `$XDG_CACHE_HOME/lumen-shell/extensions/<id>-<key>.so`; key hashes sources, manifest, installed vapi and `valac --version`. **Mandatory type check:** every `*_get_type` (`nm --defined-only`) must carry the id's prefix, so two extensions can never register the same GType name.
- Dev: `meson devenv` sets `LUMEN_EXT_VAPIDIR`/`LUMEN_EXT_PCDIR` to the build tree (override baked-in consts).
- Panel side: built-ins are `BuiltinApplet` factories closing over the shared services (same per-output reason). `TrayBar : Lumen.Tray`, built inside `PanelWindow`'s ctor via a `TrayMaker` (presenter needs the window). Tray dismissal belongs to the **presenter** (TrayBar watches the panel window's `contains-pointer`); the window's own leave timer is auto-hide only, so an own-surface tray is never collapsed by leaving the panel. CC: unknown (extension) modules get a card at the end. Extensions loaded ⇒ `rebuild_windows()` once, re-pointing `PanelService.tray`.
- `extension_host.vala` — skips disabled/crashed ids, compiles in parallel, `enable` throw ⇒ `ctx.release()`. `LUMEN_SAFE_MODE` skips all. **Crash guard** (no restarter under `[autostart]`): id being enabled written to `$XDG_RUNTIME_DIR/lumen-panel/enabling`; a leftover marker at startup goes to `…/crashed` and is skipped for the session. Per-id status (`loaded`/`failed`/`disabled` + `error`) in `$XDG_RUNTIME_DIR/lumen-panel/extensions-status.json`, read by lumen-settings.
