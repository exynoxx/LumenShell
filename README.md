### Work in progress!!

# Introduction
LumenShell is a ChromeOS-inspired desktop shell for Wayland. It uses Wayfire as compositor and a collection of small `gtk4-layer-shell` apps written in Vala, plus a family of C++ Wayfire plugins — all built from a single Meson tree. Graphics are rendered with the Gtk scene graph kit (GSK) and are hardware-accelerated.

# Show case
<table align="center">
  <tr>
    <td colspan="2" align="center">
      <img src="docs/shots/desktop.png" width="760"><br>
      <sub>desktop - lumen-settings, panel and tray</sub>
    </td>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <img src="docs/shots/drawer.png" width="760"><br>
      <sub>app drawer - revealed</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/shots/control-center.png" width="360"><br>
      <sub>control center — expanded tray</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/shots/osd-brightness.png" width="300"><br>
      <sub>osd — brightness</sub>
      <br><br>
      <img src="docs/shots/osd-volume.png" width="80"><br>
      <sub>osd — in vertical position</sub>
    </td>
  </tr>
  <tr>
    <td align="center">
      <img src="docs/shots/panel-apps.png" width="340"><br>
      <sub>panel</sub>
    </td>
    <td align="center">
      <img src="docs/shots/panel-apps-active.png" width="340"><br>
      <sub>panel — in different style</sub>
    </td>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <img src="docs/shots/panel-tray.png" width="420"><br>
      <sub>panel — tray area</sub>
    </td>
  </tr>
 
</table>

# What's in the repo

The Vala binaries are independent processes; they coordinate through DBus, Wayfire IPC, and shared config files under `~/.config/lumen-shell/` — there is no shared in-process state.

## Shell apps (GTK4 / Vala)

- **`lumen-panel`** — bottom (or top) bar. Left half lists running/pinned app windows; right half is a floating tray area (system tray, WiFi, Bluetooth, Battery, Sound, Clock, Exit) that expands into control center like view
- **`lumen-drawer`** — always-open, bottom-layer app drawer (search bar + paginated tile grid). Hidden by default. it is revealed by a Wayfire peek plugin.
- **`lumen-osd`** — DBus-driven on-screen display pill (volume, brightness, mic, caps-lock, display, custom). Also self-watches sysfs for hardware key changes.
- **`lumen-notifications`** — `org.freedesktop.Notifications` server. Top-right banner stack with click-to-dismiss and "Clear all".
- **`lumen-lockscreen`** — invisible-until-locked daemon. Locks the session via `ext-session-lock-v1`, authenticates with PAM, respects logind lock/sleep, and auto-locks on idle. macOS-style blurred-desktop card. *(Built only when `gtk4-session-lock` + `pam` are present.)*
- **`lumen-session`** — headless session daemon. Re-applies a remembered monitor layout on output hotplug via `wlr-output-management-v1`.
- **`lumen-settings`** — GTK4/Adwaita config app. Edits the shared config files and restarts the affected binary.
- **`lumen-search`** — Spotlight-style launcher and file search over the LocalSearch index (Win+Space). *(Built only when `tinysparql` is present.)*
- **`lumen-polkit-agent`** — polkit authentication agent (password prompt for `pkexec` and friends). *(Built only when the polkit agent libraries are present.)*

## Command-line helpers

- **`lumen-osdctl`** — CLI to trigger OSD events (volume/brightness/mic/caps-lock/custom, plus Win+P display-mode switching).
- **`lumen-lockctl`** — CLI to lock/unlock/query the lock screen over DBus. *(Built alongside `lumen-lockscreen`.)*

## Wayfire plugins (C++)

C++ `shared_module`s, each gated by a Meson option. IPC verbs are exposed through Wayfire's `ipc` plugin.

- **`wayfire-desktop-peek`** — slides workspace windows toward the corners to peek the desktop (Win+D).
- **`wayfire-curtain-peek`** — freezes a screenshot and splits it apart like curtains to reveal the live desktop grid (Win+S).
- **`wayfire-slide-peek`** — slides the foreground off one edge while the desktop grid slides in from the opposite edge.
- **`wayfire-zoom-peek`** — Launchpad-style: the desktop grid zooms down from above while the desktop behind it blurs.
- **`wayfire-fly-peek`** — the desktop fades into a blur while the drawer's icons fly in from the screen edges.
- **`wayfire-startup-zoom`** — one-shot zoom-from-center of all initial views on boot.
- **`wayfire-panel-push`** — slides the foreground off one edge to expose an auto-hidden panel.
- **`wayfire-night-light`** — warm colour-temperature tint over the whole screen (toggled from the Control Center).

## Support library

- **`wlhooks`** — Wayland helper library in C. Implements several Wayland protocols on GTK's existing `wl_display`: foreign-toplevel-management (open-window info), wlr-output-management, ext-idle-notify and idle-inhibit.

# Build & install

### Distro support

| Distro | Shell | Wayfire plugins | Lockscreen |
|---|---|---|---|
| Fedora 44 | ✅ | ✅ | ✅ |
| Ubuntu 26.04 | ✅ | ✅ | ✅ |
| Ubuntu 24.04 | ❌ | ❌ | ❌ |
| Debian 13 | ✅ | ❌ | ❌ |
| Arch | ✅ | ❌ | ✅ |
| openSUSE TW | ✅ | ❌ | ✅? |

Plugins need Wayfire 0.10 + wlroots 0.19; elsewhere, configure with the plugin options off.

### 1. Install dependencies

A helper script covers Fedora, Ubuntu/Debian and Arch:

```sh
python3 install_dependencies.py
```

### 2. Configure, build, install

```sh
meson setup build
meson compile -C build
sudo meson install -C build
```

Useful options:

- `-Dwith_desktop_peek=false` — skip a C++ Wayfire plugin if you don't have Wayfire dev headers. The same applies to `with_curtain_peek`, `with_slide_peek`, `with_zoom_peek`, `with_fly_peek`, `with_panel_push`, `with_night_light` and `with_startup_zoom`.
- `-Dwith_panel_peek=false` — build a standalone panel with no Wayfire coupling.
- `-Dwith_lockscreen=disabled` — skip the lock screen (otherwise built automatically when `gtk4-layer-shell` >= 1.1 + `pam` are available).
- `-Dwith_search=disabled` / `-Dwith_polkit_agent=disabled` — likewise for search and the polkit agent.
- `--prefix=$HOME/.local` — install to your home instead of the system (dev only: display managers and systemd don't look there for the session file and `lumen@.service`).

### 3. Log in

Pick **LumenShell** in your login manager (GDM, SDDM, greetd). On first login `start-lumenshell` copies the default Wayfire config to `~/.config/lumen-shell/wayfire.ini`; edit that file, not `~/.config/wayfire.ini`. Keyboard, mouse and monitor sections are carried over from an existing `~/.config/wayfire.ini`; custom shortcuts are not. Each component runs as a systemd user service with restart on crash:

```sh
systemctl --user status 'lumen@*'
journalctl --user -u 'lumen@panel' -f
```

### 4. Run from the build tree (dev)

`meson devenv` exports the `LUMEN_*` resource/theme variables and pins the GSK renderer, so build-tree binaries find their themes and resources without installing:

```sh
meson devenv -C build ./lumen-panel
```

Or drop into a subshell with `./build` on `PATH`:

```sh
meson devenv -C build
lumen-panel
```

### License
GNU General Public License v3.0
