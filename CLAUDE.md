# LumenShell — Agent Context

## Working preferences

- **Use parallelism when it makes sense.** When a task has independent parts — searching across files, researching multiple questions, or running unrelated steps — launch multiple subagents (or batch independent tool calls into one message) so they run concurrently instead of sequentially.

ChromeOS-inspired Wayland desktop shell for Wayfire: GTK4 + `gtk4-layer-shell` Vala binaries plus C++ Wayfire plugins, one Meson tree (`meson.build`). Graphics are GSK, hardware-accelerated.

**Per-component docs live in each directory's own `CLAUDE.md`** (loaded when you work there): `lumen-panel/` (also liblumen-ext/extensions), `lumen-common/` (shared backends, DisplayCtl, display profiles, Paths), `wayfire-plugins/`, `wlhooks/`, `lumen-settings/`, `lumen-lockscreen/`, `lumen-lockctl/`, `lumen-drawer/`, `lumen-osd/`, `lumen-osdctl/`, `lumen-session/`, `lumen-notifications/`, `lumen-search/`, `lumen-screenpicker/`. Read the relevant one before editing a component.

Build & install (do BOTH — install after every feature change):

```sh
meson setup build
meson compile -C build
sudo meson install -C build          # or --prefix=$HOME/.local for a user install
```

