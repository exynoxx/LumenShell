
#!/usr/bin/env python3

import subprocess
import sys
import os

def detect_distro():
    try:
        with open('/etc/os-release') as f:
            fields = dict(line.rstrip('\n').split('=', 1) for line in f if '=' in line)
    except FileNotFoundError:
        fields = {}
    ids = (fields.get('ID', '') + ' ' + fields.get('ID_LIKE', '')).strip('"').replace('"', '').split()
    for distro_id, family in (('ubuntu', 'ubuntu'), ('debian', 'ubuntu'),
                              ('fedora', 'fedora'), ('arch', 'arch')):
        if distro_id in ids:
            return family

    print("Error: Could not detect distribution.  Supported:  Ubuntu, Fedora, Arch Linux")
    sys.exit(1)

def run_command(cmd, use_sudo=True):
    if use_sudo and os.geteuid() != 0:
        cmd = ['sudo'] + cmd
    
    print(f"Running: {' '.join(cmd)}")
    try:
        subprocess.run(cmd, check=True)
        return True
    except subprocess.CalledProcessError as e:
        print(f"Error running command: {e}")
        return False

def install_ubuntu():
    print("Installing dependencies for Ubuntu/Debian...")
    
    packages = [
        'build-essential',
        'meson',
        'ninja-build',
        'pkg-config',
        'valac',
        'libglib2.0-dev',
        'libgee-0.8-dev',
        'libjson-glib-dev',
        'libwayland-dev',
        'libwayland-bin',
        'wayland-protocols',
        'libgtk-4-dev',
        'libadwaita-1-dev',
        'libgtk4-layer-shell-dev',
        # lumen-settings' Wayfire plugin pages parse the metadata XML.
        'libxml2-dev',
        # lumen-settings' shortcut recorder names keys via libevdev.
        'libevdev-dev',
        # Sound + network backends.
        'libpulse-dev',
        'libnm-dev',
        'wayfire',
        'wf-shell',           # wf-background (wallpaper)
        # C++ Wayfire plugins: headers + wlroots, plus glm which the Wayfire
        # headers #include but wayfire.pc does not list.
        'wayfire-dev',
        # Ubuntu/Debian version the wlroots dev package; the unversioned name
        # is the fallback. Whichever apt doesn't know is skipped below.
        'libwlroots-0.19-dev',
        'libwlroots-dev',
        'libglm-dev',
        # lumen-search (tinysparql-3.0) + the LocalSearch file index it reads.
        'libtinysparql-dev',
        'localsearch',
        # Runtime tools the panel/osdctl/settings shell out to.
        'pulseaudio-utils',   # parec (Settings' input meter)
        'bluez',              # bluetoothd (DBus)
        'network-manager',
        'pkexec',
        'pciutils',           # lspci (Settings > System)
        'libpam-gnome-keyring',
        'xdg-desktop-portal',
        'xdg-desktop-portal-gtk',
        'xdg-desktop-portal-wlr',
        # Audio + screen sharing (portal ScreenCast streams over PipeWire).
        'pipewire',
        'pipewire-pulse',
        'wireplumber',
        # lumen-lockscreen: session-lock header + PAM (build),
        # keyring/accounts (runtime).
        'libgtk4-session-lock-dev',
        'libpam0g-dev',
        'gnome-keyring',
        'accountsservice',
        # lumen-polkit-agent (build-time .pc + headers).
        'libpolkit-agent-1-dev',
        'libpolkit-gobject-1-dev',
    ]

    # apt-get aborts the WHOLE install on one unknown name, so drop the names
    # this release doesn't have instead of installing nothing.
    run_command(['apt-get', 'update'])
    known = [p for p in packages
             if subprocess.run(['apt-cache', 'show', p], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL).returncode == 0]
    skipped = [p for p in packages if p not in known]
    if skipped:
        print(f"Not available on this release, skipped: {' '.join(skipped)}")
    return run_command(['apt-get', 'install', '-y'] + known)

