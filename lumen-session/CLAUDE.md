# lumen-session

Headless (no GTK) session daemon. Job: **display-profile restore** — own `wl_display` (`$WAYLAND_DISPLAY ?? "wayland-0"`), wlr-output-management via wlhooks, re-applies the saved layout whose EDID identity set matches the connected outputs (store + participants: lumen-common/CLAUDE.md). Runs as a systemd user service under `lumenshell-session.target`; Wayfire's autostart line imports the env (incl. `WAYLAND_DISPLAY`) into systemd and starts the target **before** lumen-session runs, so it no longer does that itself. Its SET-keyed profile is authoritative for multi-monitor and runs after Wayfire's per-connector `[output:NAME]`.

- `session_bootstrap()`: only `AccountsClient.set_current_session("lumenshell")`, **only if `XDG_CURRENT_DESKTOP == "LumenShell"`** so a dev-run under another DE doesn't clobber the real last-session (this is the greeter's old duty).
- `do_restore()` reads heads via the shared `DisplayCtl.read_heads()` and builds a desired state for **every** head (the protocol errors on an unconfigured head): profile state (missing `scale` ⇒ current), else live state → lid override → never-all-black fallback (`DisplayProfileStore.pick_fallback`: internal panel at preferred mode, externals instead if the lid is shut, all heads if no internal) → apply only if it differs from live. Lid and hotplug both go through it, so they can't fight.
- Lid: **UPower `LidIsClosed`** PropertiesChanged (logind's `LidClosed` isn't relied on to emit; gsd-power uses UPower too). Closed with an external present ⇒ internal off. Opened ⇒ restore; with no profile the internal is re-enabled at the right logical edge of the enabled heads (flag `reenable_internal`, so a plain hotplug never overrides a Win+P "external only"). Undocked lid-close suspend is logind's. No UPower ⇒ lid treated open.
- wl fd watched via `IOChannel` → `output_mgmt_dispatch()`; `output_mgmt_register_outputs_changed`.
- **Apply→done→apply loop guard lives in wlhooks** (callback fires only on connector-SET change), not here.
- **Each restore is deferred to `Idle.add`** so `config_apply`'s synchronous roundtrip never reenters inside the fd-dispatch callback.
- Never applies a config enabling zero outputs.
- No Wayland ⇒ exit 1 (`Restart=on-failure` retries). No wlr-output-management ⇒ exit **0** (permanent; no restart loop).
