# LumenShell code audit — nonsensical / indirect constructions

Date: 2026-11-07. Scope: the whole tree except `junkyard/` and `.claude/`. The review was read-only.

Five parallel reviewers each covered one area. They grepped for callers before calling anything unused or single-caller. Line savings are rough.

Tags:
- `delete`: dead code
- `stdlib`: a hand-rolled version of something the stdlib provides
- `native`: something the platform or library already does
- `yagni`: an abstraction with only one user
- `shrink`: same logic, fewer lines

**Summary:** there is very little try/catch for no reason. Most of the waste is copy-paste duplication and thin delegating wrappers.

**net: about −2,100 lines if lumen-desktop is moved out (about −1,700 without that), and −1 dependency (Gee in lumen-panel).**

---

## Wayfire plugins (~900 lines of duplication)

1. `shrink` The open/close state machine is copied into 5 plugins: the 4-state enum, the `activation` struct, `on_toggle`/`on_dismiss`, `ipc_toggle`/`start`/`stop`, `on_frame`, `start_restore`/`start_close`, and the tail of `hard_reset`. Make it one base class in `common/` next to `ipc_plugin_t`, with virtual `begin()`/`apply(p)`/`teardown()`. ~300
   [desktop-peek.cpp:61-167,249-265; panel-push.cpp:65-198,275-291; curtain-peek.cpp:387-626; slide-peek.cpp:129-372; zoom-peek.cpp:151-358]
2. `shrink` The drawer-view helpers (`is_/find_/set_*_visible`, `focus_desktop`, `on_view_mapped/unmapped`, init/fini restore) exist 3 times. Curtain and slide each copy them a second time for `widget_view`. Make one `common/` helper keyed by app-id. ~180
   [curtain-peek.cpp:421-449,639-723; slide-peek.cpp:166-195,392-476; zoom-peek.cpp:183-207,385-430]