def install_fedora():
    print("Installing dependencies for Fedora...")
    
    packages = [
        'gcc',
        'gcc-c++',
        'make',
        'meson',
        'ninja-build',
        'pkgconfig',
        'vala',
        'glib2-devel',
        'libgee-devel',
        'json-glib-devel',
        'wayland-devel',
        'wayland-protocols-devel',
        'gtk4-devel',
        'libadwaita-devel',
        'gtk4-layer-shell-devel',
        # lumen-settings' Wayfire plugin pages parse the metadata XML.
        'libxml2-devel',
        # lumen-settings' shortcut recorder names keys via libevdev.
        'libevdev-devel',
        # Sound + network backends.
        'pulseaudio-libs-devel',
        'NetworkManager-libnm-devel',
        'wayfire',
        'wf-shell',           # wf-background (wallpaper)
        # C++ Wayfire plugins: headers + wlroots, plus glm which the Wayfire
        # headers #include but wayfire.pc does not list.
        'wayfire-devel',
        'wlroots-devel',
        'glm-devel',
        # lumen-search (tinysparql-3.0) + the LocalSearch file index it reads.
        'tinysparql-devel',
        'localsearch',
        # Runtime tools the panel/osdctl/settings shell out to.
        'pulseaudio-utils',   # parec (Settings' input meter)
        'bluez',
        'NetworkManager',
        'polkit',             # pkexec
        'pciutils',
        'xdg-desktop-portal',
        'xdg-desktop-portal-gtk',
        'xdg-desktop-portal-wlr',
        'pipewire',
        'pipewire-pulseaudio',
        'wireplumber',
        # lumen-lockscreen: PAM (build) + keyring/accounts (runtime).
        'pam-devel',
        'gnome-keyring',
        'accountsservice',
        # lumen-polkit-agent (build-time .pc + headers).
        'polkit-devel',
    ]

    return run_command(['dnf', 'install', '-y', '--skip-unavailable'] + packages)

def install_arch():
    print("Installing dependencies for Arch Linux...")
    
    packages = [
        'base-devel',
        'meson',
        'ninja',
        'pkgconf',
        'vala',
        'glib2',
        'libgee',
        'json-glib',
        'wayland',
        'wayland-protocols',
        'gtk4',
        'libadwaita',
        'gtk4-layer-shell',
        # lumen-settings' Wayfire plugin pages parse the metadata XML.
        'libxml2',
        # lumen-settings' shortcut recorder names keys via libevdev.
        'libevdev',
        # Sound + network backends.
        'libpulse',           # also parec (Settings' input meter)
        'libnm',
        # Arch's `wayfire` ships the headers; the C++ plugins also need wlroots
        # and glm (the Wayfire headers #include glm but wayfire.pc omits it).
        'wayfire',
        'wf-shell',           # wf-background (wallpaper)
        'wlroots0.19',
        'glm',
        # lumen-search (tinysparql-3.0) + the LocalSearch file index it reads.
        'tinysparql',
        'localsearch',
        # Runtime tools the panel/osdctl/settings shell out to.
        'bluez',
        'networkmanager',
        'pciutils',
        'xdg-desktop-portal',
        'xdg-desktop-portal-gtk',
        'xdg-desktop-portal-wlr',
        'pipewire',
        'pipewire-pulse',
        'wireplumber',
        # lumen-lockscreen: PAM (build) + keyring/accounts (runtime).
        'pam',
        'gnome-keyring',
        'accountsservice',
        # lumen-polkit-agent: Arch's `polkit` also ships the .pc/headers.
        'polkit',
    ]

    # pacman aborts on one unknown name.
    known = [p for p in packages
             if subprocess.run(['pacman', '-Si', p], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL).returncode == 0
             or subprocess.run(['pacman', '-Sg', p], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL).returncode == 0]
    skipped = [p for p in packages if p not in known]
    if skipped:
        print(f"Not available in the repos, skipped: {' '.join(skipped)}")
    return run_command(['pacman', '-S', '--needed', '--noconfirm'] + known)

def main():
    print("Lumen Dependency Installation Script")
    print("=" * 50)
    
    if os.geteuid() != 0:
        print("Note: This script will use 'sudo' to install packages.")
        print("You may be prompted for your password.")
        print()
    
    distro = detect_distro()
    print(f"Detected distribution: {distro.capitalize()}")
    print()
    
    success = False
    if distro == 'ubuntu': 
        success = install_ubuntu()
    elif distro == 'fedora':
        success = install_fedora()
    elif distro == 'arch':
        success = install_arch()
    
    print()
    print("=" * 50)
    if success:
        print("✓ All dependencies installed successfully!")
    else:
        print("✗ Failed to install some dependencies.")
        print("Please check the error messages above.")
        sys.exit(1)

if __name__ == '__main__':
    main()