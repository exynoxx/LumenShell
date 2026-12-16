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

---

# Alignment + over-defensive audit — 2026-12-13

Scope: `master` @ `053c79c`, read-only. Five parallel sweeps (cross-binary plumbing; panel; drawer/search/osd/notifications/polkit; settings/lockscreen/session/common/wlhooks; plugins). Question asked: *same functionality done different ways* and *redundant defensive code*. Items already in the lists above are cross-referenced, not repeated. Plugin rule: **no plugin↔plugin dedup** (no base classes, own meson.build each) — only per-plugin edits or genuinely generic `common/` helpers.

Wayfire IPC is already aligned: every caller goes through `LumenCommon.WayfireIpc`; no hand-rolled sockets, no `wayfire` CLI spawns.

## Bugs found along the way

- Top-panel indicators on the bottom edge — already re-audit Bug #1.
- Panel startup scans: the wifi/bluetooth tray ctors call `service.refresh_scan(false)` and the details scan again on map, while the services already poll. The re-audit (`wifi_module` item above) calls the ctor scan a no-op; this sweep says it spawns a full `nmcli` list per TrayBar. Verify at runtime, then fix as `update_icon()` in the ctor + scan on detail map. [lumen-panel/src/components/{wifi,bluetooth}/{wifi,bluetooth}.vala:15; wifi_detail.vala:37; bluetooth_detail.vala:23]

## Alignment, ranked by lines saved (estimates)

