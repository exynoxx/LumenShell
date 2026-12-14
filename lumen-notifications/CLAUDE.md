# lumen-notifications

`org.freedesktop.Notifications` server: top-right banner stack, click-to-dismiss, slide/fade, "Clear all" past a threshold. Theme: `LUMEN_NOTIFICATIONS_THEME_FILE` → `~/.config/lumen-shell/notifications.json` → in-code defaults (`src/theme.vala`).

## DBus
GApplication id `org.lumenshell.Notifications` (NON_UNIQUE; `activated` guards single init); owns `org.freedesktop.Notifications` at `/org/freedesktop/Notifications` (`--bus-name`/`--bus-path` override).
- `Notify` → u32 id, `CloseNotification`, `GetCapabilities` → `body, body-markup, actions, icon-static`, `GetServerInformation` → (`lumen-notifications`, `LumenShell`, `0.1`, `1.2`).
- Signals `NotificationClosed(id, reason)`, `ActionInvoked(id, key)`. Hints read: `image-path`/`image_path`, `urgency` (byte; only `2` = critical matters).
- `org.lumenshell.Notifications1` at `/org/lumenshell/Notifications`, same connection/name (`LumenNotificationsService`): property `DoNotDisturb` (b, rw). **Vala doesn't emit `PropertiesChanged` for server properties** — `NotifApp.emit_dnd_changed()` does it from `notify`. Under a foreign daemon (mako/dunst) the interface is absent; the panel greys its tile.

## Do Not Disturb
- On: notifications are still stored, numbered, expired, closable and replaceable — only the banner is skipped (`NotifApp.show_banner`). Critical ones still show. Banners already on screen stay.
- A replace of a suppressed id has no banner, so `notification_updated` falls back to `show_banner` (the replacement may be critical, or DND may be off by now). **`get_banner()` is nullable** — the store and the stack no longer close together.
- Persisted as a flag file `$XDG_RUNTIME_DIR/lumen-notifications-dnd` (exists = on): survives a daemon restart, not a logout. Not in `Paths` (runtime state, not config).
- No auto-DND during screen share (would need PipeWire polling).

## Quirks
- **Notification content logged at `debug()` only** — user data, never on by default; other log lines carry ids/paths/errors only.
- Quits if `GtkLayerShell.is_supported()` is false. Layer TOP, `KeyboardMode.NONE`, anchored TOP+RIGHT (grows down).
- `expire_timeout`: 0 → never, <0 → `expire.default-ms` (5000), >0 → as given. Critical never expires regardless. `replaces_id` updates in place.
- `stack.vala`: each banner in a `Gtk.Revealer` (`CROSSFADE` for fade style, else `SLIDE_RIGHT`), dropped when `child-revealed` goes false — no hand-rolled animation. **`by_id` holds only active banners; removed on dismiss to avoid double-fire.** `cascade_dismiss()` staggers by `dismiss.cascade-ms`. "Clear all" iff `active_count > clear_threshold`.
- `banner.vala` icon order: `image_path` → `app_icon` → absolute path → `file://` → theme. Actions `[key,label,…]`; `"default"` = whole-card click.
- Body markup goes through the Pango sanitizer in `utils.vala`.
