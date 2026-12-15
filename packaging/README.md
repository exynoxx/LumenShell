# Packaging

Build native `.rpm` (Fedora) and `.deb` (Debian/Ubuntu) packages of LumenShell.
Both drive the same `meson install`, so a built package installs every
`lumen-*` binary plus the session glue (`start-lumenshell`, the
`wayland-sessions` entry, and the Wayfire autostart snippet) — enough for a
display manager to list and launch a "LumenShell" session.

```
packaging/
├── make-tarball.sh        # source tarball (version read from meson.build)
├── build-rpm.sh           # → build/rpmbuild/RPMS/…
├── build-deb.sh           # → build/deb/*.deb
├── rpm/lumenshell.spec
└── debian/{control,rules,changelog,copyright,source/format}
```

All output lands under `build/` (git-ignored). Nothing touches system dirs.

## RPM (Fedora)

```sh
sudo dnf install rpm-build
sudo dnf builddep packaging/rpm/lumenshell.spec
packaging/build-rpm.sh
```

The C++ Wayfire plugins are ABI-tied to Wayfire's minor version, so the package
requires Wayfire 0.10.x: bump it on a Wayfire upgrade.

## DEB (Debian/Ubuntu)

```sh
sudo apt-get install dpkg-dev debhelper
# install Build-Depends from debian/control, then:
packaging/build-deb.sh
```

The Debian build includes the Wayfire C++ plugins (needs `wayfire-dev` >= 0.10,
in Ubuntu 26.04+). Plugins are ABI-tied to Wayfire's minor version, so the
package depends on `wayfire (>= 0.10), wayfire (<< 0.11)`: bump both on a
Wayfire upgrade.

## Versioning

dnf and apt only upgrade to a higher version, so bump it for every release, in
all three places (the build stops if they differ):

1. `version:` in the top-level `meson.build`
2. `Version:` in `rpm/lumenshell.spec` (keep `Release: 1`; add a `%changelog` entry)
3. a new top entry in `debian/changelog`
