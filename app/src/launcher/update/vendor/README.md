# Vendored JSON decoder

`dkjson.lua` is David Heiko Kolf's JSON module for Lua, vendored
unmodified from the LuaDist mirror of the upstream release:

- Source: https://raw.githubusercontent.com/LuaDist/dkjson/master/dkjson.lua
- Vendored version: dkjson 2.5 (module reports `json.version == "dkjson 2.5"`)
- SHA-256: 9d3e5c82dcd572a6a4b764d705f72b948094124b0e338cec0d6dfefea59693b7
- License: MIT, see the header comment in `dkjson.lua`

The release discovery parser uses only `json.decode`: GitHub release
metadata is decoded, never executed. No encoder, LPeg, or LuaRocks
dependency is involved at runtime.