3. **[PARTLY DONE `5038d37`: root loops over the options; per-plugin `meson.build` files kept on purpose — self-contained plugins overrule dedup. Won't do.]** `shrink` The 7 per-plugin `meson.build` files (187 lines) differ only in the plugin name, and the root has 7 `if/subdir` blocks plus an `or` chain. Replace them with one `wayfire-plugins/meson.build` that loops over `[name, option]` pairs. ~150
   [wayfire-plugins/*/meson.build, meson.build:642-680]
4. `native` The `/tmp/wayfire-*.log` logger (`peek_log`/`push_log`/`curtain_log`/`slide_log`/`zoom_log`) is copied 5 times. Wayfire's `LOGD`/`LOGI` (`<wayfire/util/log.hpp>`) already do this. ~95
   [desktop-peek.cpp:29-49, panel-push.cpp:29-49, curtain-peek.cpp:32-52, slide-peek.cpp:34-54, zoom-peek.cpp:34-54]
5. `shrink` 5 scene-node classes repeat the same boilerplate (`simple_render_instance_t` subclass, `gen_render_instances`, `stringify`, `get_bounding_box`). Use one `common/` template that takes a render lambda. ~80
   [curtain-peek.cpp:56-98,216-369; slide-peek.cpp:59-116; zoom-peek.cpp:65-132; night-light.cpp:77-164]
6. `shrink` The tracked-view-transformer container is copied 3 times: `tracked_t`, track, `drop_view`, clear. Move it to `common/`. ~80
   [desktop-peek.cpp:64-72,215-231,284-318; panel-push.cpp:73-80,206-235,315-342; startup-zoom.cpp:36-43,115-237]
7. `shrink` `capture_output()` is the same in 3 plugins apart from the background alpha and which layers are disabled. Make it one `common/` function that takes those two as parameters. ~55
   [curtain-peek.cpp:735-765, slide-peek.cpp:487-518, zoom-peek.cpp:434-478]
8. `shrink` night-light copies the register/unregister verb triple by hand from `ipc_wrapper.hpp`. Add a fan-out-to-all-outputs mode to `ipc_plugin_t`. ~15
   [night-light.cpp:305-360]
9. `shrink` Several plugins clamp option values that wf-config already clamps to the metadata `<min>`/`<max>`, and curtain clamps them a second time in `render()`. ~15
   [desktop-peek.cpp:182, panel-push.cpp:247, curtain-peek.cpp:275-277,564,596, zoom-peek.cpp:314,367,486, startup-zoom.cpp:94,164]
10. `shrink` In startup-zoom, `fini()` repeats `finish()` line for line. ~12
    [startup-zoom.cpp:97-112 vs 239-261]
11. `delete` In night-light, `ipc_toggle()` is never called and `init() override {}` is empty. ~7
    [night-light.cpp:209-211,255-259]
12. `shrink` Redundant checks and temporaries:
    - `!view->is_mapped()` after `WSET_MAPPED_ONLY`.
    - `!t->tr` checks, though `tr` is always set.
    - The `captured = view` copies.
    - The duplicate state guard in `start_restore`/`start_close`.
    - The `apply_progress(1.0/0.0)` call after an animation has already finished.
    - The "defensive" wallpaper re-enable in slide-peek.
    - `seam_x` add-then-subtract in curtain-peek.
    - Two consecutive `if (state != IDLE)` blocks in zoom-peek.
    - `curtain_gl_t` and `night_tint_gl_t` are the same struct.

    ~45

## Parked code

13. **[DONE: lumen-desktop removed in `3e82af5`; `widget_app_id`/`widget_view` leftovers removed in `4095c11`]** `delete` lumen-desktop is ~1,870 lines behind `if false` in meson. The `widget_app_id` option and `widget_view` code in curtain and slide (~50 lines with the XML) serve only it. Move it to `junkyard/`, or keep it parked knowingly.

## lumen-common / lumen-session / lumen-osdctl / lumen-lockctl (~330 lines)

14. `shrink` `PactlClient` has five sink/source method pairs that differ only in kind and target: `query_volume_percent`, `query_muted`, `set_volume`, `set_muted`, `toggle_mute`. The clamp in `set_volume` repeats one SoundService already does. ~35
    [lumen-common/sound_pactl.vala:228-310]
15. `shrink` osdctl `Backends` has 10 public one-line wrappers. `query_sink` and `query_source` are copies, and `set_sync` wraps `run_capture`. ~40
    [lumen-osdctl/src/backends.vala:12,53-99,122-133]
16. `native` `DbusCli.name_has_owner` and the `Bus.get_sync` blocks in both CLIs only ask "is the daemon running?". The proxies already use `DO_NOT_AUTO_START`, so `((DBusProxy) proxy).g_name_owner == null` answers it. Delete `dbus_cli.vala` and the `dbus_cli_source` group. ~35
    [lumen-common/dbus_cli.vala, lumen-osdctl/src/main.vala:18-31, lumen-lockctl/src/main.vala:12-25]
17. `shrink` In osdctl main, `handle_pactl_sink`/`handle_pactl_source` are identical, and `handle_brightness` contains two copies of the same switch. ~20
    [lumen-osdctl/src/main.vala:89-140]
18. `shrink` `RadioState` keeps static fields that are wiped and re-read on every call, wraps `path()`, and calls `DirUtils.create_with_parents` instead of `Paths.ensure_dir()`. ~25
    [lumen-common/radio_state.vala:7-86]
19. `shrink` The live heads → `identity_for` → `disambiguate` → parallel-arrays sequence is hand-written 3 times. Add `DisplayProfileStore.live_identities(out conns)`. ~20
    [lumen-session/src/main.vala:105-114, lumen-common/display_ctl.vala:111-137, lumen-settings/src/pages/display_page.vala:325-337]
20. `shrink` WifiService `connect_to`/`connect_to_hidden` share the same 15-line thread/Idle body, and NmcliClient `connect_hidden` repeats the argv building. ~20
    [lumen-common/wifi_service.vala:121-136,181-196, nmcli.vala:240-259]
21. `delete` `BtDevice` is `BtDeviceDetails` minus `bonded`, and it is copied field by field. Keep one class. ~15
    [lumen-common/btctl.vala:3-28,159-160]
22. `stdlib` `WayfireIpc` packs and unpacks the u32 LE length by hand. Use `DataOutputStream`/`DataInputStream` with `LITTLE_ENDIAN`. It is an all-static class but derives from `GLib.Object`, and `socket_path()` has no outside caller. ~12
    [lumen-common/wayfire_ipc.vala:6,33-60]
23. `yagni` `Proc.run_capture`'s `env` parameter has two callers, and both pass `LC_ALL=C`. Hardcode it and drop the parameter. ~10
    [lumen-common/proc.vala:14-36]
24. `shrink` `LogindBridge.take_delay_inhibitor` and `set_idle_inhibited` repeat the same Inhibit + UnixFDList block. ~10
    [lumen-common/logind.vala:85-124]
25. `shrink` `SoundService.refresh` copies 9 fields into `new_*` temporaries only to capture them. Capture `st` directly. ~9
    [lumen-common/sound_service.vala:122-130]
26. `delete` In lumen-session, the `conn_for` HashTable and the `configured` GenericSet are redundant because the arrays are index-aligned. ~8
    [lumen-session/src/main.vala:112-114,132-139]
27. `shrink` lumen-lockctl has 3 identical connect/null-check/try blocks, and osdctl's `send_show`/`send_begin_picker` repeat the same skeleton. ~14
    [lumen-lockctl/src/main.vala:42-66, lumen-osdctl/src/main.vala:47-66]
28. `shrink` NmcliClient has four copies of the same `device_table()` scan. ~8
    [lumen-common/nmcli.vala:128-150]
29. `delete` In `DisplayCtl.enumerate`, the `identity_for("", …)` result is always overwritten and the `by_name` HashTable isn't needed. `apply` and `cycle` duplicate the no-outputs check. ~9
    [lumen-common/display_ctl.vala:111-128,291-316]
30. `shrink` `DisplayProfileStore.set_key_for` builds a throwaway profile only to call `set_key()`. `path()` is a wrapper, and `load()` has 7 `has_member ? get : d` ternaries where `get_*_member_with_default` would do. ~11
    [lumen-common/display_profiles.vala:24-36,62-66,83-109]
31. `stdlib` `DiagLog.field_string` appends one byte at a time; use `((string) fld.value).ndup(fld.length)`. `spawn_detached` calls `close_pid` without `DO_NOT_REAP_CHILD`, which does nothing; use `Subprocess.newv`. lumen-session `run_best_effort` runs `Shell.parse_argv` on literals it built itself. The `session_id == ""` guard in `AccountsClient` can never fire. ~12
    [lumen-common/diaglog.vala:61-68, proc.vala:39-46, lumen-session/src/main.vala:63-77, lumen-common/accounts.vala:78]

## lumen-settings (~210 lines)

32. `shrink` The wayfire.ini reload → `set_value` → save sequence is hand-written in 9 places. Add one `IniStore.update(section, key, value)` plus a remove variant. ~20
    [stores/ini_store.vala:22, pages/keyboard_page.vala:87,137,148, wayfire/plugin_page.vala:19,176,199, pages/panel_page.vala:57,275,285, pages/power_page.vala:46, wayfire/generic_section_page.vala:54,68,100]
33. `shrink` `PluginPage` re-implements the `IniRows` parsers, `put`, and the row wiring. Make it extend `IniRows`. `next_tail()` is copied verbatim from `KeyboardPage`. ~30
    [wayfire/plugin_page.vala:19-23,72-147,269-290, pages/keyboard_page.vala:155-165]
34. `stdlib` `Metadata.parse_type` is a 15-case switch over strings that Vala already provides as the enum's own nick strings. Use `EnumClass.get_value_by_nick`. ~15
    [wayfire/metadata.vala:43-59]
35. `shrink` PowerPage builds its switch and spin rows by hand when the `IniRows` helpers already exist. ~15
    [pages/power_page.vala:21-53]
36. `delete` `OutputMode` stores refresh as a double and converts it back to millihertz 3 times. The fallback in `OutputInfo.clone()` can never run. ~12
    [stores/output_manager.vala:8-25,100-108]
37. `delete` In WayfirePluginsPage, `row_map` plus `on_row_activated` only map a row back to a name its closure already holds. `is_enabled` and `set_enabled` are one-line wrappers. ~12
    [wayfire/wayfire_pages.vala:63,172,193,204,212,234-236,251-257]
38. `shrink` DisplayPage has several dead bits:
    - `if (size > 0) sel = 0` does nothing, since `sel` is already 0.
    - The null checks can never fire.
    - A child-removal loop clears a holder that only ever holds one group.
    - The 8 transform labels are hand-listed instead of built in a loop.

    ~12
    [pages/display_page.vala:51,133-149,211-221,244]
39. `yagni` `PluginPage` and `GenericSectionPage` implement `SettingsPage` but are never registered, so `id` and `icon_name` are dead. ~10
40. `shrink` The sound page has dead `if (syncing)` guards, the one-line `set_mute_icon`, the one-caller `sink_signature`, and null checks on nullables that are always set. ~14
    [pages/sound_page.vala]
41. `shrink` Metadata `parse_*` sets every field to `""` by hand; use field initializers. ~12
42. `delete` In `OutputManager`, the bool returned by `init()` is ignored, the `initialized` guard is useless, `available()` is a wrapper, and `scale` is only logged. ~10
43. `shrink` PanelPage:
    - It writes the legacy `behavior.auto-hide`, which the panel ignores whenever `behavior.mode` is set.
    - `catalog_has` and `catalog_label` loop over the catalog twice.
    - The Gee `HashSet` can be the `in` operator on the array.

    ~10
44. `native` On the Networking page, `root_widget()` is unnecessary, and the `sorted_*` functions copy their buckets into a third array. ~10
45. `delete` `WayfirePages` is a one-method class, `InputSection` is a subclass that only binds constructor arguments, and `string.joinv` can replace the `StringBuilder` join loop. ~18
46. `shrink` Small leftovers:
    - `VariantBuilder` builds a constant `as`; `new Variant.strv()` does it in one call.
    - DisplayArranger overrides `get_request_mode` with the default it would get anyway, and sets `height_request` to what `measure()` already returns.
    - The Sidebar `"__none__"` sentinel never matters.
    - The `accel_*` arrays are duplicated in the Mouse and Touchpad pages.

    ~18

## lumen-panel (~250 lines, −1 dependency)

47. `yagni` The 4 `*Module` classes only hold a tile that the matching `*Tray` returns as-is. Build the tile inside the Tray. ~45
    [components/{wifi,bluetooth,sound,battery}/*_module.vala]
48. `shrink` `WifiRow` and `BluetoothRow` duplicate constants, fields, controllers, `measure`, and the selection/separator drawing. `CcRow` is an interface with exactly those two implementations. Make it an abstract base widget. ~40
49. `yagni` `TrayRegistry` is a delegate, a boxing class and a HashTable with one consumer. Use a `switch` in `make_tray`. ~20
    [widgets/tray_registry.vala, main.vala:56-63,88]
50. `delete` `PeekIpc` is four static one-liners, each with one caller. Call `WayfireIpc.send_method` inline. ~20
    [peek_ipc.vala]
51. `shrink` `AppEntry` has a hand-rolled lazy static colour cache. Two instance fields set in the constructor would do. ~15
    [components/app.vala:198-213,225-230]
52. `delete` `CcToggleRow`'s `compact` parameter: both callers pass `true`, so the `!compact` branch never runs. ~10
53. `yagni` PanelConfig fills in a default tray order that `tray_enabled_order()` already fills, and the Gee copy plus the `catalog_has` scan are unnecessary. ~10
54. `shrink` In the SNI code, `activate_item`, `secondary_activate`, `do_scroll` and `show_at` are one-caller wrappers. `lookup_string` is copied verbatim in 2 files, and the host name/own_name code is duplicated. ~15
55. `shrink` `WifiDetail` repeats the reset-password-input block 3 times. ~8
56. `yagni` The `AppMetadata` struct plus `load_app_metadata` exist only to hand a name to one constructor, and the `== ""` check behind it is dead. ~8
57. `shrink` The rows' public properties are only read inside their own class, and `is_connected` is never set from outside. ~8
58. `shrink` `ControlCenter.open()` has a branch that can't run. LumenProgressBar has colour fields nobody sets, and it draws the same "NN%" text the tile already shows. ~14
59. `native` The panel's Gee use is trivial `ArrayList`/`HashMap` in 9 files. Switch to `GenericArray`/`HashTable` and drop the `gee-0.8` dependency.
60. `delete` Small leftovers:
    - The Tray constructors call `refresh_scan(false)` a second time; the detail view already made the call.
    - The `"--"` SSID check tests a value that is never returned.
    - `contains("full")` should be `== "full"`.
    - `TrayBar.applets` keeps alive applets that are already referenced elsewhere.
    - `close_all_windows` copies the list it loops over.
    - `STACK_RECENTER` is just an alias.
    - `parse_active_indicator` has a duplicate `case`.
    - The bool returned by `bind()` is unread.
    - The `FileUtils.get_contents` return check can never be false.

    ~20

## Small binaries: osd, lockscreen, notifications, drawer, polkit-agent, desktop (~335 lines)

61. `yagni` `WidgetRegistry` is a registry with one product (`file-browser`). Use a `switch` in `WidgetHost`. ~40
    [lumen-desktop/src/widget/widget_registry.vala]
62. `yagni` `WidgetSettings.expand_vars` is a hand-rolled `$VAR` expander. The only path is `root`, whose default is `~`. ~28
63. `shrink` The OSD's six-case `apply_position` switch can be data-driven: the top/bottom prefix plus the left/right suffix. ~25
    [lumen-osd/src/window.vala:59-111]
64. `delete` The `utils.vala` one-line `THEME_FILE` wrappers in osd, lockscreen and notifications each have one caller. Inline them. ~25
65. `shrink` `PagedGrid.build_page` and the `SearchResults` constructor build the same grid. ~18
    [lumen-drawer/src/components/pagedgrid.vala:64-100, searchresults.vala:10-41]
66. `yagni` `IdleWatcher` is a class with one caller and an empty `resumed` callback. Fold it into `LockManager`. ~18
    [lumen-lockscreen/src/idle.vala]
67. `shrink` The Selector's relabel branch re-applies identical data, and `Picker.refresh()` rebuilds constant arrays on every keypress. ~18
    [lumen-osd/src/selector.vala:29-84, picker.vala:71-83]
68. `native` The `DismissStyle` enum, `parse()`, `transition_type()` and `transition_ms()` exist only to choose one `Gtk.RevealerTransitionType`. ~18
    [lumen-notifications/src/theme.vala, stack.vala:33-41]
69. `shrink` The lockscreen `ClockWidget` opens its own system-bus `PrepareForSleep` subscription with two empty catches, although `LogindBridge.prepare_for_sleep` already exists. ~12
    [lumen-lockscreen/src/widgets/clock.vala:36-53]
70. `shrink` The polkit agent converts the identity list to an array twice and repeats the same css-class swap in 3 status setters. ~12
71. `delete` `NotificationManager.has()` guards a `close()` that already returns early on unknown ids. ~8
72. `stdlib` A hand-rolled `contains(GenericArray, m)` appears in two binaries. Use `GenericArray.find()`. ~8
    [lumen-osd/src/window_group.vala:92-96, lumen-lockscreen/src/manager.vala:357-361]
73. `delete` Smaller items:
    - The `clear_all_requested` signal is only relayed.
    - `contains()` + `get()` where one `lookup()` does both.
    - The `image-path` lookup is nested ifs.
    - A hand-written clamp where `clamp()` exists.
    - The `activated` flag is dead under `NON_UNIQUE`.
    - The OSD constructor re-hides windows that are created hidden.
    - The lockscreen has unreachable `Gdk.Display` null checks.
    - The drawer has one-line wrappers.
    - `DesktopConfig.config_path()` only wraps a `Paths` getter.
    - `from_spec` accepts shape aliases nobody uses.
    - The `DesktopWidget` properties are never set and could be consts.

    ~60

## wlhooks (~100 lines)

All 28 functions in the vapi are called from live code, so the exported API has no dead entries.

74. `delete` Foreign-toplevel handling is split across 3 files (window_list, wlr_toplevel, toplevel) for the one remaining backend. The split existed for the removed ext backend. ~50
75. `delete` `main.c` idle-notify and idle-inhibit wrappers only forward to same-named internal functions; point the vapi cnames at those. ~30
76. `delete` In registry.c, `global_registry` is never read, and `registry_set_remover`/`handler_lookup` serve one caller. ~15
77. `delete` `glib_dep` is linked but no wlhooks C file uses GLib. `config_begin` does a reset that `config_apply` repeats, and the `if (mode)` check can never be false. In Vala, `!output_mgmt_available()` after `init()` re-asks what the return value already said. ~17

## Pointless try/catch

There are almost none. lumen-panel has no unjustified catches: every catch wraps a call that really throws, and the empty ones are deliberate fire-and-forget DBus calls. The only real cases are #69 (the lockscreen clock's own bus subscription with empty catches) and lumen-session's `run_best_effort`, which runs `Shell.parse_argv` with its error handling on three string literals it built itself (#31).

---

## Bugs found along the way (out of scope for the cleanup)

- **Uncommitted DBG prints in the drawer:** `lumen-drawer/src/components/pagedgrid.vala:33,56` and `lumen-drawer/src/window.vala:305`. The last one prints on every keypress.
- **nmcli locale:** `NmcliClient.query_enabled` compares against the English `"enabled"`, and `run_connect`'s BAD_PASSWORD check matches English strings. Neither sets `LC_ALL=C`, so under da_DK a translated nmcli would show the radio as off and a wrong password as a generic failure. [lumen-common/nmcli.vala:224-226,263-286]
- **Wi-Fi "connected" check:** `query_connected()` returns the NM *profile name*, which callers compare against SSIDs. A renamed profile stops showing as connected. [lumen-common/nmcli.vala:128-131]
- **Silent revert failure:** `DisplayPage.on_revert` ignores the error from `wlr.apply_all(baseline)`, so a failed revert, including the automatic one after 15 s, is not reported. [lumen-settings/src/pages/display_page.vala:286]
- **Plugin logs:** the `/tmp/wayfire-*.log` files have predictable names, are opened in append mode and are never truncated. panel-push's log grows without bound.
- **Latent wlhooks double-bind:** `registry_init()` creates a new registry and replays every handler on each call. Calling both toplevel init and idle_notify init would bind twice. No current binary does this. [wlhooks/registry.c:72-80]
- **Latent Selector bug:** `Selector.set_items` with a different tile count appends tiles without removing the old ones, so indices drift. It can't happen today. [lumen-osd/src/selector.vala:34-71]

---

# Re-audit — 2026-12-12

Scope: branch `fly-peek` @ `2d9d49c`, read-only. Four Sonnet sweeps (panel; common+settings; small binaries; plugins+wlhooks+meson) each verified by an Opus pass. Only findings that survived verification are listed; items already in the 2026-11-07 list above are cross-referenced, not repeated. Verdicts that refuted the sweep are recorded at the end so nobody re-raises them.

## Bugs (fix first)

1. **Top-panel indicators on the wrong edge.** `draw_open_{dot,ticks,segments,pip,ember,shade}`, `draw_active_underline`, `draw_active_tint_bar` use `get_height() - …` and ignore `PanelConfig.at_top` (pill/caret/column/split honour it). Default config (shade + underline) is affected. One `edge_y(h, gap)` helper; flip the shade gradient too.
   [lumen-panel/src/components/app.vala:533,642,720-762]
2. **Polkit identity switch burns an attempt and orphans a session.** `cancel()` emits `completed(false)` synchronously → `on_completed` counts a failure, shows "Sorry, try again", calls `start_session()`; then `restart_session` starts another. Three switches = "Authentication failed". Fix: `var old = session; session = null; old.completed.disconnect(on_completed); old.cancel();`
   [lumen-polkit-agent/src/auth_flow.vala:92-96]
3. **Notification body blanks on bad entities.** `is_entity` accepts `&#0;`, `&#1a;` (uses `isxdigit` for decimal), `&#x110000;`; `set_markup` then rejects the whole string (blank body, or stale body on replace). Untrusted DBus input. One line: `if (!Pango.parse_markup(r, -1, 0, null, null, null)) return Markup.escape_text(body);`. Keep the scanner (escape-then-whitelist loses tag balancing).
   [lumen-notifications/src/utils.vala:123-140]
4. **Connected Wi-Fi not recognised for renamed profiles.** `connected_ssid` is the NM *connection name* (CONNECTION column) but is compared to scanned SSIDs. Use `IN-USE` from `nmcli device wifi list` (or `802-11-wireless.ssid`).
   [lumen-common/nmcli.vala:105-130; lumen-panel/src/components/wifi/wifi_detail.vala:143,208,276,292,336; lumen-settings/src/pages/networking_page.vala:173-218]
5. **Window titles logged to the journal.** Unconditional `stdout.printf("+ toplevel … title=%s")` on every map/unmap. Delete or `debug()` without title.
   [lumen-panel/src/wl/toplevels.vala:63,69]
6. **wayfire.ini written per keystroke.** Entry rows save on every `changed`; Wayfire live-reloads half-typed `xkb_options`. `generic_section_page.vala:48-57` already debounces for exactly this reason. Use `show_apply_button = true` (as users_page.vala:50 does) or the same 500 ms debounce.
   [lumen-settings/src/pages/keyboard_page.vala:50,121; lumen-settings/src/wayfire/plugin_page.vala:153,236]
7. **Caffeine / night-light state is per ControlCenter, effects are global.** With `tray_all_monitors` the toggles desync (B releases the inhibitor A shows as on; night light flips opposite ways). Moon button is shown but a no-op without `PANEL_PEEK`. Hold state in `App`/`LogindBridge`; hide moon when !PEEK.
   [lumen-panel/src/components/control_center/control_center.vala:11-12,118-139]
8. **Pins diverge across monitors.** Each `AppBar` loads `pinned-apps.txt` once and rewrites it from its own order, clobbering the others. One shared pin model with a `changed` signal.
   [lumen-panel/src/components/panel.vala:229-261]
9. **zoom-peek / fly-peek never hide the desktop widget** (no `widget_app_id`), breaking the "never enabled at once" invariant curtain/slide keep. Moot while lumen-desktop is removed; port with the drawer helper (#E3).
10. **Drawer label truncation splits UTF-8.** `char_count() > 20` then byte-based `substring(0, 20)`. Use `substring(0, index_of_nth_char(20))`.
    [lumen-drawer/src/appentry.vala:12-14]
11. **Caffeine init re-enters GDK dispatch.** `idle_inhibit_init` runs a default-queue `wl_display_roundtrip` lazily from a button handler, and again on every toggle when the global is missing. Private queue (as output_management.c) or init once at startup.
    [wlhooks/protocols/idle_inhibit.c:32-35; control_center.vala:149]
12. **Small ones.**
    - Input region computed before `slide_tick_id = 0` on the final tick; swap, and drop the per-tick call (region is constant mid-slide). [lumen-panel/src/panel_window.vala:172-179]
    - TLP profile select re-queries on an 800 ms timer while the pkexec dialog is open, overwriting the optimistic choice; redundant for PPD. Requery on `wait_async`. [lumen-panel/src/components/battery/power_profile_service.vala:~28]
    - `launch_default_for_uri_async.begin()` without callback; errors lost. [lumen-search/src/window.vala:283]
    - `if (FileUtils.get_contents(...))` false branch can't fire (it throws). [lumen-osd/src/state_watcher.vala:140]
    - lumen-session: wait status printed as exit code (already in KNOWN_BUGS); also `--no-block` the target start. [lumen-session/src/main.vala:55-81]
    - `tests/fly_paths.cpp` uses bare `assert`; `-Db_ndebug=true` compiles every check out. `#undef NDEBUG` first.
    - Probable leak on hotplug rebuild: Tray↔module↔row closures form ref cycles, so old trays keep their service handlers (unverified at runtime).

## Efficiency

- **[DONE `23c84cf`]** **E1 lumen-settings builds every page eagerly** — localectl spawn, several sync DBus calls, wlr roundtrips, Wayfire metadata XML parse, all before first paint. Lazy: `if (stack.get_child_by_name(id) == null) stack.add_named(page.build(), id);` in `show_page()`, drop `rebuild_stack()`. [lumen-settings/src/window.vala:94-99]
- **[DONE `0f5c90f`]** **E2 drawer loads N copies** — one window per monitor (CLAUDE.md wrongly says one), each with its own `AppInfo.get_all()`, AppEntries, SearchDb, PagedGrid; all N reload on every `AppInfoMonitor.changed`. Load once in `DrawerApp`; share `install_grid()` between `build_ui`/`reload`. [lumen-drawer/src/main.vala:44-50; window.vala:128-264]
- **[DONE `973398f`]** **E3 lumen-search keystroke path** — `Fuzzy.match` decodes via `c.to_string().length` (a string alloc per char per item per keystroke); use `get_next_char`, run the greedy feasibility check before building `off`/`bon`. `match_dir` re-fetches home and fuzzy-matches every path segment for each failing term; reject first if the term isn't a subsequence of the whole dir. [lumen-search/src/fuzzy.vala:34-68; rank.vala:67-87,172-209]
- **E4 JsonStore saves in hash order** — `HashTable` → every save reshuffles theme.json/panel.json keys. Keep a `Json.Object` (insertion-ordered); class gets shorter. [lumen-settings/src/stores/json_store.vala]
- **[DONE `2a2aacb`]** **E5 minor** — `PagedGrid.snapshot()` printf's JSON every frame before the dedupe (compare ints first) [lumen-drawer/src/components/pagedgrid.vala:37-49]; `push_desaturate` rebuilds a const matrix per snapshot (static) [lumen-panel/src/components/app.vala:605-618].

## Over-engineering / duplication

Already listed above and still open: plugin meson collapse (#3 — **won't do**, per-plugin meson files are kept on purpose; only the root loop was done in `5038d37`), logger (#4 — cheaper fix: put the file under `$XDG_RUNTIME_DIR`, LOGD is ostream-style so not drop-in), capture_output (#7 — zoom/fly copies are now byte-identical), night-light ipc (#8 — leave, fan-out is its only user), osd `apply_position`, utils.vala wrappers, drawer one-line wrappers.

Revision to #1/#2 above: **don't build a peek base class.** zoom vs fly differ in 278 of ~320 lines (dual anims, fly has no close path, different teardown orders). Take only a `lumen::drawer_slot_t` composition helper (view, map/unmap conns, hide-on-init / show-on-fini, `set_visible`) — centralises the `set_node_enabled` counter balance, ~30 lines/plugin. Also delete the redundant re-lookup after `set_*_visible(true)` [zoom-peek.cpp:205-208, slide-peek.cpp:279-282, curtain-peek.cpp:555-558].

New:
- `wifirow.vala` / `bluetoothrow.vala` share ~50 identical lines (props+queue_draw, hover/click controllers, measure, selected fill, separator). Make `CcRow` an abstract `Gtk.Widget` base with `draw_chrome()`. [lumen-panel/src/components/{wifi,bluetooth}/*row.vala]
- `wifi_module.vala` / `bluetooth_module.vala` are a `CcToggleRow` + `update()`; fold into the Tray classes. Tray ctors' `refresh_scan(false)` is a no-op (Detail already scanned) — replace with `update_icon()` like SoundTray.
- Wi-Fi `"--"` checks are dead (query_connected never returns it). Password-reset block ×3 → `reset_password_input()`. [wifi_detail.vala:179-197,249-256,332; wifi_module.vala:20]
- Caffeine and moon toggle builders are copy-paste. [control_center.vala:113-140]
- Colour defaults spelled 3–4×, and lumen-settings' copies have drifted (`app.hover`, `tray.background`, `tray.icon-hover` differ from the panel). One default table. [lumen-panel/src/theme.vala:19-26; widgets/tray.vala:29; app.vala:217,223,286; lumen-settings/src/pages/panel_page.vala:94-97]
- lumen-osdctl sink/source + brightness near-copies (~50 lines). `--caps-lock` has no binding anywhere and lumen-osd already polls caps — delete it rather than share the sysfs scan. [lumen-osdctl/src/backends.vala:53-166; main.vala:64-115]
- lumen-notifications `--bus-name`/`--bus-path` have no users; `image-path`/`image_path` → `lookup(a) ?? lookup(b)`; stack.vala 200/60 guards override a legal explicit 0. [main.vala:96-110; dbus_service.vala:18-27; stack.vala:39-41,81]
- Keyboard → Shortcuts lists and can delete the panel's `lumen_tray` binding behind the Panel page's back; filter `TRAY_CMD_NAME`. [lumen-settings/src/pages/keyboard_page.vala:96-101]
- Lockscreen clock subscribes to `PrepareForSleep` per monitor while `LockManager` already has it (AUDIT #69); call a `resync()` from the manager instead. [lumen-lockscreen/src/widgets/clock.vala:32-55]
- Cosmetic: panel_page `build()` (Colors group built at :63, added at :209 — split into group builders); mouse/touchpad pointer group; networking detail-row factory; `WayfirePages` static-only class; `display_arranger` private `rgba()` duplicating `LumenCommon.Draw.rgba`; polkit identity array built twice; AppBar child-walk loop ×4; `wlhooks_idle_*` pass-throughs; `registry_init` lacks a reuse guard.
- `install_dependencies.py`: Fedora/Arch lists lack tinysparql/localsearch, pactl, brightnessctl, bluez, NetworkManager, pkexec, pciutils, gnome-keyring PAM that Ubuntu has.

## Stale docs

CLAUDE.md on `fly-peek` describes the `extensions` branch (liblumen-ext, ExtensionHost, `Lumen.Registry`, ClassicPresenter — none exist here; ITrayApplet/IControlModule + a `make_tray` switch do), still documents lumen-desktop (removed in `3e82af5`), says the drawer is one window, says `panel_config` uses json-glib (it uses ThemeJson), puts the drawing helpers in panel `utils.vala` (they're `LumenCommon.Draw`), and scopes wlhooks without `idle_inhibit.c`/`output.c`. README.md:119 lists 5 of 8 plugin options. AUDIT #61/#62/#73 above still cite `lumen-desktop/`.

## Checked and rejected (don't re-raise)

Draw.text_layout/draw_layout "dead" (16 uses); settings `reveal()` "no overrides" (networking_page:443, driven by sound_page); `lock_proxy` "single consumer" (lockctl uses all three); `Palette` "single consumer" (panel + settings); multiple IniStores (reload-before-write is by design); display_page 1 s roundtrip (documented); `transformed_views.hpp` `auto *self = this` (required — drop() destroys the capturing closure); fly-peek per-frame drawer re-render and `fly::paths` (deliberate / already `ponytail:`); curtain backdrop node (stock `color_rect_view_t` is a view, not a node); `build_blur` `resize(1)` (frees the pyramid); startup-zoom bbox per frame (views resize at startup); `config_apply` loop / wlhooks fixed arrays (protocol-guaranteed / overflow handled); osdctl regex per call (one-shot CLI); panel indicator styles (all exposed in settings — product call); `make_tray` switch; brightness 1 s poll (refcounted while mapped).
