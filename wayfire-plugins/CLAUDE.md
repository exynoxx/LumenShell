# wayfire-plugins/

C++17 Wayfire `shared_module`s, one per meson option `with_<name>`: plugin `wayfire-<effect>`, module `libwayfire-<effect>.so`, metadata `metadata/wayfire-<effect>.xml` (option defaults/ranges live there). None links against the rest of the tree. IPC verbs are registered through Wayfire's `ipc` plugin (must be in `core/plugins`) and reply `{"result":"ok"|"noop"}`. Which Vala binary sends which verb: see "Cross-binary triggers" in the root CLAUDE.md.

| Plugin | Effect | IPC verbs |
|---|---|---|
| desktop-peek | Slides workspace windows toward the 4 corners round-robin (TL,TR,BL,BR). No input grab; click/keybinding dismisses. Keybinding-only (`<super> KEY_D`), no Vala caller. | `wayfire-desktop-peek/{toggle,start,stop}` |
| curtain-peek | Freezes a screenshot, splits it down a seam, slides halves apart (GLES cloth/fold shader) over the live drawer. Snapshot assumes output transform NORMAL (rotated unsupported); each output peeks independently. | `lumen-peek/{toggle,start,stop}` |
| slide-peek | Foreground (windows+panel, not wallpaper) slides off one edge while the drawer slides in from the opposite edge over the stationary wallpaper. | `lumen-peek/{toggle,start,stop}` |
| zoom-peek | Launchpad-style: drawer zooms from `initial_scale` to 1×; as it lands the frozen wallpaper+windows snapshot (front of BACKGROUND) cross-fades to a blurred, dimmed copy. Blur built **once per open** via bilinear-`blit` down/upsample pyramid, no shaders. WORKSPACE disabled while open; panel (TOP) stays live, excluded from snapshot. | `lumen-peek/{toggle,start,stop}` |
| fly-peek | Same blur backdrop (`common/blur_backdrop.hpp`) while drawer icons fly in from the nearest edge, inner rings first; close replays backwards. Compositor sees the drawer as one surface, so while animating the real drawer node is disabled (no input, frame callbacks sent by hand) and a tiles node draws its buffer zero-copy sliced per cell via `wf::texture_t::source_box` (falls back to render-to-buffer if subsurfaces or crop/transform). Cell rect from lumen-drawer's `lumen-peek/grid` report. `duration` must stay `linear` — easing is per icon. `scatter`: rays from grid centre, each wobbled <0.45× the angle to its nearest neighbour so no paths cross; wobble keyed per ray, re-seeded per open; pure math in `src/fly_paths.hpp`, test `fly-paths`. | `lumen-peek/{toggle,start,stop,grid}` |
| startup-zoom | One-shot zoom-from-centre of initial views on boot, then disarms. Scale centred on the output (whole desktop zooms as one picture); late-mapping views catch up to current progress. | none |
| panel-push | Slides the foreground off one edge to expose the panel, excluding the panel itself (`exclude_app_id`). | `wayfire-panel-push/{toggle,start,stop}` |
| night-light | Warm tint: full-output GLES quad at the front of the scene root (above OVERLAY and move's drag node, re-raised on `root_node_update_signal`), MULTIPLY blend (`dst * tint`: whites go amber without dimming). Fades, fans out to all outputs (own IPC registration, not `ipc_plugin_t`). Per-frame damage hook only during a fade. | `wayfire-night-light/{toggle,start,stop}` |

`lumen-peek/{toggle,start,stop}` is the method-agnostic drawer-reveal verb set (curtain/slide/zoom/fly-peek all `ipc_plugin_t("lumen-peek")`, no plugin-named verbs) so Vala never names the reveal method. **Load only one** — the later registration wins. `lumen-peek/grid` is fly-peek only; elsewhere it's a harmless unknown-method reply.

## Layout / common

- **Every plugin keeps its own `meson.build` on purpose** — self-contained plugins overrule dedup; don't collapse. Root `meson.build` only collects enabled names and `subdir()`s each. Single TU `<name>/src/<name>.cpp`.
- `common/ipc_wrapper.hpp` — `lumen::ipc_plugin_t<Instance>`: per-output plugin registering `<prefix>/{toggle,start,stop}`, routed to the active output's instance.
- `common/` header-only shared code: `log.hpp` (`lumen::file_log`, `/tmp/wayfire-<name>.log` — correlate with Vala side), `blur_backdrop.hpp` (zoom/fly: opaque node so it culls the wallpaper below; `build_blur` pyramid with dim baked in), `peek_helpers.hpp` (curtain/slide/zoom/fly: find/show/focus bottom view, capture helpers), `transformed_views.hpp` (desktop-peek, panel-push, startup-zoom: views each carrying one named 2D transformer, self-dropping on unmap).

## Traps

- **`wf::scene::set_node_enabled` is a counter, not a flag** — every hide needs exactly one show, or the node can never be hidden again.
- **ABI pinned to build-time headers** (Wayfire ≥ 0.10, `WAYFIRE_API_ABI_VERSION`): Wayfire refuses plugins built against another ABI → rebuild after every Wayfire upgrade.
- Hidden build prereqs: **`glm-devel`** (Wayfire headers include `<glm/...>`, `wayfire.pc` doesn't list it) and `wlroots-0.19` dev.
- Never mutate view geometry: animate `view_2d_transformer_t` (or a custom GLES node) keyed off the **transition value, NOT `anim.progress()`** — progress always runs 0→1 and breaks the restore direction.

`depth-push`: CC-open desktop sink + veil (`wayfire-depth-push/{start,stop}`), driven by lumen-panel's `TrayReveal`.

`pixdecor`: vendored third-party (MIT, soreau/pixdecor @ 7ed784a, last 0.10-compatible commit); multi-file, not `wayfire-`-prefixed (ini section `[pixdecor]`). Don't restyle it; re-vendor to update.
`cursor-shape`: implements wp-cursor-shape-v1, which Wayfire 0.10 lacks; without it GTK >= 4.20 draws its own cursor ~1.75x too big (inverted scale in gdk/wayland/gdkcursor-wayland.c). Listeners are static and detach on the manager's destroy signal: wlroots asserts on it at display teardown, after plugins are freed.
