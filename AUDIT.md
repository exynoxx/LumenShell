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
51. **[DONE]** `shrink` `AppEntry` has a hand-rolled lazy static colour cache. Two instance fields set in the constructor would do. ~15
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

1. **[DONE]** **Top-panel indicators on the wrong edge.** `draw_open_{dot,ticks,segments,pip,ember,shade}`, `draw_active_underline`, `draw_active_tint_bar` use `get_height() - …` and ignore `PanelConfig.at_top` (pill/caret/column/split honour it). Default config (shade + underline) is affected. One `edge_y(h, gap)` helper; flip the shade gradient too.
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

CLAUDE.md on master also documents `depth-push` (plugin, option, panel `wayfire-depth-push/*` calls — branch `tray-depth-reveal` only), describes `TrayReveal` as a circular reveal (code is scale-from-corner), and omits `lumen-common/{css,draw,monitors,lock_proxy}.vala`, `Palette`, `Ini`, the `common_base`/`common_gtk` groups; lockscreen theme lists `accent`/`entry-border` keys that don't exist.

---

# Quality rating — 2026-12-13

Scope: `master` @ `1f45c23`, read-only. Three parallel reviewers (panel/drawer/osd/notifications; common/settings/session/search/meson; plugins/wlhooks/lockscreen/polkit/tests). Question asked: *general code quality, simplicity first*. Items marked **(verified)** were re-checked by hand; the rest are reviewer findings. Already-listed items are cross-referenced, not repeated.

**Score: 6.5/10** (plugins+wlhooks+lockscreen 7, panel slice 6.5, common+settings 6). Full rebuild: zero Vala/C++ warnings (generated C uses `-w`). Strengths: comments record *why* and real hazards; careful state machines (`lock_gen`, search generation counters, sound in-flight/re-run flags); plugin duplication is reasonable given `common/` already holds the shared parts.

## Bugs / security (fix first)

1. **[DONE: `Lock1.Unlock`, `LockProxy.Unlock` and `lumen-lockctl unlock` removed]** **Password-free unlock over the session bus (verified).** `Lock1.Unlock()` → `manager.unlock_now()`; any same-user process can drop the lock. `lumen-lockctl unlock` is the only caller; logind Unlock has its own path [logind.vala:76]. Delete both. [lumen-lockscreen/src/dbus.vala:24-26; lumen-lockctl/src/main.vala:8,28]
2. **[DONE: libnm, nmcli gone]** **nmcli locale still open (verified)** — 2026-11-07 "nmcli locale" item. No `run_capture` in nmcli.vala passes an env; `run_connect` uses bare `spawn_sync`. `Proc.run_capture(argv, {"LC_ALL=C"})` like pactl. [lumen-common/nmcli.vala:105,157,190,215,224,267]
3. **Lockscreen password field hand-rolled.** Plain `Gtk.Text` + own Caps Lock detection; `Gtk.PasswordEntry` (non-pageable buffer, built-in caps warning) is already used by polkit-agent [lumen-polkit-agent/src/dialog.vala:106]. Password copied as immutable strings, never scrubbed. [lumen-lockscreen/src/widgets/password.vala:133,172-180; auth.vala:17; pam_auth.c:31]
4. **Hung PAM locks the user out.** `authenticating` cleared only in the callback; no timeout/cancel. [lumen-lockscreen/src/manager.vala:210]
5. **Plugin `/tmp` logs follow symlinks** — extends 2026-11-07 "Plugin logs" / #4: `fopen(path, "a")` on a predictable name lets another local user redirect writes. Move to `$XDG_RUNTIME_DIR` (as `diaglog.vala`). [wayfire-plugins/common/log.hpp:15]
6. **Hotplug leak confirmed by code** — re-audit #12 "Probable leak": AppBar connects to `ToplevelStore` and never disconnects; tray applets connect to shared services the same way. `control_center.vala:96` documents the fix but applies it to brightness only. [lumen-panel/src/components/panel.vala:303-306; wifi.vala:14; sound.vala:14; battery.vala:11; systray.vala:26]
7. **[DONE: retry keeps `hidden`]** **Hidden Wi-Fi retry likely drops `hidden yes`.** Bad-password re-prompt goes `prompt_password` → `connect_to(..., false)`. [lumen-settings/src/pages/networking_page.vala:240-242,273]
8. **`lumen-osdctl` exits 0 on DBus failure** — `send_show` returns void. [lumen-osdctl/src/main.vala]
9. **Small.**
    - `window_list.c` unchecked `calloc` [:241]; comment "Replay already-announced windows" vs code emitting the *un*announced ones [:323-327].
    - `idle.vala:422` hands an unowned delegate to C, which stores it globally — works only because the lambdas capture just `this`.
    - Search `hl.parse` result unchecked while `rgba()` beside it falls back [lumen-search/src/window.vala:301]; `toggle()` 500 ms timing hack [:108].
    - Settings sound page: own second `PactlClient`, blocking pactl in `build()` on the UI thread (pages are lazy since E1, still blocks on open) — extends A22. [sound_page.vala:21,58]

