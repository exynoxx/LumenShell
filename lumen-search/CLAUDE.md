# lumen-search

Spotlight-style launcher/file search. Resident GTK4 layer-shell app (`org.lumenshell.Search`, OVERLAY, `KeyboardMode.ON_DEMAND` — Wayfire focuses it on map; focus loss dismisses like Esc). `--toggle` shows/hides; `--query <text>` runs headless, prints ranked results. Triggered by the panel magnifier button (`lumen-panel/src/components/search`) and Wayfire `<super> KEY_SPACE` (`autostart.ini`). Built under `with_search` (needs `tinysparql-3.0`). Design: `DESIGN.md`. Config `Paths.search_json()`, read only at startup.

- Files: LocalSearch3 (tracker-miners) index read over SPARQL, held in memory, fzf-v2 fuzzy match; content search via the FTS index.
- **Junk is a strict tier**: junk-rule matches (caches, build dirs, dotfiles…) always rank below every non-junk result in a section. Type words (`pdf`, `image`, …) filter by type.
- `fuzzy`/`types`/`junk`/`query`/`rank` .vala = UI-free `search_core_source`, tested by `tests/search_core.vala` (`search-core`).
- Panel button must **claim** the press (`Gtk.EventSequenceState.CLAIMED`) or the tray row also opens the Control Center; `TrayBar`'s hover check skips `tray-search` like `systray`.
