# lumen-lockctl

Thin CLI (`src/main.vala`): `lock` / `status` to `org.lumenshell.Lock` via `LumenCommon.DbusCli.connect<LockProxy>` (`LockProxy` lives in `lumen-common/lock_proxy.vala`). Errors + exits non-zero if the daemon isn't running — never auto-spawns. No `unlock`: unlocking needs the password (or `loginctl unlock-session`). Built with lumen-lockscreen under `with_lockscreen`.
