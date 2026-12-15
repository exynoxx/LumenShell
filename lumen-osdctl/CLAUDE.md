# lumen-osdctl

CLI that signals lumen-osd. **Does NOT spawn the daemon** — checks `NameHasOwner("org.lumenshell.OSD")` (`DbusCli`), else prints `lumen-osd daemon is not running` and exits.

CLI: `--output-volume|--input-volume raise|lower|mute-toggle [--step N]` (default 5) · `--brightness|--kbd-brightness raise|lower [--step N]` · `--caps-lock` · `--custom <text> [--value 0..1] [--icon NAME]` · `--display-mode cycle|internal|extend|external` (applies via `DisplayCtl`, then a `display` chip) · `--display-current` (prints `Mode.key()`; seeds the lumen-osd picker) · `--display-picker` (`begin_picker`) · `-h/--help`.

- Sends no `timeout-ms`; the daemon's theme default applies.
- `backends.vala`: volume via a synchronous libpulse mainloop (one read, then only the writes needed), brightness via `LumenCommon.Backlight.step()` (`backlight` / `leds/*::kbd_backlight`); capslock read straight from `/sys/class/leds/*::capslock/brightness`. Values clamped to [0,1].
- `DisplayCtl` (Win+P logic, sync Wayland, `Mode.key()/parse()` contract): see lumen-common/CLAUDE.md.