## Simplify

- **[DONE]** (drawing → `indicators.vala` with `edge_y()`; active state pushed from `AppBar.on_focused`, one colour-cache style) **`app.vala` (781 lines) god class**: window tracking, launch, drag, hover animation, tint sampling, colour matrix, all indicator drawing. Indicator *styles* stay (rejected above, product call); move drawing into an `indicators.vala` and fix re-audit #1 there with one `edge_y()`. [lumen-panel/src/components/app.vala]
- **Output modes**: settings `OutputMode` stores refresh as `double` and rounds back to mHz ×3 — breaks the "millihertz ints end to end" rule and is a 4th mode type beside `HeadMode`. Fold into A3. [lumen-settings/src/stores/output_manager.vala:12,21,23]
- **Config path outside `Paths`**: `~/.config/lumen-panel/pinned-apps.txt` built inline (wrong dir too, not `lumen-shell/`) — add to A9 with a migration read. [lumen-panel/src/components/panel.vala:297]
- `networking_page.vala` 633 lines for Wi-Fi + Ethernet + BT; `clear_box` re-inlined in `display_page.vala:144-149`; hand-rolled array joins [networking_page.vala:169-180,517-531]; Ethernet switch subtitle says "connected" not "enabled" [:407].
- Drawer Alt+1/2/3 cases triplicated [lumen-drawer/src/window.vala:306-320]; 113 lines of inline CSS while the panel uses resources [:1-114].
- `meson.build`: per-target `--pkg=` vala_args that Meson derives from `dependencies:`; `get_option(x).allowed() and dep.found()` — `found()` alone suffices with `required: feature`.
- `lumen-session run_best_effort` builds a string then `Shell.parse_argv` — pass argv. [lumen-session/src/main.vala:57-70]
- Naming: `sync_keyboard_mode()` only grabs focus [lumen-drawer/src/window.vala:177]; `private new bool has_default` shadows `Gtk.Widget.has_default` [lumen-notifications banner.vala:11].
- Empty catches that silently default: [lumen-osd/src/state_watcher.vala:56,68]. Logging mix — see A25.
- Style: `foo ()` vs `foo()` mixed within components (control_center/tray applets vs rest). Pick one.

## Tests

The three assert files fit the light-tests rule, but nothing covers the highest-risk code: PAM conversation (`pam_auth.c`), lock state machine, nmcli/pactl parsers. Cheapest high-value add: one parser test with da_DK-style fixtures. `fly_paths` NDEBUG — re-audit #12; also `build_by_default: false` [wayfire-plugins/fly-peek/meson.build:29].

# Conventions audit — 2026-12-20

Question: "is this the conventional way to do it?" Over-engineering secondary. Six parallel read-only reviewers; findings from code reading, not runtime.

