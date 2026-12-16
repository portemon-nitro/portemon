# Native Runtime Guidance

Read root `AGENTS.md` and `tests/AGENTS.md` first. This directory owns the statically linked
C++ runtime, its direct Lua/LÖVE bridge, and native tests.

- Keep Lua, LÖVE, and platform APIs under `src/bridge`; semantic modules use the closed
  `producer` values and do not include engine headers.
- Native code owns Nintendo format mechanics and computation; Lua recipes own asset
  composition, selections, manifests, and finalization. Do not add native app-family
  compilers or assemblers that encode product asset sets in C++.
- Every byte allocation has one builder until sealing and one immutable shared owner after
  sealing. Every engine reference remains inside the bridge and is released after its users
  join.
- Lua calls that can raise run behind `lua_pcall`. Do not keep owning C++ automatic objects in
  frames Lua can unwind across. Catch C++ exceptions before returning through Lua dispatch.
- Use checked integer conversions, finite floating values, bounded ranges, and explicit
  `Result` failures. Do not use unchecked narrowing, implicit defaults, or exception text as a
  branch discriminator.
- Add every production translation unit once to `runtime/CMakeLists.txt`; tests belong in
  `runtime/tests/CMakeLists.txt` and never in the published source inventory.
- Format with pinned LLVM 20.1.8. Keep warnings as errors, run clang-tidy against the actual
  compilation database, and use the Linux ASan/UBSan profile for native changes.
- Run `python3 scripts/runtime.py setup`, `build --target <id>`, `check`, and `test` through the
  shared command owner. A missing exact tool, SDK, configured host, or sanitizer is a blocked
  gate, never a pass.
