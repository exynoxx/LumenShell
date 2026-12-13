# lumen-notifications

`org.freedesktop.Notifications` server: top-right banner stack, click-to-dismiss, slide/fade, "Clear all" past a threshold. Theme: `LUMEN_NOTIFICATIONS_THEME_FILE` → `~/.config/lumen-shell/notifications.json` → in-code defaults (`src/theme.vala`).

## DBus
GApplication id `org.lumenshell.Notifications` (NON_UNIQUE; `activated` guards single init); owns `org.freedesktop.Notifications` at `/org/freedesktop/Notifications` (`--bus-name`/`--bus-path` override).
- `Notify` → u32 id, `CloseNotification`, `GetCapabilities` → `body, body-markup, actions, icon-static`, `GetServerInformation` → (`lumen-notifications`, `LumenShell`, `0.1`, `1.2`).
- Signals `NotificationClosed(id, reason)`, `ActionInvoked(id, key)`. Hint read: `image-path`/`image_path`. **No urgency handling** (nothing rendered it; removed).

## Quirks
- **Notification content logged at `debug()` only** — user data, never on by default; other log lines carry ids/paths/errors only.
- Quits if `GtkLayerShell.is_supported()` is false. Layer TOP, `KeyboardMode.NONE`, anchored TOP+RIGHT (grows down).
- `expire_timeout`: 0 → never, <0 → `expire.default-ms` (5000), >0 → as given. `replaces_id` updates in place.
- `stack.vala`: each banner in a `Gtk.Revealer` (`CROSSFADE` for fade style, else `SLIDE_RIGHT`), dropped when `child-revealed` goes false — no hand-rolled animation. **`by_id` holds only active banners; removed on dismiss to avoid double-fire.** `cascade_dismiss()` staggers by `dismiss.cascade-ms`. "Clear all" iff `active_count > clear_threshold`.
- `banner.vala` icon order: `image_path` → `app_icon` → absolute path → `file://` → theme. Actions `[key,label,…]`; `"default"` = whole-card click.
- Body markup goes through the Pango sanitizer in `utils.vala`.
