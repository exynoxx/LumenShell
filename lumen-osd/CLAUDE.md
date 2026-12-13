# lumen-osd

DBus OSD pill (volume, brightness, mic, caps-lock, custom) + the interactive **Win+P display picker**. Daemon (`hold()`); windows realized hidden, shown per call, auto-hidden; never destroyed. Theme: `LUMEN_OSD_THEME_FILE` → `~/.config/lumen-shell/osd.json` → in-code defaults (`src/theme.vala`, `osd.*` keys).

## DBus
`org.lumenshell.OSD` / `/org/lumenshell/OSD` / iface `org.lumenshell.OSD1`.
- `show(kind s, value d, text s, opts a{sv})`, `begin_picker()`, `hide()`. Strict variant type-checks with fallbacks; hide timer re-armed each call.
- kinds: `volume`, `mic`, `brightness`, `kbd-brightness`, `caps-lock`, `display`, `custom`.
- opts: `muted` b, `timeout-ms` i (default `osd.timeout-ms`, 1500), `icon` s override.
- Presenter: volume/mic icon thresholds 0.34/0.67; `caps-lock`/`display` always chip (`display` icon overridden per-mode via `opts["icon"]`); `custom` is chip iff `text != ""` and `value <= 0`.

## Quirks
- `window_group.vala`: one window per monitor so pills show everywhere, reconciled idempotently on hotplug. A single **persistent `primary`** window carries the picker (one keyboard grab) and must survive hotplug; others are pill-only mirrors.
- Layer OVERLAY, namespace `lumen-osd`, `KeyboardMode.NONE`; all anchors reset before applying position.
- `osd.corner-radius = -1` (default) ⇒ pill (height/2). Fill cap min width = track height.
- **Picker applies a mode by spawning `lumen-osdctl --display-mode <Mode.key()>` on purpose**: `DisplayCtl.apply()` blocks on Wayland roundtrips through the modeset, which the daemon main loop must not do. Same `DisplayCtl` code, second process — not a second implementation. Initial highlight from `lumen-osdctl --display-current` → `Mode.parse`. Keys: Left/Right, Enter/space/Super-release commit, Escape cancel, 8 s idle dismiss. `selector.vala` only draws; `Picker` owns selection/keys. DisplayCtl itself: lumen-common/CLAUDE.md.
- `state_watcher.vala`: polls sysfs (kbd backlight, backlight, capslock LED) every 500 ms — sysfs writes don't reliably emit inotify. **Timer armed only if at least one path exists** (else a desktop wakes 2×/s forever). If the kbd LED has poll()able `brightness_hw_changed`, it's watched via `IOChannel` and dropped from the poll (reading `brightness` on Dell is a ~4 ms SMM call). First tick primes.
- Links wlhooks + `proc_source` + `display_ctl_source` + `display_profiles_source` for the picker.
