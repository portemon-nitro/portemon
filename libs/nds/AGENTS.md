# libs/nds Agent Guidance

Read root `AGENTS.md` first. `libs/nds` owns reusable Nintendo DS, Nitro, and NNS
platform semantics with concrete current consumers. It is an internal package, not a
supported third-party API.

## Ownership

- `gx` owns DS 3D registers, raster state, and related plain frame data, including the
  retained runtime classifiers and display timing.
- `nitro/g3d` owns compiled-animation samplers and joint/matrix runtime semantics for
  already-decoded resources.
- `nitro` owns retained runtime mechanisms such as `NitroBg3` and sound playback
  (`SequencePlayer`, `VoiceMixer`) over decoded data.
- `love` owns the concrete LÖVE implementation of the DS-shaped renderer.
- Producer-side Nintendo format decoding (cartridge/FNT/FAT/overlay structure discovery,
  NARC and Nitro file/resource parsing, SDAT/SSEQ decoding, G2D/G3D source decoding) lives in
  the native runtime operations, not here. Do not re-add Lua parsers for those formats;
  runtime consumers receive decoded or compiled results.

Pure format and semantic subpackages must not require `love`; host-specific code belongs
under `love` and may depend on the platform semantics below it.

## Dependency direction

NDS code may depend on `libs/codec`, `libs/errors`, and `libs/math` when a concrete
platform responsibility requires them. It must not depend on `libs/assets`, `libs/script`,
`libs/hgss`, `game`, or `romdump`. Project asset schemas, HGSS policy, application policy,
and ROM provisioning remain above this package.