**Session:** `start-lumenshell` (DM session `Exec=`) seeds `~/.config/lumen-shell/wayfire.ini` from `data/wayfire/wayfire.ini`, exports `WAYFIRE_CONFIG_FILE` and runs `wayfire -c` (not exec'd — on exit it stops `lumenshell-session.target` and unsets the imported env). That ini's single `[autostart]` line imports the env into systemd/DBus activation and starts `lumenshell-session.target`, which `Wants=` one `lumen@<name>.service` per component (`data/systemd/lumen@.service.in`: `ExecStart=lumen-%i`, `Restart=on-failure`, `ConditionFileIsExecutable` skips unbuilt ones). Never spawn a component directly (pkill/setsid) — restart its unit (`systemctl --user restart lumen@panel`). Services run outside the logind session's cgroup: look the session up via the imported `XDG_SESSION_ID`, never by PID.

Dev-run without installing: `meson devenv -C build ./<bin>` (or `meson devenv -C build` for a subshell). `meson.add_devenv()` exports the `LUMEN_*` resource/theme vars, pins `GSK_RENDERER=gl`, puts `./build` on PATH. Real session sets `GSK_RENDERER=gl` in `start-lumenshell`. Dependencies: `python3 install_dependencies.py` (Fedora/Ubuntu/Debian/Arch).

```
lumen-panel ──Wayfire IPC──▶ lumen-peek/toggle                 (launcher button; whichever reveal plugin is loaded answers)
     │                   ──▶ wayfire-panel-push/{start,stop}   (auto-hide PUSH mode)
     │                   ──▶ wayfire-night-light/toggle        (CC moon button)
     │ wlhooks (wlr-foreign-toplevel on GDK's wl_display)
     ▼
 running windows (any Wayland client)

 Wayfire [command] keybinding ──DBus──▶ lumen-panel  (org.lumenshell.Panel1.ToggleTray)

 lumen-drawer (BOTTOM-layer always-on app drawer; revealed by a peek plugin, never by itself)
     │ Wayfire IPC ──▶ lumen-peek/stop   (startup, launch, ESC)
     │             ──▶ lumen-peek/grid {x,y,w,h,cols,rows,output}  (only fly-peek registers it; harmless unknown-method elsewhere; `send_method`'s optional `data` arg)
 wayfire-desktop-peek: no Vala caller — its own <super>D binding only

 host keys / sysfs ──▶ lumen-osdctl ──DBus──▶ lumen-osd  (org.lumenshell.OSD1)
     both link the shared DisplayCtl (wlr-output-management via wlhooks) for Win+P

 lumen-drawer Ctrl+click ──pkexec──▶ polkitd ──▶ lumen-polkit-agent (password prompt)

 lumen-lockctl ──DBus──▶ lumen-lockscreen  (org.lumenshell.Lock1)
 loginctl / logind Lock,Unlock,PrepareForSleep ──▶ lumen-lockscreen
 ext-idle-notify-v1 (wlhooks, on GDK's wl_display) ──idle──▶ lumen-lockscreen
     lumen-lockscreen draws via gtk4-session-lock (ext-session-lock-v1) + PAM

 lumen-panel search button / Wayfire <super>Space ──▶ lumen-search --toggle  (resident, org.lumenshell.Search)

 any app ──DBus──▶ lumen-notifications  (org.freedesktop.Notifications; DND via org.lumenshell.Notifications1)
 any app ──DBus──▶ lumen-lockscreen     (org.freedesktop.ScreenSaver Inhibit, e.g. meetings/video)
 any app ──portal ScreenCast──▶ xdg-desktop-portal-wlr ──chooser_cmd──▶ lumen-screenpicker
 any app ──DBus──▶ lumen-panel SNI tray (org.kde.StatusNotifierWatcher)

 lumen-settings (Adwaita config app; restarts the binary whose config it edits)
     │ writes display-profiles.json (on "Keep")
     ▼
 lumen-session (headless daemon; own wl_display) ─▶ re-applies matching saved monitor layout on hotplug;
     (env import + target start live in the session wayfire.ini [autostart], not here)
```

The Vala binaries are independent processes. Cross-binary coordination is only DBus, Wayfire IPC, and shared *config files* — no shared in-process state. Code sharing is **source-level**: `lumen-common/` files are listed in several `executable()` source lists, never built into a shared `.so`.

## Build targets (meson.build)

Always-on executables: `lumen-osd`, `lumen-panel`, `lumen-notifications`, `lumen-drawer`, `lumen-osdctl`, `lumen-session`, `lumen-screenpicker`, `lumen-settings` (via `subdir`). Feature-gated: `lumen-polkit-agent`, `lumen-lockscreen` + `lumen-lockctl`, `lumen-search`. Plus C++ `shared_module` Wayfire plugins (liblumen-ext/extensions only on branch `extensions`) under `wayfire-plugins/`, each behind a `with_<name>` option. `add_languages('cpp')` is pulled in lazily only when a plugin option is on, so the Vala-only tree builds without Wayfire/C++ headers.

Options (`meson_options.txt`; booleans default `true`):

| Option | Effect |
|---|---|
| `with_panel_peek` | Compiles `lumen-panel/src/peek_ipc.vala` + `gio-unix` + defines `PANEL_PEEK`. Off ⇒ panel with zero Wayfire coupling. |
| `with_{desktop,curtain,slide,zoom,fly}_peek`, `with_startup_zoom`, `with_night_light`, `with_panel_push`, `with_depth_push` | Build the matching `wayfire-plugins/<name>`. |
| `with_polkit_agent` (feature, `auto`) | Needs `polkit-agent-1` + `polkit-gobject-1`. |
| `with_search` (feature, `auto`) | Needs `tinysparql-3.0`. |
| `with_lockscreen` (feature, `auto`) | Needs `gtk4-session-lock-0`, or `gtk4-layer-shell-0` >= 1.1 (contains the session-lock API; Debian omits the header, vendored in `third_party/gtk4-session-lock/`) + `pam`. |
| `pam_base` (combo, `auto`) | lumen-lockscreen's PAM include: `system-auth` (Fedora/Arch) or `common` (Debian/Ubuntu/openSUSE). |

`auto` features silently skip when a dependency is absent.

### lumen-common source groups

`lumen-common/` is compiled into each binary in groups split only by the libraries they need (a target may carry a few files it never calls): `common_base` (glib/gio + json-glib), `common_gtk` (+ gtk4), `common_system` (+ posix/gio-unix), `common_net` (network + sound backends), `display_ctl_source` (+ wayland/wlhooks). Membership and consumers: top of the root `meson.build`.

`lumen_datadir_c_args` (`-DLUMEN_DATADIR="<prefix>/<datadir>"`) **must** be on the `c_args:` of any target compiling `common_base` — `paths.vala` declares `extern const string LUMEN_DATADIR` and won't link without it.

## Repo-wide invariants

- **Link order:** `gtk4_layer_shell_dep` MUST precede `gtk4_dep` / `gtk4_wayland_dep` / `wayland_dep` (lumen-panel, lumen-drawer), or `gtk_layer_init_for_window()` silently no-ops at runtime. Both also pass `-Wl,--no-as-needed`. See https://github.com/wmww/gtk4-layer-shell/blob/main/linking.md. Same rule for `gtk4_session_lock_dep` (see `lumen-lockscreen/CLAUDE.md`).
- **`junkyard/` is dead code** (old Kickoff, libdrawkit, pre-GTK4 panel, POCs, `lumen-greeter` plan). Not built. Don't edit or cite it.
- **`.claude/worktrees/*` are full stale checkouts.** Exclude `junkyard/` and `.claude/` from repo-wide `find`/`grep`; inside a worktree, edit the worktree path, not the main tree.
- **No `lumen-greeter`.** LumenShell relies on an external login manager (greetd/GDM/SDDM) listing `wayland-sessions/lumenshell.desktop`; lumen-session writes the last session to AccountsService.
- **Config filenames live in `LumenCommon.Paths`, nowhere else.** A new `~/.config/lumen-shell/` file gets a getter there; theme files go through `Paths.theme_file(...)`. Details in `lumen-common/CLAUDE.md`.
- **wlhooks:** never change existing function signatures — add new entry points (`wlhooks/CLAUDE.md`).
- **Wayfire IPC framing** (`LumenCommon.WayfireIpc`): Unix socket from `_WAYFIRE_SOCKET` (fallback `WAYFIRE_SOCKET`), send `[u32 LE length][JSON]` with `{"method":"<plugin>/<verb>","data":{}}`. Reply read best-effort, not parsed. Silent no-op if the env var is unset — the session's `[autostart]` imports `WAYFIRE_SOCKET` into the systemd user env, so `lumen@*.service` units get it. Needs Wayfire's `ipc` plugin in `core/plugins`.
- **Security:** never log lumen-lockscreen's password buffer; notification content only at `debug()`. See those components' docs.
- **`CcStyle` colours: never `static` fields initialised by calls** (class_init never runs) — see `lumen-panel/CLAUDE.md`.
- Vala `Object` is ambiguous with `using Json;`: spell `GLib.Object`.
- `Gtk.EventControllerKey` on a window: `((Gtk.Widget) win).add_controller(...)` to disambiguate from `ShortcutManager.add_controller`.
- SVG `stroke="currentColor"` isn't honored by GTK4 for non-symbolic images. Recolourable icons (lumen-panel): write `url(#gpa:foreground) #ffffff` and load as a `Gtk.Svg` paintable (GTK ≥ 4.22) so `Gtk.Image` tints with CSS `color` — see `lumen-panel/CLAUDE.md`. Elsewhere hard-code `#ffffff`.
