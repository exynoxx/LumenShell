# lumen-drawer

Always-visible **BOTTOM-layer** app drawer (search + paginated tile grid, 6×4 default). Normal windows render on top; closing them re-exposes the tiles. Revealed only by a Wayfire peek plugin or the panel's `LauncherButton` — never by itself.

- **`DrawerConfig.load()` runs before any window is built** (grid geometry must be known). Reads `Paths.drawer_ini()` `[drawer]` dotted keys `grid.cols`/`grid.rows`/`grid.margin` via `LumenCommon.Ini` — same keys the lumen-settings Drawer page writes.
- `main.vala`: app list loaded **once** and shared by one `DrawerWindow` per monitor (peeks are per-output; rebuilt on hotplug). `AppInfoMonitor.changed` is 1.5 s coalesced → one reload → `reload(infos)` on every window. Sends `lumen-peek/stop` on startup so a restart mid-peek doesn't leave the grid shown.
- `window.vala`: layer BOTTOM, 4 anchors, `exclusive_zone = 0` (windows size freely over it). Root is transparent (no blur/dim). Keys: ESC → `lumen-peek/stop`; Left/Right page (search inactive); Alt+1/2/3 launch result 0/1/2 (search active); Ctrl+BackSpace clears. Launch → `lumen-peek/stop`. Search/page reset happens on hide: `notify["is-active"]` false → `reset_view()` (every peek close ends in a compositor refocus), so close animations show what was on screen. `DrawerToplevels.focus_changed` → `sync_keyboard_mode()` re-grabs search when no toplevel is focused.
- **`KeyboardMode.ON_DEMAND` is load-bearing**: `NONE` kills the search bar, `EXCLUSIVE` steals keys from apps.
- `PagedGrid` **wraps** (can't subclass: final) an `Adw.Carousel` that owns paging/animation/swipe/scroll; `page_changed` also fires for gestures, so `scroll_to()` filters by comparing `active_page`. Also sends `lumen-peek/grid {x,y,w,h,cols,rows,output}` from an idle after allocation, deduped (only fly-peek consumes it; see wayfire-plugins/CLAUDE.md).
- **libadwaita is linked only for `Adw.Carousel`; `Adw.init()` is deliberately never called** — it would install the Adwaita stylesheet and restyle the drawer.
- **The drawer only ever sends `stop`** (and `grid`), never names the reveal plugin; reveal is compositor- or panel-side.
- `appentry.vala` `launch_as_root()` = **Ctrl+click**: `pkexec env <vars> <argv>` (argv from `LumenCommon.strip_field_codes()`) → polkit `org.freedesktop.policykit.exec` → lumen-polkit-agent prompts. pkexec scrubs env, so `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, `DISPLAY`, `XDG_CURRENT_DESKTOP`, `XCURSOR_THEME`, `XCURSOR_SIZE` are forwarded explicitly or the elevated GUI has no display.
- No Gee here (plain arrays + `GLib.HashTable`).
- **Must run as a Wayfire descendant** (`[autostart]`) to inherit `_WAYFIRE_SOCKET`, else every IPC send is a silent no-op.
