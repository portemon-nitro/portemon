# Portémon Nitro

[![Join us on Discord](https://img.shields.io/badge/Join%20us%20on-Discord-5865F2?logo=discord&logoColor=white)](https://discord.gg/dGf5K6kcwZ)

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

## Acknowledgements

Portémon Nitro was heavily inspired by the
[G1R Deluxe](https://github.com/bryanthaboi/gen1recomp), and owes a lot to the
incredible work done by the `pret` folks in the [HGSS Decomp](https://github.com/pret/pokeheartgold), as well as the [MelonDS Emulator](https://github.com/melonDS-emu/melonDS) which were used for research.
We are **not** in any way affiliated or associated with any of these projects,
nor with the Pokémon Company or GameFreak.
