# HMCL Flatpak

Flatpak repackaging of [HMCL](https://github.com/HMCL-dev/HMCL) (Hello Minecraft! Launcher), a Minecraft launcher which supports mod management, game customizing, auto installing (Forge, LiteLoader and OptiFine), modpack creating, UI customizing and so on.

This is an **unofficial** package maintained by Rexezuge-GameServers. It is not affiliated with the HMCL project.

## Install

Download the `.flatpak` bundle for your architecture (`x86_64` or `aarch64`) from the [latest release](https://github.com/Rexezuge-GameServers/HMCL-Flatpak/releases/latest), then:

```bash
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install --user -y ./io.github.rexezuge.HMCL-v<version>-<arch>.flatpak
```

Replace `<version>` and `<arch>` with the values from the file you downloaded, e.g. `v3.17.3-x86_64`.

> Install *org.freedesktop.Sdk.Extension.openjdk8*, if you want to run Minecraft older than 1.17. The extension branch must match the app's runtime (26.08):
>
> ```bash
> flatpak install --user org.freedesktop.Sdk.Extension.openjdk8//26.08
> ```

## How it works

Releases are fully automated. A GitHub Actions workflow (`.github/workflows/daily.yml`) runs daily, checks `HMCL-dev/HMCL` for the latest stable release, and when the jar changes it updates the pinned url + sha256 in `io.github.rexezuge.HMCL.yml`, builds Flatpak bundles for `x86_64` and `aarch64`, commits the bump directly to this repo, and publishes a GitHub Release with the bundles attached.

- App ID: `io.github.rexezuge.HMCL`
- Runtime: `org.freedesktop.Platform` 26.08, bundled OpenJDK 25
- Game directory `~/.minecraft` is persisted under `~/.var/app/io.github.rexezuge.HMCL/.minecraft`, separate from any host install
- HMCL's own data lives in the app's `XDG_DATA_HOME` (`~/.var/app/io.github.rexezuge.HMCL/data/HMCL`)

Runtime/JRE version bumps in the manifest are done manually; only the HMCL jar version is tracked automatically.

## License

Packaging in this repository is MIT (`LICENSE`). HMCL itself is GPL-3.0 — see the [upstream project](https://github.com/HMCL-dev/HMCL) for details.
