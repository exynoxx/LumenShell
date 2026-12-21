# lumen-background — status and future work

**Done** (GTK4, replaces wf-background):

- `lumen-background/src/main.vala`: one BACKGROUND-layer surface per monitor, one shared
  texture, live reload of `wallpaper.ini` through a `FileMonitor`, no timers.
- `lumen-common/wallpaper_crop.vala`: `WallpaperView` reads `[wallpaper]` (`image`,
  `fill-mode` cover|contain|stretch, `focus-x`/`focus-y` 0..1 as a share of the slack,
  `zoom` >= 1, cover only) and holds the one crop rule. The daemon, the settings
  preview and picker, and the lock screen's blurred backdrop all use it.
  Test: `tests/wallpaper_crop.vala` (`meson test -C build wallpaper-crop`).
- `lumen-settings/src/widgets/crop_miniature.vala` + `pages/wallpaper_page.vala`: fill
  mode and zoom rows, and in cover mode a picture-shaped miniature with a draggable
  screen-shaped outline; picking a new picture resets focus and zoom.
- Started as `lumen@background.service` from `lumenshell-session.target`.

**Known ceilings** (`ponytail:` in main.vala): the picture is decoded at full size;
one focus applies to every monitor.

**Future work:** the slideshow below. wf-background's slideshow went with it, and the
settings page no longer offers one. Keys it would add: `slideshow`, `slideshow-folder`,
`slideshow-interval` (s), `slideshow-shuffle`, `fade-ms`.

## Slideshow

- **Folder scan.** Non-recursive, the same filter as the page's `collect_images`
  (`image/*` by fast-content-type, not hidden), sorted by name. Rescan when the list
  wraps, so new files appear without a restart.
- **Timer.** `Timeout.add_seconds(slideshow-interval)`, restarted on reload.
- **Shuffle.** Fisher–Yates the list once per pass with `GLib.Random.int_range`, so
  nothing repeats until every image has shown. If the new pass would start with the
  image just shown, swap it with the second entry.
- **Start position.** If `image` is inside the folder, start there. Otherwise start at
  the first file.
- **Cross-fade.**
  1. Once the next texture decodes, record `fade_start = frame_clock time`.
  2. Each view adds a tick callback that calls `queue_draw` until `t ≥ fade-ms`.
  3. Snapshot: `push_cross_fade(p)`, draw prev, `pop()`, draw next, `pop()`, with
     `p = t/fade-ms` eased (ease-in-out cubic).
  4. `fade-ms = 0` means a hard cut.
  5. A config reload that changes `image` mid-fade starts a new fade from whatever is
     current.
- **Where focus applies.** `focus-x/y` and `zoom` belong to **the file named by
  `image`**. When the slide being drawn is not `image`, it is drawn with cover at
  `fx = fy = 0.5`, `z = 1`.

**Why focus is stored per one image, not per image.** The alternative is a map from
each image to its focus.
- `GLib.KeyFile` key names cannot reliably hold arbitrary paths (`=`, `[`, `]`, and
  leading or trailing spaces). That would need a separate JSON file with a `Paths`
  getter, and garbage collection for deleted images.
- Nobody has asked to tune every slide.

Single-focus storage is three keys with one rule. The settings page resets
`focus-x=0.5`, `focus-y=0.5`, `zoom=1` (`remove_key`) whenever `image` changes, so a
focus can never apply to the wrong picture. Upgrade path: a
`wallpaper-focus.json` map keyed by path. Add it if someone wants a per-slide focus.
