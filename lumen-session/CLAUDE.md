# lumen-session

Headless (no GTK) session daemon. Job: **display-profile restore** — own `wl_display` (`$WAYLAND_DISPLAY ?? "wayland-0"`), wlr-output-management via wlhooks, re-applies the saved layout whose EDID identity set matches the connected outputs (store + participants: lumen-common/CLAUDE.md). Must be a Wayfire child (`[autostart]` `session_daemon = lumen-session`). Its SET-keyed profile is authoritative for multi-monitor and runs after Wayfire's per-connector `[output:NAME]`.

- `session_bootstrap()`: best-effort `systemctl --user import-environment` + `dbus-update-activation-environment --systemd` (WAYLAND_DISPLAY, XDG_CURRENT_DESKTOP, XDG_SESSION_TYPE, XDG_SESSION_DESKTOP) + start `lumenshell-session.target` — nothing else does this under Wayfire, so xdg-desktop-portal (Requisite=graphical-session.target) would never start. Then `AccountsClient.set_current_session("lumenshell")` **only if `XDG_CURRENT_DESKTOP == "LumenShell"`** so a dev-run under another DE doesn't clobber the real last-session (this is the greeter's old duty).
- wl fd watched via `IOChannel` → `output_mgmt_dispatch()`; `output_mgmt_register_outputs_changed`.
- **Apply→done→apply loop guard lives in wlhooks** (callback fires only on connector-SET change), not here.
- **Each restore is deferred to `Idle.add`** so `config_apply`'s synchronous roundtrip never reenters inside the fd-dispatch callback.
- Never applies a config enabling zero outputs.
- Fail-soft: no Wayland / no wlr-output-management ⇒ warn, exit non-zero (harmless dev-runs).