**Already conventional (don't re-raise):** plugins use per_output_plugin_t, simple_animation_t, option_wrapper_t, scene nodes, view_2d_transformer_t, method_repository_t. Lockscreen: surfaces after `locked`, PAM on worker thread, delay inhibitor released on `locked`, ext-idle-notify. Polkit agent `UnixSession(XDG_SESSION_ID)`. Brightness via logind `SetBrightness`. Bluetooth via BlueZ DBus. App scopes via StartTransientUnit. Session target BindsTo/Before graphical-session.target. Settings: Adw widgets throughout, `systemctl --user restart`, wayfire.ini via KeyFile. Drawer/search: `AppInfo.get_all()` + `should_show()` + AppInfoMonitor. Search: GApplication + async SPARQL. Screenpicker matches xdpw `chooser_type=simple`. DisplayCtl integer mHz; `Json.Generator.to_file` atomic. Layer-shell setup. Panel drag via GestureDrag (not DnD). Clock minute-aligned + resume resync.

## Wrong convention, ranked

1. **No activation token on launch.** `app_scope_context(null)` → plain `AppLaunchContext`. Default to `Gdk.Display.get_default().get_app_launch_context()`; fixes drawer + panel at once (search already right). Running single-instance apps not raised. [lumen-common/desktop_exec.vala:28; callers lumen-drawer/src/appentry.vala:20, lumen-panel/src/components/app.vala:165]
2. **[DONE: libnm branch]** **Wi-Fi via nmcli text** → NM DBus (libnm.vapi installed, or GDBus like btctl). PSK in `/proc/<pid>/cmdline` [nmcli.vala:245,257]; BAD_PASSWORD matches English stderr but no `LC_ALL=C` — nmcli errors are translated (da .mo installed) [:278-285]; connection NAME treated as SSID ("Foo 1" breaks) [query_connected/saved_ssids/connect]; TTL cache+mutex, poll, monitor-restart exist only for spawn cost [:82-126]. [lumen-common/nmcli.vala, wifi_service.vala]
3. **[DONE: libpulse; BT auto-switch kept, osdctl uses libpulse]** **Sound via pactl/wpctl/parec text** → libpulse + glib mainloop (vapis installed; pipewire-pulse serves it), `PA_STREAM_PEAK_DETECT` for meter. Refresh spawns clients whose events must be filtered [sound_service.vala:90-102]; `-f json` drops non-ASCII; spawn per slider write; dies without pulseaudio-utils. BT auto-switch [sound_service.vala:129-140] duplicates WirePlumber policy, run by panel *and* settings. Osdctl volume: 3–4 pactl per keypress + hand clamp [lumen-osdctl/src/backends.vala:228-267] — `wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+` on PipeWire.
4. **Osdctl anti-repeat lock covers all actions** (bug). `lockf(F_TLOCK)` also gates `--display-mode/--display-current/--display-picker/--caps-lock`; Win+P silently skipped while a volume/brightness key repeats. Lock only volume/brightness. [lumen-osdctl/src/main.vala:162-165]
5. **OSD watches a different backlight than the writer.** `discover()` = first `/sys/class/backlight/*`; writers use `Backlight.find()` ranking → wrong/spurious pills on acpi_video0+intel_backlight or ddcci. Use `find()`. 2 Hz poll forever; gsd-power uses udev `backlight` change events (poll acceptable). [lumen-osd/src/state_watcher.vala:28,71-92]
6. **Session lookup by caller.** `backlight.vala` uses `session/auto` (panel runs outside session; `auto` display-session fallback needs systemd ≥252; also sync call per slider tick). `logind.vala` falls back to `GetSessionByPID`. Both break the "XDG_SESSION_ID, never PID" rule → `GetSession($XDG_SESSION_ID)` async. [lumen-common/backlight.vala:65; logind.vala:45-58]
7. **Night light is a scene node, not gamma LUT.** Screenshots/screencast/portal share amber; blocks direct scanout. LUT = `wlr_output_state_set_gamma_lut`/wlr-gamma-control (wlsunset). Fade is a fair reason to keep node — accept knowingly. Hotplugged output while on gets OFF instance (`enabled` plugin-level) [:730]. [wayfire-plugins/night-light/src/night-light.cpp:494-585,678-684]
8. **Peek snapshots bake root-level nodes.** `capture_output*` renders `scene()` root → night-light tint (and move drag node) frozen in, then tinted again live → double amber in all four drawer peeks. Curtain [:524]/slide [:244] capture OVERLAY while it stays live → doubled OSD/notification; zoom/fly drop OVERLAY. Capture `node_for_layer(...)` subtrees or disable root nodes during capture. [wayfire-plugins/common/peek_helpers.hpp:115-118,131-134]
9. **wlhooks toplevel model incomplete.** Announces once, only when title *and* app_id set; later app_id change dropped; `parent` ignored → untitled windows never shown, LibreOffice/Electron stuck on stale icon, dialogs inflate counts + cycle targets. Announce on first `done`, add "changed" callback (new entry point, keep signatures), skip/group parented. No minimize request → click-focused-to-minimize impossible. [wlhooks/protocols/window_list.c:16-22,50-54; wlr_toplevel.c:42]
10. **app_id → .desktop fallback is unordered prefix match.** `AppInfo.get_all()` case-insensitive prefix → wrong app when ids share prefix; Flatpak/Electron (`discord` → `com.discordapp.Discord`) get generic icon. Convention (GNOME WindowTracker): exact → lowercase → `StartupWMClass` → last reverse-DNS segment → `DesktopAppInfo.search()`. [lumen-panel/src/utils.vala:20-38]
11. **Settings write wayfire.ini per keystroke/spin step.** `IniStore.put()` = load+set+save; Wayfire reloads each write; xkb gets half-typed `ctrl:nocaps`. Power page: two cycles per step. One debounce in `SettingsRows`/`IniRows.put`/`JsonRows.write_*` (pattern exists: generic_section_page.vala:46) + `EntryRow show_apply_button` (users_page.vala:51 does). [lumen-settings/src/pages/input_common.vala:21,30,108; keyboard_page.vala:49,120; wayfire/plugin_page.vala:154,238; panel_page.vala:105; power_page.vala:41-47]
12. **wlhooks roundtrip on GDK's default queue.** Dispatches GDK events re-entrantly inside init. Use private `wl_event_queue` + wrapper proxy, then `wl_proxy_set_queue(p, NULL)` (output_management.c already does). Latent: global handler table never reset — `init_toplevel_with_display` + `idle_notify_init` in one process binds second manager → every window announced twice (no binary does this today). [wlhooks/registry.c:72-80; protocols/idle_inhibit.c:32-41]
13. **Panel search button spawns `lumen-search --toggle`.** → `org.freedesktop.Application.ActivateAction("toggle")` on `org.lumenshell.Search` (or DBus service file `SystemdService=lumen@search.service`). If unit not up, spawned instance becomes primary in panel's cgroup and dies with panel restart. Search's 500 ms unfocus guard [lumen-search/src/window.vala:108] is a workaround for this. Wayfire binding stays a command. [lumen-panel/src/components/search/search.vala:11]
14. **`KillMode=process` obsolete + garbled comment.** Since 3ddd9cc apps move into `app-lumen-*.scope`; default `control-group` is conventional. `process` leaves `pactl subscribe`/`nmcli monitor`/osdctl helpers alive until PDEATHSIG, "left-over process" warnings. Only protects spawn→scope race. [data/systemd/lumen@.service.in:15-18]
15. **Env cleanup incomplete.** Autostart imports whole env; `stop_session` unsets 7 → `XDG_CURRENT_DESKTOP=LumenShell`, `XDG_SESSION_DESKTOP`, `XDG_SESSION_TYPE`, `GSK_RENDERER=gl` leak into next desktop's services (linger / quick re-login). Add to `unset-environment` or import a named list (uwsm/sway-systemd). [lumen-lockscreen/data/bin/start-lumenshell.in:57-58; data/wayfire/wayfire.ini:18]
16. **`WayfireIpc.send_method` blocks GTK main thread**, no timeout, from click/key handlers → Wayfire stall freezes panel/drawer. Async streams or socket timeout. Root CLAUDE.md says "no-op if env unset" but code guesses socket path [:13-18]. [lumen-common/wayfire_ipc.vala:22-68]
17. **Notifications spec gaps.** No `ActivationToken` signal before `ActionInvoked`, `desktop-entry` ignored → click doesn't raise app [main.vala:264]. `image-data`/`image_data`/`icon_data` ignored → no Chromium/Electron/Firefox avatars; precedence image-data > image-path > app_icon via `Gdk.MemoryTexture` [dbus_service.vala:18-27]. `file://` via `substring(7)`, no percent-decode → use `File.new_for_uri` [banner.vala:252]. `resident` ignored [main.vala:266]. [lumen-notifications/src/]
18. **Overflow notifications leak.** Banners pushed past `MAX_VISIBLE` leave screen but stay in store; expire 0/critical never closed, never shown, no `NotificationClosed`. Close (reason 2) or add history. [lumen-notifications/src/stack.vala:384-387]
19. **SNI deviations.** `ItemIsMenu` ignored → left click `Activate` instead of menu (nm-applet/Ayatana do nothing) [sni_item.vala:76,102]; `Status=Passive` never hides [:154]; `StatusNotifierItemRegistered` sends bare path, KDE sends `bus/path` [sni_watcher.vala:44-45,64]. Menus: hand-built Popover+Button rows → `GMenuModel` + `GActionGroup` in `Gtk.PopoverMenu` (keyboard nav, a11y, real submenus; `radio-checked-symbolic` non-standard) [sni_menu.vala:38-171]. [lumen-panel/src/components/sni/]
20. **Caps-lock double path races.** Binding reads LED at key press (before compositor updates) + 500 ms poll → double pill, sometimes OFF then ON. Drop binding, keep poll. [data/wayfire/wayfire.ini:56-57; lumen-osd/src/state_watcher.vala]
21. **ScreenSaver interface incomplete.** No `ActiveChanged(b)`, `Lock`, `SimulateUserActivity`, `GetActiveTime` → Chromium/players miss lock state; xdg-screensaver gets UnknownMethod. ~6 lines. [lumen-lockscreen/src/dbus.vala:36-85]
22. **App idle inhibits rely on Wayfire quirk.** Inhibitor on never-mapped surface; spec says visible only. Wayfire fix silently breaks video/meeting DPMS block. Robust: small plugin IPC to inhibit idle. Check on every Wayfire upgrade. [lumen-lockscreen/src/idle.vala:492-502]
23. **Caffeine inhibitor dies on monitor change.** Created on panel window's `wl_surface`; `rebuild_windows()` on every monitor change destroys it; button still "on". Re-apply on `notify["root"]`/`map`. [lumen-panel/src/components/control_center/control_center.vala:212-221]
24. **Toggle-during-close lost in 5 of 7 plugins.** fly-peek (343f0a3) + depth-push reverse; curtain [:471-483], slide [:192-204], zoom [:139-151], desktop-peek, panel-push return noop. Fix: `anim.animate((double)anim, 1.0)`, state OPENING, re-add hook.
25. **startup-zoom re-arms per output instance.** Hotplug/reload zooms next view within `grace_ms`. Plugin-level "ran" flag. Also raw `wl_event_loop_add_timer` → `wf::wl_timer<false>`; core `view_mapped` per output → `output->connect`. [wayfire-plugins/startup-zoom/src/startup-zoom.cpp:57-60,72-78]
26. **Notifications name can be lost.** `DO_NOT_QUEUE`, not DBus-activatable; if mako/dunst ship `org.freedesktop.Notifications.service`, an early `Notify` activates them → lumen-notifications crash-loops to start limit. Order unit early or document conflict. [lumen-notifications/src/main.vala:121]

## Smaller bugs

- Panel logs every window title (email subjects, private tabs) via `stdout.printf` → `debug()`. [lumen-panel/src/wl/toplevels.vala:63,69]
- Drawer `short_name` byte `substring(0,20)` splits UTF-8; redundant with `apptile` ellipsize+`max_width_chars(20)` → delete. [lumen-drawer/src/appentry.vala:12-14]
- Drawer sort `strcmp(ascii_down())` → `collate()`; drawer `get_display_name()` vs search `get_name()`. [lumen-drawer/src/main.vala:52]
- Settings >100% volume: one `spawn_detached` pactl per tick, bypasses `Coalescer` → last value can lose. Route via coalescer max=150. [lumen-settings/src/pages/sound_page.vala:109 → lumen-common/sound_pactl.vala:312]
- Settings sound `GestureClick` on `Gtk.Scale` may be cancelled by scale's own gesture → `dragging` stuck. `Gtk.Range::change-value` fires on user input only, removes `syncing` guards. [sound_page.vala:407]
- Settings Wayfire plugin detail likely double HeaderBar (outer pane + pushed NavigationPage). Unverified. [window.vala:37-39; wayfire/wayfire_pages.vala open()]
- Settings display `persist()` doesn't write `scale`; ini live-reload on Keep may reset scale before lumen-session reapplies. Unverified. [display_page.vala:339-364]
- Blocking on UI thread: settings `localectl list-locales` sync [users_page.vala:76]; `wifi_service.forget()` sync nmcli [:118]; notifications page `Bus.get_sync`+`call_sync` timeout −1 (25 s freeze) [notifications_page.vala:49,60]; panel UPower/ppd `for_bus_sync` at startup [battery_service.vala:85; power_profile.vala:111]; `accounts.vala` sync `FindUserByName` per call (cache path).
- Search `place()` uses monitor 0 height while compositor places on focused output. [lumen-search/src/window.vala:121-125]
- Screenpicker hover moves focus+selection → mouse across tiles changes "Share" target. [lumen-screenpicker/src/picker.vala:227-229]
- `transformed_views.hpp` unmap handler `drop(view)` destroys its own running `std::function` (UB). Defer erase, or one output-level `view_unmapped_signal`. [wayfire-plugins/common/transformed_views.hpp:62-71]
- `output_management.c`: `finished` modes keep slot, `for_each_mode` doesn't skip (`if (!mode->proxy) continue;`); `head_mode` append-only cap 128 [:90-94,322-331]. `output.c`: `wl_output_destroy` → `release` for v≥3 [:73]; `MAX_OUTPUTS 8` silent drop [:8]. `wlr_toplevel.c:62` `on_finished` doesn't destroy manager.
- `ipc_wrapper.hpp` fini unregisters shared `lumen-peek/*` even if another plugin owns them; add `LOGW` on duplicate. [wayfire-plugins/common/ipc_wrapper.hpp:76-82]
- fly-peek `g_grids` file-scope global; `std::rand()` unseeded → same scatter every session. [fly-peek.cpp:48,353]
- PAM answers echo-on prompts with password → OTP/2FA always fails (swaylock does same; document). [lumen-lockscreen/src/pam_auth.c:401-403]. Polkit `echo` ignored → visible prompts masked [lumen-polkit-agent/src/auth_flow.vala:177].
- Clock misses wall-clock jumps/TZ change (GLib caches TZ) → `TFD_TIMER_CANCEL_ON_SET` + watch `/etc/localtime`. Low. [lumen-panel/src/components/clock/clock.vala:39-50]
- App icons resolved once (pre-realize `scale_factor`), no `notify["scale-factor"]`/icon-theme `changed` → stale/blurry. `set_from_gicon` or add handlers. [lumen-panel/src/components/app.vala:185-199]
- `users_page.vala:202` comment "no gio-unix" is false (linked) → `new DesktopAppInfo(aid)`, drop loop.
- `power_page.vala:27-28` `set_value`+`save()` on stale snapshot, bypasses `put()`.
- `paths.vala:66` hard-coded `/usr/share/` fallback → `get_system_data_dirs()`; config dir `0755` → `0700` [:47].
- `lumenshell-session.target` lacks `Wants=/After=graphical-session-pre.target`.
- `damage_whole()` per frame → `damage_node(node, bbox)` (nit). [curtain:580, slide:307, zoom:257, fly:375, depth-push:220, night-light:610]

## Over-engineering

- **[PARTLY DONE `a5d37e2`: drawing moved to indicators.vala, one colour cache; styles kept (product call), CSS-class conversion not done]** **Indicator styles**: 9 active × 9 open × 3 hover, ~500 lines hand-drawn [app.vala:226-779]; `compute_tint` GPU render + download for one style [:666-697]; two colour caches (`lazy_color`/`*_loaded` [:201-224,280-285] vs plain statics [:254-287,723]) — CLAUDE.md says plain statics safe in widget subclasses, comment at :201 contradicts. `ACTIVE_GLASS_TOP/BOT` hard-coded [:721-722]. Keep 2–3, as CSS classes.
- **[DONE `a5d37e2`: active state pushed from AppBar.on_focused, only changed entries redrawn; lift/press still drawn]** **State computed in `snapshot()`**: `is_active()` store lookup per frame, animation started in draw; every focus change `queue_draw()`s all entries. → toggle `.active/.running/.multi` classes on affected entries. Lift/press tick animation → CSS `transform`+`transition`. [app.vala:305-311,413-449; panel.vala:87-96]
- **Custom-drawn stock widgets**: `cc_slider` → `Gtk.Scale` (gains scroll/keyboard/a11y); `segmented_control` → `.linked` ToggleButtons; `progress_bar` → `Gtk.ProgressBar`/`LevelBar`; text_field focus glow → `:focus-within` [:294-307]; tray resting box `measure()` in `snapshot()` → CSS bg [tray.vala:137-157]; no-op `queue_draw()` in `size_allocate`. Notification `Banner.snapshot` hand-draws bg/border [banner.vala:323-350] → CSS. [lumen-panel/src/widgets/]
- **[DONE: gone with libnm/libpulse]** **Duplicate watcher machinery**: WifiService + SoundService each watch+debounce+poll+5 s restart. Vanishes with #2/#3; else fold into `LineWatcher`.
- **btctl**: sync GDBus on `Proc.off_main` threads though GDBus is async; `GetManagedObjects` per op to map MAC→path [:177]. Store path in `BtDevice`, `call.begin`. rfkill CLI fine.
- **Private logs**: `diaglog.vala` (~77 lines, tmpfs, never in journal) → `debug()`/`message()`, `journalctl --user -u lumen@lockscreen`. Plugins `common/log.hpp` `/tmp/wayfire-<name>.log` reopen per line, unbounded, predictable path → `LOGI/LOGD`.
- **Drawer foreign-toplevel binding** (toplevels.vala 61 lines + wlhooks dep) only to re-grab entry focus → `notify["is-active"]` + `focusable=false` tiles (verify BOTTOM ON_DEMAND activates). [lumen-drawer/src/wl/toplevels.vala; window.vala:163-183]
- **Drawer search** reimplements matching worse: ASCII prefix + `PatternSpec` on name only → "browser"/"terminal" find nothing. `DesktopAppInfo.search()` or reuse lumen-search `fuzzy.vala` + `AppIndex.load` keywords. [lumen-drawer/src/searchdb.vala]
- Drawer per-window `AppEntry` arrays (stale reason, comment window.vala:185); `SearchDb` fixed array + unowned alias forces rebuild (window.vala:204).
- Search full file index in memory, full reload if >60 s on toggle → `Tsparql.Notifier` incremental. Client-side fuzzy itself justified (DESIGN.md). [lumen-search/src/index.vala:135-155; window.vala:112]
- **AccountsService last-session write**: sync system-bus `SetXSession`/`SetSession`; only LightDM reads it, GDM records itself. Delete unless LightDM is a goal. [lumen-session/src/main.vala:56-61; accounts.vala:108]
- `/etc/lumenshell/pre-start.d` hook, no users. [start-lumenshell.in:16-21]
- Settings: `InputSection` subclass only wraps `new IniRows(...)` [input_common.vala:157]; `PluginPage`/`GenericSectionPage` implement `SettingsPage` for `build()`+`title` only; `WayfirePluginsPage` 5 parallel maps; `FileRow` single user. Groups-in-Box-in-group rebuilt + signature diffing → keep groups, toggle `visible` [networking_page.vala:66,85-86,135-143,495-499; display_page.vala:43-46]. Hand-built Keep/Revert bar → `Adw.AlertDialog` countdown [display_page.vala:67-95]. `multi_row` sensitive by hand → `bind_property` [panel_page.vala:180-197]. `restart_target()` returns binary then `replace("lumen-","")` → return unit instance; `spawn_command_line_async` hides failure. `Gtk.Spinner` → `Adw.Spinner`.
- Drawer Ctrl+click pkexec: root GUI apps discouraged on Wayland, bypasses DBusActivatable, ignores `Terminal=true`, hands Wayland socket to root; always-visible hint advertises it. Product call. [lumen-drawer/src/appentry.vala:29-60; window.vala:263]
- Notification sanitizer ~135 lines hand HTML→Pango [utils.vala:12-145]: acceptable (mako/dunst similar).
- Keep (justified): settings `ComboRow` wrapper, `SettingsRows` base, `JsonStore` changed-key merge, IniStore unparseable-line fallback; plugin `ipc_wrapper`/`transformed_views`/`peek_helpers`/`blur_backdrop`; curtain shader; fly-peek slicing; `LineWatcher`+PDEATHSIG, `Coalescer`, `DbusCli`.

## Product calls (unconventional, documented trade-offs)

- Settings apply by unit restart, not live reload (FileMonitor or `ExecReload=kill -HUP` + `Unix.signal_add`). Notifications restart drops on-screen banners; panel flickers. [window.vala:29-35; wallpaper_page.vala:167]
- Display layout in two places (wayfire.ini `[output:*]` + display-profiles.json); GNOME/kanshi use one. Needed for boot before lumen-session.
- `config_apply` blocking roundtrip (~1 s) on GTK thread in settings/osd/osdctl; private queue dispatched only on `refresh()`. [wlhooks/protocols/output_management.c:373-385]
- Brightness 1 Hz sysfs poll only while slider shown (udev = event-driven alternative).
- Settings display page 1 s blocking roundtrip, only while page shown [display_page.vala:109].

## Stale docs

- `lumen-settings/CLAUDE.md` "Restart" still documents `pkill; setsid -f` + 15-char comm trick (code uses systemctl). `page.vala:9` "kills and respawns". "Pages are built eagerly" comments (sound_page:63, networking_page:88, wallpaper_page:84, about_page:9) — lazy since window.vala:70.
- `lumen-panel/CLAUDE.md`: `TrayReveal` + depth-push "only on tray-depth-reveal branch" — on master.
- Root CLAUDE.md Wayfire IPC "silent no-op if env unset" — code guesses path [wayfire_ipc.vala:13-18].
- `lumen@.service.in:15-17` comment garbled (two half-sentences).
- `lumen-background/` = PLAN.md only (plan, keep). `junkyard/` = 2 zips.
