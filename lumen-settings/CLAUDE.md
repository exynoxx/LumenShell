# lumen-settings

GTK4/Adwaita config app (`SettingsApp : Adw.Application`, id `org.lumenshell.Settings`), normal XDG window, `Adw.NavigationSplitView` with a `ToolbarView`+`HeaderBar` per side. Pages implement `SettingsPage` (`page.vala`), registered by group in `main.vala`; `build()` returns an `Adw.PreferencesPage`. Colour scheme follows `theme.mode` (FORCE_DARK unless `"light"`) via `Theme.install()`, which re-runs live and swaps its CSS provider. Display-profile store / AccountsService / backends: see `lumen-common/CLAUDE.md`.

## Restart

Writes `~/.config/lumen-shell/` files, then restarts the page's `restart_target()` (Restart button `pack_end`ed in the *content* header, shown only if non-null): `sh -c 'pkill -x <comm>; sleep 0.3; setsid -f <target>'`. `<comm>` = target **truncated to 15 chars** — `pkill -x` matches kernel `comm` (capped at 15), so `lumen-lockscreen`/`lumen-notifications` otherwise never match and the old daemon survives.

## IniStore (`stores/ini_store.vala`, GLib.KeyFile, KEEP_COMMENTS|KEEP_TRANSLATIONS)

- **Normalised retry:** KeyFile rejects ordinary `wayfire.ini` content, so on load error every line that isn't blank / `#`-comment / `[group]` / in-group `key=value` is `#`-prefixed and reloaded from data (`;` comments, `=`-less lines, pre-group keys become comments and survive save).
- **`writable` flag:** if even the normalised copy fails, `save()` warns and **refuses to write** — KeyFile would emit only the parsed fragment, truncating the user's file.

## Wayfire (`src/wayfire/`, `WITH_WAYFIRE_CONFIG`, auto when libxml-2.0 found)

- **`Wayfire.PluginList` is the single `[core] plugins` editor** (space-separated, order preserved, deduped). Drawer page (curtain vs slide) and Panel page (panel-push) delegate to it, never write the key themselves. It **always `reload()`s first**: several pages hold their own `IniStore` from the same startup snapshot, so without it a toggle writes back a stale list.
- Metadata from `/usr/share/wayfire/metadata/*.xml`; sections without metadata get `generic_section_page`. Master-detail is an `Adw.NavigationView` of pushed `NavigationPage`s each with own `HeaderBar`.

## Pages / rows

- Power page system group (`stores/power_sys.vala`, `PowerSys`): **TLP installed** (`/etc/tlp.conf` or `tlp` on PATH) → "TLP" group editing `TLP_DEFAULT_MODE`/`TLP_PERSISTENT_DEFAULT`, `CPU_ENERGY_PERF_POLICY_ON_AC/_BAT`, `PLATFORM_PROFILE_ON_AC/_BAT`, `START/STOP_CHARGE_THRESH_BAT0` (start 0 = placeholder; TLP rejects a lone threshold). Read order = TLP's: `/etc/tlp.d/*.conf` lexical, then `/etc/tlp.conf` **last (it overrides drop-ins)**; keys set after our drop-in are flagged "overridden". Apply = one pkexec writing `/etc/tlp.d/50-lumenshell.conf` atomically (only our keys) + `tlp start`. **No TLP** (Plasma/PowerDevil equivalent) → ppd/tuned-ppd `ActiveProfile` over DBus (no prompt) + sysfs `charge_control_{start,end}_threshold` via pkexec, persisted by `/etc/udev/rules.d/90-lumenshell-charge-limit.rules` (removed when off). Root writes are fixed `/bin/sh -c` scripts; user values only as validated argv/stdin (`tlp_valid` whitelists keys + values) — never put user text in the script. Apply buttons batch changes so spin steps don't prompt per step.
- `pages/input_common.vala`: `SettingsRows` (abstract read/write × string/int/bool + shared row builders), backends `JsonRows`, `IniRows`, `InputSection : IniRows`. Pick a backend, don't hand-roll row plumbing.
- Rows that apply to only some values of a `ComboRow`: `combo.show_only_for(row, { "value", ... })`, not a subtitle note. (Drawer: slide direction ← reveal style; Panel: auto-hide opacity ← mode.)
- Users page: display language = AccountsService `SetLanguage` (GDM turns it into `LANG`); formats = `LC_*` in `Paths.formats_env_conf()` (environment.d) because GDM imports the systemd user env and never sources profile.d — Fedora's `~/.i18n` is dead. Default apps mirror GNOME Settings (one content type + globs over the app's `get_supported_types()`). **No password row:** `SetPassword` needs auth_admin + a pre-crypted hash that bypasses PAM quality checks and the keyring; the only alternative is scraping passwd via a pty.
- Display page **Scale** row per screen: "Automatic (N%)" (lumen-session's EDID pick, `OutputInfo.auto_scale`) or a fixed percent (values are percent ints, no locale decimals). A fixed value is the per-screen override, saved on Keep via `DisplayProfileStore.set_scale_override(identity, …)` and honoured by lumen-session for that screen in every set. A scale change repacks the screens left to right.
- Display page writes `display-profiles.json` (on "Keep", incl. scale) and per-connector `wayfire.ini [output:NAME]`; output client is wlr-output-management via wlhooks on GTK's wl_display. **Never persists `mode=off` for an internal panel** (and drops a stale one): per-connector `off` survives undocking and boots the laptop black; set-keyed profiles cover it. Arranger geometry (`OutputInfo.eff_width/height`) is logical (÷ scale).
- Panel page splits one RGB into "normal"/"auto-hide" opacity sliders → `panel.background` / `panel.autohide-background`.
- Search page restarts lumen-search (reads config only at startup).
- `Adw.EntryRow` has no subtitle — entry hints go in tooltips.
- Wallpaper page **Appearance** (Dark/Light): merges the preset from `src/res/theme-presets.json` (`{"dark"|"light": {"theme"|"osd"|"notifications": {key: colour}}}` → `theme.json`/`osd.json`/`notifications.json`; add a group name in `apply_mode()` for a new file) and writes `theme.mode` + `theme.apply-system` to theme.json, then re-installs its own theme and restarts lumen-panel, lumen-osd, lumen-notifications (`SettingsWindow.restart()`; lockscreen/polkit reload on show). "Apply to other apps" sets `org.gnome.desktop.interface color-scheme` (skipped if the schema is absent); off leaves it untouched.
- `JsonStore.save()` merges onto the file as it is now (only keys set since the last save win), so pages with stale snapshots of the same file don't undo each other.
- Theme: `Paths.theme_file("LUMEN_SETTINGS_THEME_FILE", "theme.json", "lumen-settings/default-settings-theme.json")`; colour keys → `@define-color` (dots/hyphens → underscores). The user copy is the shell-wide `theme.json` the Panel page also edits.