| # | ~Lines | What | Variants → one way |
|---|---|---|---|
| A1 | 130 | Panel rows/icons/buttons | `wifirow`/`bluetoothrow` near-copies (45; see "New" above); tray shells + `*_module` wrappers (35); round toggle buttons ×3 [control_center.vala:113-140; control_module.vala:196-202; sound_module.vala:21-26; exit.vala:52-56] (20); icon path + "reload only if changed" cache ×4 [tray_button.vala:22-26; control_module.vala:186,199,232; sound_module.vala:8,71; battery_module.vala:8,62; app.vala:197; launcher.vala:187] → `CcStyle.set_icon()` (15); hand-drawn rounded borders ×3 [app.vala:627-637; bluetoothrow.vala:83-87; text_field.vala:89-95] → `Draw.stroke_rounded` (15) |
| A2 | 60 | osdctl + osd | sink/source handlers + 6 wrappers + `query_sink/source` [lumen-osdctl/src/main.vala:64-94; backends.vala:53-99] → `handle_volume()`/`query()`; Caps-LED scan in both [osdctl backends.vala:152-166; osd state_watcher.vala:71-92,137-146] (or delete `--caps-lock`, see above) |
| A3 | 55 | Live output identities + profile apply | identity→disambiguate ×3 [lumen-session/src/main.vala:98-104; display_ctl.vala:113-137; display_page.vala:324-337] → `DisplayProfileStore.live_identities()`; config_begin retry ×2, missing in session [display_ctl.vala:285-291; output_manager.vala:182-188] → retry inside `wlhooks_output_mgmt_config_begin`; "never zero outputs" guard ×2, missing in settings [display_ctl.vala:268-271; session main.vala:121-138] → shared `apply_profile()` |
| A4 | 50 | Theme colours | panel `AppEntry` lazy trios vs TrayBar read-once [app.vala:201-224,282-287; tray.vala:454]; duplicated constants (`SegmentedControl.sel_bg`=`CcStyle.accent`, three greens, one dim RGB at 3 alphas) [segmented_control.vala:13,16; battery_module.vala:74; progress_bar.vala:5-6]; lockscreen hand-writes `@define-color` instead of `Palette` [lumen-lockscreen/src/theme.vala:4-44]; search keeps colours as strings, re-parsed per highlighted row [lumen-search/src/config.vala:9-12; window.vala:300-301,326-330; result_row.vala:87-88] → `ThemeJson.get_color()` |
| A5 | 30 | Tray order resolution ×2 | [lumen-settings/src/pages/panel_page.vala:233-275; lumen-panel/src/panel_config.vala:64-90] → `LumenTray.resolve_order()/has()/label()` in `tray_applets.vala` |
| A6 | 25 | DBus name owning ×5 | [lumen-osd/src/main.vala:34-52; lumen-lockscreen/src/main.vala:33-50; lumen-notifications/src/main.vala:72-93; lumen-panel/src/panel_service.vala:23-39] (flags `NONE` vs `DO_NOT_QUEUE`, 3 log styles) → `LumenCommon.own<T>(name, path, obj)`; sni_watcher stays custom (foreign-watcher fallback) |
| A7 | 20–25 | Panel detail plumbing | `SoundDetail` own empty label [sound_detail.vala:325-330 vs control_module.vala:121-125]; remove-all-children loop ×5; connect/disconnect danger button ×2 [wifi_detail.vala:221-227; bluetooth_detail.vala:80-86]; row separators 3 ways |
| A8 | 20 | Restartable timer (remove/re-add/zero id) ×8 | [sound_service.vala:103-108; wifi_service.vala:61-66; lumen-search/src/window.vala:169-175; generic_section_page.vala:52; lumen-drawer/src/main.vala:39-47; lumen-osd/src/dbus.vala:51-66; picker.vala:127-141; notification_manager.vala:52-71] → `Debounce(ms, cb).kick()` beside `Coalescer`. Optional (grows lumen-common). |
| A9 | 20 | Config basenames spelled outside `Paths` | `theme_file(env, "osd.json", null)` etc. [lumen-osd/src/utils.vala; lumen-notifications/src/utils.vala:5; lumen-lockscreen/src/utils.vala:5] → `env ?? Paths.osd_json()`; delete osd `utils.vala`. Panel/settings `"theme.json"` → `Paths.theme_json()` |
| A10 | 20 | Settings Power page bypasses `SettingsRows` | [lumen-settings/src/pages/power_page.vala:20-50] → `IniRows.bool_row` / `int_row` |
| A11 | 20 | Panel SNI/DBus helpers | `lookup_string` ×2 [sni_item.vala:223-226; sni_menu.vala:365-368]; fire-and-forget call ×3 [sni_item.vala:122-128; sni_menu.vala:354-363; power_profile.vala:80-86]; host-name registration ×2 [sni_watcher.vala:114-117,147-150] |
| A12 | 15 | `LogindBridge` inhibitor ×2 | [lumen-common/logind.vala:85-102,105-124] → `int inhibit(what, why, mode)` |
| A13 | 15 | `DisplayProfileStore.load` hand-parses JSON | 7× `has_member ? get : 0` [display_profiles.vala:69-111] → `*_with_default` |
| A14 | 15 | osd small wrappers | `utils.vala` single-use; four-anchor reset ×2 [lumen-osd/src/window.vala:61-71] |
| A15 | 14 | Process spawning | osd picker raw `Subprocess` with a stale "Proc only sync" comment [lumen-osd/src/picker.vala:182-205] → `Proc.off_main`; settings restart `spawn_command_line_async("sh -c '…'")` [lumen-settings/src/window.vala:86] → `Proc.spawn_detached({"sh","-c",…})`. session `spawn_sync` [lumen-session/src/main.vala:67-80] optional (keeps nonzero-exit warning) |
| A16 | 12 | Once-only app init | `activated`/`bound` flags [lumen-osd/src/main.vala:6,21; lumen-polkit-agent/src/main.vala:9,17; lumen-drawer/src/main.vala:4,15-18] vs search `startup()` → `startup()` everywhere |
| A17 | 12 | `WayfireIpc` LE packing | hand-packed header [lumen-common/wayfire_ipc.vala:34-56] → `DataOutputStream` LITTLE_ENDIAN (#22) |
| A18 | 10 | Lockscreen clock raw `PrepareForSleep` | [lumen-lockscreen/src/widgets/clock.vala:38-53] vs panel clock on `LogindBridge`; window already holds the bridge [window.vala:9,34] — see also "New" above |
| A19 | 10 | Toplevel bind boilerplate ×2 | [lumen-panel/src/wl/toplevels.vala:33-45; lumen-drawer/src/wl/toplevels.vala:16-28] |
| A20 | 10 | AccountsService proxies | `set_current_session` own proxy, `load_current_user` duplicates `current_user_proxy()` [lumen-common/accounts.vala:50-52,77,105-122] → reuse `current_user_proxy()`/`call_user` |
| A21 | 10 | notifications `image-path`/`image_path` copy-paste | see "New" above |
| A22 | 5 | Settings >100 % volume bypasses `SoundService` Coalescer (one pactl spawn per scale tick) | [lumen-settings/src/pages/sound_page.vala:21,108-111] → `change_volume(pct, max)` |
| A23 | 5 | Drawer CSS per-window + static guard | [lumen-drawer/src/window.vala:273-278] → `Css.install` once in `DrawerApp` |
| A24 | 2 | App launch context | search passes `get_app_launch_context()` [lumen-search/src/window.vala:274-276]; panel [app.vala:165] and drawer [appentry.vala:20] `launch(null, null)` (no activation token → new app may not get focus) |
| A25 | 0 | Logging | `stderr.printf` in panel, drawer, osd, notifications, `wayfire_ipc.vala:67`, settings [json_store.vala:83; xkb_layouts.vala:46; metadata.vala:64,71,100]. Settings matters: DiagLog only captures WARNING+, so a failed JsonStore save is lost. Notifications prints "acquired" every start [main.vala:85]. → `warning()`/`debug()`; stderr only in CLIs |
| A26 | +5 | Search reloads app index on every `AppInfoMonitor.changed` (a package transaction fires many) | [lumen-search/src/window.vala:21,100; index.vala:79-99] → 1.5 s coalesce like the drawer. Icon fallback `gicon ?? "application-x-executable"` ×2 [apptile.vala:57-62; result_row.vala:22-24] |

Also: panel mixes Gee and GLib collections (−1 dependency if all GLib, see 2026-11-07 panel); drawer `SearchDb` prefix+PatternSpec vs lumen-search `Fuzzy.match` — sharing changes drawer ranking, so a product call, not a cleanup [lumen-drawer/src/searchdb.vala:31-57]; layer-shell `is_supported()` checked in osd/notifications only — pick one rule; wlhooks `idle_inhibit.c:28-37` uses a private registry (probably to avoid re-firing seat/toplevel handlers) — document, don't merge.

## Over-defensive (~150 lines) — **[DONE]** `0ab0564` common/settings/lockscreen/session, `26eacfb` osd/osdctl/notifications/drawer/polkit/search, `3a29a6c` panel, `72e00ae` plugins. Skipped: `TrayBar.ensure_cc` eager build (needs TrayBar API change); `OsdService.show` keeps `throws` (valac DBus warning).

**Plugins** (each fix stays inside its own plugin file):
- `hard_reset()` only runs while active (from `activation.cancel`, closing `on_frame`, or `fini` which already checks `state != IDLE`); its inner `state != IDLE` + node null checks are always true. zoom has two back-to-back `state != IDLE` blocks. ~45 lines. [curtain-peek.cpp:613,622,634; slide-peek.cpp:344,365; zoom-peek.cpp:279,293,305; fly-peek.cpp:420,425,434; desktop-peek.cpp:74,230; panel-push.cpp:232]
- `start_close()`/`start_restore()` repeat the guard their only callers (`ipc_toggle`/`ipc_stop`) applied; fly already folds it into `ipc_stop`. ~20 lines. [curtain:574-577; slide:298-301; zoom:227-230; desktop-peek:201-204; panel-push:201-204]
- Re-lookup of the drawer after `set_*_visible(true)` (already in the re-audit list above) and init `view = find_bottom_view(); if (view) set_*_visible(false)` — `set_view_visible` does both; just call it as fly does. [curtain:441-445; slide:173-177; zoom:122-126]
- `drawer_tr && drawer_view` / `desktop_tr && desktop_view` — transformer only exists with the view, cleared together on unmap. [zoom:250,287; slide:318,351]
- `wf::get_core().seat` null checks — seat exists before plugins load. [ipc_wrapper.hpp:12-13; peek_helpers.hpp:56; curtain:629; slide:360; zoom:300; fly:442]
- night-light `if (node)` in `on_frame`/`teardown` can't be null; `hooked` mirrors FADING state (dropping it needs `rem_effect` no-op-when-absent confirmed). [night-light.cpp:190,295-319]
- panel-push null view checked 3× [panel-push.cpp:144,149; transformed_views.hpp:51]; `vo != output` on an output-scoped signal [:58-62]. startup-zoom `get_surface_root_node()` null check [:122-126]; `output->handle ? … : 1.0f` [peek_helpers.hpp:68; fly-peek.cpp:381]. zoom `build_blur()` one-line private wrapper [zoom:272-275].
- Generic helper OK: slide's hand-rolled "disable BACKGROUND, capture, re-enable" [slide-peek.cpp:248-253] = `capture_below_bottom` with another layer list → `capture_output_without(output, buf, layers, clear_alpha)` in peek_helpers.
- Keep: fly-peek's own `show_drawer` (`drawer_shown` idempotence is needed because OPEN re-enables); night-light's own IPC (fan-out).

**Vala:**
- 31 `(!)` casts are no-ops — no target enables `--enable-experimental-non-null`. [lumen-notifications banner.vala ×9, stack.vala ×3, main.vala:45, utils.vala; lumen-osdctl main.vala ×7, backends.vala:138; lumen-osd state_watcher.vala ×7, presenter.vala:12, window_group.vala:18]
- Can't-throw try/catch: fixed-pattern `Regex` → regex literals [lumen-osdctl/src/backends.vala:111-116; lumen-search/src/content.vala:28-30]; empty catch around `OsdService.show` + two near-identical `present_*` [lumen-osd/src/state_watcher.vala:123-135].
- Caller+callee double guards: volume clamp + `sink_id == ""` [sound_service.vala:165,183; sound_pactl.vala:247,266]; osd picker index clamped 3× [picker.vala:90,97; selector.vala:82,92]; lockscreen idle init warns twice and `arm`/`disarm` re-check what C already no-ops [manager.vala:95-106; idle.vala:9-14; idle_notify.c:50,74]; `output_mgmt_init != 0 || !available()` [lumen-session/src/main.vala:25; display_ctl.vala:94]; brightness `!available` [brightness_service.vala:59]; `PanelConfig.catalog_has` vs `main.vala` switch [panel_config.vala:79].
- Never-null / never-true: SNI `proxy == null` [sni_item.vala:123,131; sni_menu.vala:328,355]; AppBar `is AppEntry` ×4 + `t == null` [panel.vala:67,89,121,201,247]; Wi-Fi `!= "--"` (above); power-profile `ensure_ppd`/`p == null` on PPD-only paths [power_profile.vala:76,128,136] and the 800 ms requery for PPD (Bug #12); `as CcDetail` null check [control_center.vala:402]; `changed_id != 0` [control_center.vala:347]; `Theme.color` `palette == null` [lumen-panel/src/theme.vala:8-12]; battery `.contains("full")` / `"Unknown"` fallback / `LumenProgressBar` default colours [battery_service.vala:40; battery_module.vala:80-81; progress_bar.vala:5-6]; `TrayBar.ensure_cc` lazy while every tile is eager [tray.vala:515-520]; `monitors.vala:34` `win != null`; `accounts.vala:109` `session_id == ""` (sole caller passes a literal); avatar `FileUtils.test` repeats `load_current_user`'s guarantee [avatar.vala:16; accounts.vala:62-65]; `display_ctl.vala:117,125` placeholder identity + `h != null`; `logind.vala:45` `manager == null`, `inhibit_fd = -1` in catches; `diaglog.vala:73-75` MSG/INFO/DEBUG names unreachable; lockscreen unblurred backdrop fallback [background.vala:16-19]; `combo_row.vala:11` `subtitle ?? ""`.
- Drawer/notifications/polkit small ones: `searchresults.vala:64` entry check after `active_count` + one-line `launch_first`; `ctrl_held()` triple null check [apptile.vala:43-48]; `toplevels.vala:52-57` duplicates `set_focused()`; notifications icon `""`→null then null-or-`""` check [dbus_service.vala:29; banner.vala:97-101], `as`+null in stack vs direct cast [stack.vala:56,74-76], `get_banner` null [main.vala:45]; osd `do_hide()` in ctor (windows start hidden) [dbus.vala:13]; polkit `chosen != null` dead (`pick_default` never null) [dialog.vala:91].

## Stale docs (additions)

CLAUDE.md on master also documents `depth-push` (plugin, option, panel `wayfire-depth-push/*` calls — branch `tray-depth-reveal` only), describes `TrayReveal` as a circular reveal (code is scale-from-corner), and omits `lumen-common/{css,draw,monitors,lock_proxy}.vala`, `Palette`, `Ini`, the `common_base`/`common_gtk` groups and the standalone `lumen-corner/` tree; lockscreen theme lists `accent`/`entry-border` keys that don't exist.

---

# Quality rating — 2026-12-13

Scope: `master` @ `1f45c23`, read-only. Three parallel reviewers (panel/drawer/osd/notifications/corner; common/settings/session/search/meson; plugins/wlhooks/lockscreen/polkit/tests). Question asked: *general code quality, simplicity first*. Items marked **(verified)** were re-checked by hand; the rest are reviewer findings. Already-listed items are cross-referenced, not repeated.

**Score: 6.5/10** (plugins+wlhooks+lockscreen 7, panel slice 6.5, common+settings 6). Full rebuild: zero Vala/C++ warnings (generated C uses `-w`). Strengths: comments record *why* and real hazards; careful state machines (`lock_gen`, search generation counters, sound in-flight/re-run flags); plugin duplication is reasonable given `common/` already holds the shared parts.

## Bugs / security (fix first)

1. **Password-free unlock over the session bus (verified).** `Lock1.Unlock()` → `manager.unlock_now()`; any same-user process can drop the lock. `lumen-lockctl unlock` is the only caller; logind Unlock has its own path [logind.vala:76]. Delete both. [lumen-lockscreen/src/dbus.vala:24-26; lumen-lockctl/src/main.vala:8,28]
2. **nmcli locale still open (verified)** — 2026-11-07 "nmcli locale" item. No `run_capture` in nmcli.vala passes an env; `run_connect` uses bare `spawn_sync`. `Proc.run_capture(argv, {"LC_ALL=C"})` like pactl. [lumen-common/nmcli.vala:105,157,190,215,224,267]
3. **Lockscreen password field hand-rolled.** Plain `Gtk.Text` + own Caps Lock detection; `Gtk.PasswordEntry` (non-pageable buffer, built-in caps warning) is already used by polkit-agent [lumen-polkit-agent/src/dialog.vala:106]. Password copied as immutable strings, never scrubbed. [lumen-lockscreen/src/widgets/password.vala:133,172-180; auth.vala:17; pam_auth.c:31]
4. **Hung PAM locks the user out.** `authenticating` cleared only in the callback; no timeout/cancel. [lumen-lockscreen/src/manager.vala:210]
5. **Plugin `/tmp` logs follow symlinks** — extends 2026-11-07 "Plugin logs" / #4: `fopen(path, "a")` on a predictable name lets another local user redirect writes. Move to `$XDG_RUNTIME_DIR` (as `diaglog.vala`). [wayfire-plugins/common/log.hpp:15]
6. **Hotplug leak confirmed by code** — re-audit #12 "Probable leak": AppBar connects to `ToplevelStore` and never disconnects; tray applets connect to shared services the same way. `control_center.vala:96` documents the fix but applies it to brightness only. [lumen-panel/src/components/panel.vala:303-306; wifi.vala:14; sound.vala:14; battery.vala:11; systray.vala:26]
7. **Hidden Wi-Fi retry likely drops `hidden yes`.** Bad-password re-prompt goes `prompt_password` → `connect_to(..., false)`. [lumen-settings/src/pages/networking_page.vala:240-242,273]
8. **`lumen-osdctl` exits 0 on DBus failure** — `send_show` returns void. [lumen-osdctl/src/main.vala]
9. **lumen-corner adds a display-wide CssProvider per config reload** (never removed). [lumen-corner/main.vala:62-64]
10. **Small.**
    - `window_list.c` unchecked `calloc` [:241]; comment "Replay already-announced windows" vs code emitting the *un*announced ones [:323-327].
    - `idle.vala:422` hands an unowned delegate to C, which stores it globally — works only because the lambdas capture just `this`.
    - Search `hl.parse` result unchecked while `rgba()` beside it falls back [lumen-search/src/window.vala:301]; `toggle()` 500 ms timing hack [:108].
    - Settings sound page: own second `PactlClient`, blocking pactl in `build()` on the UI thread (pages are lazy since E1, still blocks on open) — extends A22. [sound_page.vala:21,58]

## Simplify

- **`app.vala` (781 lines) god class**: window tracking, launch, drag, hover animation, tint sampling, colour matrix, all indicator drawing. Indicator *styles* stay (rejected above, product call); move drawing into an `indicators.vala` and fix re-audit #1 there with one `edge_y()`. [lumen-panel/src/components/app.vala]
- **Output modes**: settings `OutputMode` stores refresh as `double` and rounds back to mHz ×3 — breaks the "millihertz ints end to end" rule and is a 4th mode type beside `HeadMode`. Fold into A3. [lumen-settings/src/stores/output_manager.vala:12,21,23]
- **Config path outside `Paths`**: `~/.config/lumen-panel/pinned-apps.txt` built inline (wrong dir too, not `lumen-shell/`) — add to A9 with a migration read. [lumen-panel/src/components/panel.vala:297]
- `networking_page.vala` 633 lines for Wi-Fi + Ethernet + BT; `clear_box` re-inlined in `display_page.vala:144-149`; hand-rolled array joins [networking_page.vala:169-180,517-531]; Ethernet switch subtitle says "connected" not "enabled" [:407].
- Drawer Alt+1/2/3 cases triplicated [lumen-drawer/src/window.vala:306-320]; 113 lines of inline CSS while the panel uses resources [:1-114].
- `meson.build`: per-target `--pkg=` vala_args that Meson derives from `dependencies:`; `get_option(x).allowed() and dep.found()` — `found()` alone suffices with `required: feature`.
- `lumen-session run_best_effort` builds a string then `Shell.parse_argv` — pass argv. [lumen-session/src/main.vala:57-70]
- Naming: `sync_keyboard_mode()` only grabs focus [lumen-drawer/src/window.vala:177]; `private new bool has_default` shadows `Gtk.Widget.has_default` [lumen-notifications banner.vala:11].
- Empty catches that silently default: [lumen-osd/src/state_watcher.vala:56,68; lumen-corner/config.vala:36]. Logging mix — see A25.
- Style: `foo ()` vs `foo()` mixed within components (control_center/tray applets vs rest). Pick one.

## Tests

The three assert files fit the light-tests rule, but nothing covers the highest-risk code: PAM conversation (`pam_auth.c`), lock state machine, nmcli/pactl parsers. Cheapest high-value add: one parser test with da_DK-style fixtures. `fly_paths` NDEBUG — re-audit #12; also `build_by_default: false` [wayfire-plugins/fly-peek/meson.build:29].

## Stale docs (additions)

`lumen-corner/` is not in the root `meson.build` and has its own ignored `build/` — either wire it in or document it as a separate project.

---

# Portability audit — 2026-12-16

Scope: `release_ntj_fly-peek-per-monitor-grid` @ `9a58b02`, read-only. Question asked: *what held on the original dev PC but not on other systems?* Three parallel reviewers (plugins; shell UI; hardware/services/packaging). Items marked **(verified)** were re-checked by hand in the source; the rest are reviewer findings. Nothing was reproduced in a live session. Reference machine: laptop, lid closed, two DisplayLink monitors, all scale 1.

Trigger: fly-peek kept one icon grid for all monitors, so icons were clipped when monitor heights differed. **[DONE `9a58b02`]**, not yet tested live.

## Docking and multi-monitor

1. **Night light ignores later monitors and its toggle can jam (verified).** Outputs added while it is on stay untinted. If every tinted output is gone, `set_all(false)` finds nothing to stop and `enabled` never flips, so the button is dead until Wayfire restarts. Start new instances when `enabled`; set `enabled = on` unconditionally. [wayfire-plugins/night-light/src/night-light.cpp: `set_all`]
2. **Super+Q opens the first monitor's tray but sinks the active one (verified).** `ToggleTray` drives the host tray; `depth_start`/`depth_stop` carry no output, so `ipc_plugin_t` uses the active output and a mismatched stop can leave a desktop sunk. Send the connector in the payload and route by it, as `lumen-peek/grid` does. [lumen-panel/src/panel_service.vala; lumen-panel/src/widgets/tray.vala:103-126; wayfire-plugins/common/ipc_wrapper.hpp]
3. **A disabled monitor can't be selected in Settings > Display (verified).** The arranger is the only selector and skips outputs that are off; enabling one without a `current_mode` makes `apply_all` disable it again. List disabled outputs and pick a mode on enable. [lumen-settings/src/widgets/display_arranger.vala: `hit_test`, `snapshot`; pages/display_page.vala: `rebuild_controls`; stores/output_manager.vala: `apply_all`]
4. **Caffeine doesn't survive a panel rebuild.** Extends re-audit #7: the idle inhibitor is tied to a panel surface that `rebuild_windows()` destroys, so auto-lock likely returns while the host tray's button still shows "on". Re-create the inhibitor after a rebuild. [control_center.vala: `set_caffeine`; wlhooks/protocols/idle_inhibit.c]
5. **Startup zoom replays on hotplug (verified).** `init()` runs per output, not per login. Use a static "boot done" flag. [wayfire-plugins/startup-zoom/src/startup-zoom.cpp: `init`]
6. **"External only" ignores the saved arrangement (verified).** The profile is only read for EXTEND; externals are placed left to right in enumeration order. [lumen-common/display_ctl.vala: `build_and_apply`]
7. **Brightness has no visible effect with the lid closed.** Keys and slider only drive the internal panel. [lumen-common/backlight.vala; lumen-osdctl/src/backends.vala]
8. **Notifications can vanish with their monitor.** One unpinned window, no monitor watch; banners may stay invisible until the stack empties. [lumen-notifications/src/layer_window.vala]
9. **Win+P picker stays on the primary OSD monitor**, not the focused one. [lumen-osd/src/window_group.vala: `reconcile`]
10. **Search margin uses the first monitor's height (verified).** Too low when that monitor is portrait. [lumen-search/src/window.vala: `place`]
11. **Effects freeze the output size at open.** Resolution, scale or rotation changes leave the backdrop wrong until closed. [fly/zoom/slide/curtain-peek]

## Input and session defaults

12. **No keyboard layout on a fresh install (verified).** Without an old `~/.config/wayfire.ini`, no `[input]` is seeded and xkb falls back to US, so the lock screen can reject a non-US password. Seed from `/etc/default/keyboard` or `localectl`. [lumen-lockscreen/data/bin/start-lumenshell.in:25-35]
13. **Fixes to the shipped `wayfire.ini` never reach existing users (verified).** It is copied once. Example: configs older than `exit = none` still end the session on Ctrl+Alt+Backspace.
14. **PrtSc needs `gtk-wl-capture` (verified)**, which is not a package dependency. [data/wayfire/wayfire.ini: `command_screenshot`]
15. **Caps Lock OSD reads the first `::capslock` LED (verified).** On the reference machine that is a mouse. Whether LEDs are synced is unknown. Treat caps as on if any LED is lit. The icon `keyboard-symbolic` is missing from Yaru and Adwaita; use `input-keyboard-symbolic`. [lumen-osd/src/state_watcher.vala: `discover`; presenter.vala:68; lumen-osdctl/src/backends.vala: `caps_lock_on`]
16. **Lock screen assumes PAM asks for one password.** Info messages only surface afterwards, so fingerprint login would look like a hang. [lumen-lockscreen/src/pam_auth.c: `lumen_conv`]

## Screen size

17. **The drawer doesn't adapt to small screens.** Fixed margins (200/130), 6x4 grid and 96 px icons need about 975 px of height (estimate); 1366x768 or 1080p at 125% loses the bottom row. Shrink margins, then icons, per window (`DrawerConfig` is static and shared). [lumen-drawer/src/drawer_config.vala]
18. **No overflow handling:** many taskbar entries push the tray off screen; Control Center is at least 560x560; long notification stacks run off the bottom. [panel.vala; control_center.vala:3-6; lumen-notifications/src/stack.vala]
19. **Pixel font sizes ignore text scaling.** [lumen-panel/src/style.css; lumen-common/draw.vala]

## Hardware, services, packaging

20. **No backlight hides unrelated buttons (verified).** Caffeine, night light and Do Not Disturb are built inside the brightness tile. Hide only the slider. [control_center.vala: `build_brightness_tile`]
21. **Runtime tools missing from the packages (verified for Debian).** `upower`, `xdg-utils`, `pciutils`, `rfkill`; `network-manager` and `bluez` are only Recommends. [packaging/debian/control; packaging/rpm/lumenshell.spec]
22. **Wi-Fi: nmcli locale and profile name ≠ SSID** are still open, see quality rating #2 and re-audit #4. Saved networks have the same problem: `saved_ssids`, `connect` and `forget` use profile names. [lumen-common/nmcli.vala]
23. **Bluetooth off relies on `rfkill` alone (verified)**; a failure is ignored. [btctl.vala: `set_powered`]
24. **Only the first adapter is used** for Ethernet, Wi-Fi and Bluetooth. [lumen-common/nmcli.vala; btctl.vala]
25. **TLP charge limits are hardcoded to `BAT0` (verified).** [lumen-settings/src/stores/power_sys.vala:125-130; pages/power_page.vala]
26. **Desktops without a battery still show the battery icon and tile.** [lumen-panel/src/components/battery/]
27. **Night light and curtain-peek need the GLES renderer**; under Vulkan or pixman they draw nothing. [night-light.cpp:124; curtain-peek.cpp:250]
28. **Wayfire metadata path is hardcoded** to `/usr/share/wayfire/metadata`. [lumen-settings/src/wayfire/wayfire_pages.vala:38]

## Checked and rejected (don't re-raise)

- **Taskbar entry lost when a window straddles two monitors.** Wayfire 0.10.1 assigns each toplevel to one output and sends leave before enter, so `window_list_set_output` is correct.
- **`Child name 'grid' not found in GtkStack`.** Harmless: `build_ui()` selects "grid" before `reload()` adds it. Delete that line to silence it. [lumen-drawer/src/window.vala:254]
