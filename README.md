# Portémon Nitro

[![Join us on Discord](https://img.shields.io/badge/Join%20us%20on-Discord-5865F2?logo=discord&logoColor=white)](https://discord.gg/dGf5K6kcwZ)

<a href="https://recomplauncher.com/game/portemon"><picture><source media="(prefers-color-scheme: dark)" srcset="https://recomplauncher.com/assets/press/launcher/badge-light.svg"><img alt="Get it on RecompLauncher" src="https://recomplauncher.com/assets/press/launcher/badge-dark.svg" height="48"></picture></a>

Portémon Nitro is an unofficial way to play your Pokémon HeartGold/SoulSilver
copy on PC, mobile, and potentially many other devices. It's a port of the game
engine build with LÖVE that reads your ROM directly, then uses it to run the game.

This project is not an emulator and does not ship copyrighted ROM data,
dialogue, graphics, models, or audio. You must provide your own compatible ROM;
the importer recognizes only the supported canonical US dumps. The game stores
the **location** of your ROM and continuously references it when it needs more
data. This means you should NOT move your ROM file after importing it.

## Contributing

Run commands from the repository root (assumes UNIX-like system for most things):

```sh
scripts/run.sh (run.bat on Windows)
scripts/test.sh [--filter <substring>] [--rom-source <path-to-nds-or-zip-file>]
```

All the extracted data and save files stay under `.cache/` in the checkout.

## Updating

The launcher can offer a newer release as an in-place update. On Android the
system installer replaces the app package: the first update from a launcher
that supports it asks you to allow installs from this app, and the system
may still ask for confirmation on some devices. Your games, saves, settings,
and imported ROM bindings stay in place; nothing is uninstalled and no data
is migrated or cleared. If the update cannot proceed, the launcher stays on
the current version and offers the release page instead.

The first release that contains the launcher updater must itself be
installed by hand; only later releases can update to each other
automatically. Development builds and test runs never contact the update
server or install anything.

### Windows

On a standard installed copy, Update stages the verified release package,
quits the launcher, and a small detached helper swaps the installation
directory before relaunching the same `Portemon Nitro.exe` path. Your save
directory, settings, and anything outside the installation folder are
untouched. The helper keeps the previous installation beside the new one
as `<name>.portemon-previous-<id>` until the new version has started
successfully.

If the installation folder holds anything the release did not ship (ROM
files, extra folders, modified files, a missing inventory, or a read-only
location), the launcher does not touch it and offers the release page
instead: install the new ZIP into a clean folder and keep your save
directory as is. If a replacement is ever interrupted, rename the retained
`...portemon-previous-<id>` folder back to the original folder name (or run
its `Portemon Nitro.exe` directly) and report the helper log kept in the
save directory.

### Linux

On a supported AppImage, Update verifies the staged image, atomically
replaces the same `.AppImage` file, preserves its executable permission,
and quits. Reopen the same file to run the new version; nothing relaunches
automatically. The running copy keeps working from memory until you quit.
Source checkouts, system-wide installs, or read-only locations stay on the
release page path.

### macOS and iOS

These platforms always update by hand: Update opens the exact selected
release page, from which you download and reinstall. On iOS, reinstall with
the same signing setup you used before and do not uninstall first, so your
local data survives.

## Acknowledgements

Portémon Nitro was heavily inspired by the
[G1R Deluxe](https://github.com/bryanthaboi/gen1recomp), and owes a lot to the
incredible work done by the `pret` folks in the [HGSS Decomp](https://github.com/pret/pokeheartgold), as well as the [MelonDS Emulator](https://github.com/melonDS-emu/melonDS) which were used for research.
We are **not** in any way affiliated or associated with any of these projects,
nor with the Pokémon Company or GameFreak.
