# Native Runtime Guidance

Read root `AGENTS.md` and `tests/AGENTS.md` first. This directory owns the statically linked
C++ runtime, its direct Lua/LÖVE bridge, and native tests.

- Keep Lua, LÖVE, and platform APIs under `src/bridge`; semantic modules use the closed
  `producer` values and do not include engine headers.
- Native code owns Nintendo format mechanics and computation; Lua recipes own asset
  composition, selections, manifests, and finalization. The C++ catalog operations
  (mon, trainer, encounter, and Pokedex catalogs) are a deliberate exception: those
  catalog artifacts are assembled natively, while Lua still owns composition,
  selections, manifests, and finalization elsewhere. Do not add native app-family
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
- Format with pinned LLVM 20.1.8 (`scripts/runtime.sh format-all --check` for every owned
  file, `format-changed [--check]` for changed files and staged bytes). Keep warnings as
  errors, run clang-tidy against the actual compilation database, and use the Linux
  ASan/UBSan profile for native changes. ThreadSanitizer
  (`scripts/runtime.sh test --thread-sanitizers`) is a CI gate alongside ASan/UBSan for
  the multithreaded producer, not an optional local extra; `scripts/runtime.sh fuzz
  [SECONDS]` builds the libFuzzer targets and runs them briefly over their corpora.
- Run `scripts/runtime.sh ensure`, `build --target <id>`, `check`, `test`, and
  `test --sanitizers` through the shared command owner; `key`, `asset-key`, and
  `producer-key` name the native key, contract digest, and producer receipt separately.
  On a Linux dev machine, the containerizable native operations (the `linux-x86_64` source
  build behind `build`/`ensure`, `check`, `test`, formatting, and `fuzz`) run inside the
  pinned build image from `Containerfile.runtime` through podman or docker
  (`scripts/lib/runtime-container.sh`): local engines are probed in order, and
  `PORTEMON_RUNTIME_CONTAINER_ENGINE` selects one explicitly, including a podman service
  socket (`unix://...`). There is no host fallback on such a machine unless
  `PORTEMON_RUNTIME_CONTAINER=off` is set; CI (`CI` set) always stays host-native with the
  pinned LLVM 20.1.8 tools and CMake 3.20+ (with Ninja and the platform SDKs each target
  needs) on `PATH`. A missing exact tool, SDK, configured host, or sanitizer is a blocked
  gate, never a pass.
- `runtime/canonical.tsv` is the one canonical pin and is not part of the native key. Its
  empty bootstrap form (`schema`/`release none`) is valid and selects a source build.
  `ensure` prefers a verified local installation, then a matching canonical release
  (archive SHA-256 verified before extraction and probed on desktop hosts); a matching but
  unavailable or corrupt canonical artifact fails with the explicit recovery
  `scripts/runtime.sh build --target <id>` — never a stock or stale-runtime fallback.
  `PORTEMON_RUNTIME_CANONICAL_ONLY=1` removes the source-build fallback from resolution:
  a missing or mismatched pin is an explicit error, and the product release workflow sets
  it on every job so releases only ever pull the pre-built canonical artifact.
  Ordinary Lua recipes never inline the native key, and the pin is never discovered by
  digest or `latest`.
- Cheap gates stay cheap: `scripts/lint.sh` (and the pre-commit hook) first runs
  `scripts/runtime.sh changes [--base REV]`; with no relevant native or gate change it
  invokes no native tooling, hashing, or host. A relevant change runs only
  `format-changed` (aligned with lint's mode; staged bytes are always checked against the
  staged style and the index is never written). CI never touches the native tooling: the
  runtime changes rarely, so every native check (`check`, Debug/Release `test`,
  `test --sanitizers`, `test --thread-sanitizers`, the runtime shell contracts, and the
  Lua suite) runs in the native build flow's parallel `verify-*` jobs (gated by
  the `verify` aggregator) in `.github/workflows/runtime.yml` before a canonical
  release is built, and the same
  commands remain the explicit local gates before certifying native work. CI consumes
  only the matching canonical pre-built artifact through the normal `scripts/test.sh`
  resolution; a committed diff with a mismatched or empty pin cannot be exercised by CI
  until a canonical release for those native inputs is published and pinned.
- Canonical releases are manual: dispatch `.github/workflows/runtime.yml` from the default
  branch with a positive integer version. It builds all nine targets from the exact
  workflow commit, archives each verified installation, merges one complete
  same-identity pin, and creates a draft prerelease `runtime-v<N>` — no automatic
  publication, tag overwrite, or `latest`. Human promotion: review and publish the draft,
  verify the published `canonical.tsv` and archive digests, then commit that exact pin; a
  pin-only commit leaves `scripts/runtime.sh key` unchanged, and a successful draft alone
  is not canonical until published and pinned. Until the first promotion the empty pin
  stands: a verified local installation is still reused without building, and a checkout
  source-builds only on a local miss or identity mismatch.
- The native producer session is the sole authority for the job graph, admission, dependency
  closure, sweep order, readiness, committed facts, snapshot identity, and physical
  source/store lifetime. Lua declares the graph once (`declare`, `sealScopes`), states demand
  (`demand`, `setSweep`), reads one `poll` per frame, and answers the finalizer builds that poll
  hands out with `finalize`; never copy native facts, readiness, or dependency edges into Lua.
  The sealed graph is persisted in the snapshot under the generation identity and restored
  with it. Job publication is atomic: stage, then commit; readers observe the previous
  committed state until the commit lands. Generated output is not hashed or schema-validated
  on the producer path.
- Physical settlement, barrier acknowledgement, and heavy resident ownership are distinct
  lifetimes: dropping a front-end session handle cannot prove settlement (a strong settlement
  owner holds the shell until outstanding source I/O completes and its lease closes), and
  observing a ready barrier releases the heavy store without consuming another holder's right
  to acknowledge that same settlement.
- Job identity is the family name plus the canonical selector encoding produced by the one
  bridge encoder (`decode_job_ref_fields`); declare, demand, lookup, restore, and snapshot
  restore all decode through it. Never fork a second encoding for any path. Legacy per-family selector
  encodings (`map:`, `cell:`, `script-member:`, `battle-ball:`, `audio-bank:`,
  `mon-icon-visual:`, and the other enumerated prefixes in the bridge decoder and
  `selector_value`) are persisted snapshot identity: do not rename or reshape them without a
  snapshot-identity migration. New families and shapes use the generic canonical encoding;
  operation-level `validate_selector` remains the admission authority either way.
- Treat every input as untrusted bytes: bound lengths, offsets, counts, and indices with
  checked arithmetic before use. Allocate input-sized buffers through the shared helper that
  returns a failed `Result`. Any other allocation failure ends the process: do not catch
  `std::bad_alloc` or write rollback code for it
  (`.agents/docs/adr/native-allocation-failure.md`).
  Do not add suppressions for whole warning classes; a named, justified
  single-check suppression is the widest exception.
- Native operations receive the evaluated asset-contract/source-digest handshake from the
  frozen launch receipt. Outputs carry no markers, provenance, or dependency hashes and must
  not embed source paths or physical IDs unless the asset contract itself requires the fact;
  the script generation marker and its key are the one exception.
