# Fonts

The font manager of Oculus Desktop: look at the installed fonts, install and uninstall your own, for yourself or for
everyone on the computer, and get open-source fonts from online catalogs. It replaces GNOME Font Viewer.

```
Fonts (Flatpak) ── your own fonts ──> ~/.local/share/fonts
       └─ system D-Bus ─> oculus-fontsd ──> /var/usrlocal/share/fonts/oculus-fonts   (for everyone)
```

`oculus-fontsd` is started by D-Bus when a font is installed or removed for everyone and exits 30 seconds later. It
runs as its own user, asks polkit for an administrator, takes an open file and never a path, and removes only what it
installed. `/usr` is read-only on Oculus Desktop, so the OS image links `/usr/local/share/fonts` to
`/var/usrlocal/share/fonts`; fontconfig and every Flatpak already read that place.

## Building

The app:

    flatpak-builder --force-clean build-flatpak com.oculusdesktop.fonts.yml

The service and all tests:

    meson setup build --prefix=/usr -Ddaemon=true
    ninja -C build
    meson test -C build

`-Dapp=false -Ddaemon=true` builds the service alone, as the RPM does.

## The catalog

`data/catalog/catalog.json` lists every font that can be got, with the address and hash of each file, so the app needs
no API key and trusts no download it cannot check. `tools/make-catalog.py` writes it; CI runs that weekly, and the app
reads the copy in this repository, so new fonts need no release. `tools/popular.txt` chooses what is under Popular.

| Source | Pinned as |
|---|---|
| Google Fonts | a `google/fonts` commit, hash per file |
| Nerd Fonts | release archives with their published SHA-256 |
| The League of Moveable Type, Collletttivo, Velvetyne | commit archives, hash per font file |

Only fonts under open licences are listed, and each is installed with its licence file.

## License

GPL-3.0-or-later.
