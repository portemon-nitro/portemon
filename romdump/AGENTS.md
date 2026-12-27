# romdump Agent Guidance

Read root `AGENTS.md` first. This file owns rules specific to ROM ingestion, source research,
and compilation into portemon assets.

## Source ownership

- `romdump` owns HGSS retail-ROM-derived source structures and policy: source catalogs, member
  selection, physical identities, packed game fields, and compilation semantics. Reusable
  Nintendo container and Nitro/NNS format mechanics belong in `libs/nds`.
- Keep source-member selection, physical archive/file/member IDs, overlay addresses, packed
  source flags, and ROM-specific catalogs producer-side unless a generated asset has a
  concrete runtime/mod-facing semantic need for the fact.
- `src/build` owns Lua production policy: `ProductionPlan` declares families, selectors,
  prerequisites, and finalizer builders; `ProductionSession` is the coordinator demand
  adapter: it declares the graph to the native session once, builds finalizers in time
  slices, and makes one `poll` per frame; `CacheBuilder` is the headless scope driver that
  demands the declared closure and waits for the flushed durable revision before claiming
  success. The native session owns the job graph, sweep, and readiness. Native operations
  under `runtime/` own format decoding and computation; recipes under `src/build/recipes/`
  declare parameters, selections, and finalization only.
- `libs/codec` supplies generic binary primitives and `libs/nds` supplies reusable Nintendo
  format mechanics; HGSS-specific interpretation stays here.
- Build-only source manifests belong here. Generated/mod-facing schemas belong
  in `libs/assets` and must not need HGSS knowledge to interpret.

## Source evidence and vocabulary

- Source-format modules and source-derived tests name the authoritative external/source
  reference in their header comment: GBATEK, a retail ROM structure or table, or another authoritative primary source. Do not use a checked-in focused research
  document or temporary implementation spec as the authority.
- Distinguish verified ROM facts from inferred semantics. Use neutral names when gameplay
  meaning has not been traced yet; do not promote a guess into a durable asset field.
- Source offsets, `narcId`, `fileId`, `memberId`, overlay table indices, and similar source
  identities are zero-based. Never expose a generic `id` when the source identity kind matters.
- Validate finite/integer/range constraints before values become offsets, indices, sizes, or
  binary fields. Treat malformed source data as structured errors, not plausible defaults.

## Compilation boundary

- If an implementation change can alter generated output for the same ROM while the shared
  asset contract is unchanged, it is producer implementation: native operations belong in
  `runtime/`, Lua policy/recipes/source interpretation belong here.
- Normalize source-specific structure before publication so runtime code does not need NARC,
  Nitro, overlay, packed-bitfield, or retail-ROM-layout knowledge.
- Do not duplicate winner selection, schema validation, source resolution, or normalization in
  inspectors/debug tools. Inspection surfaces call the authoritative producer logic.
- Cache identity is the native producer/generation identity from the frozen launch receipt
  (native input digest plus Lua producer digest plus asset-contract digest) adopted by the
  native session. Lua never hashes its own sources and there is no per-game release counter;
  a recipe-only change reuses the verified native binary, a native-input or contract change
  refreshes the receipt through the standard runtime build.
- Trust successful publication: ordinary warm reuse hydrates the native snapshot by identity
  alone and never revalidates published payloads. Finalizers do not schema-validate generated
  output and there are no markers, provenance records, or dependency hashes. Keep source
  validation strict on the producer path; family validators serve tests and the explicit
  audit paths (`--check-derived-cache`, `DerivedCacheAudit`), never warm lookup, readiness,
  or boot.
- A real generated contract change updates the authoritative `DerivedAssetContract` identity
  in `libs/assets`; do not use contract versions as source-code revision counters.

## Recipes and operations

- Recipes live in shallow semantic domains under `src/build/recipes/` (`field`, `menus`,
  `mons`, and siblings); a recipe declares the family, native operation, parameters, source
  selections, dependencies, and finalizer. Computation and Nintendo/HGSS format decoding
  behind an operation live in the native producer (`runtime/`), not in Lua.
- Keep only proven cross-domain Lua utilities at the `src/build` root (`Hashing`); do not add
  technical-stage directories or compatibility aliases. A recipe module's path reflects its
  semantic owner while its declared operations remain independent of that organization.
- Inspection, app-discovery, and audit consumers reuse native source inspection and the
  plan's declared validators; they never compile, persist, or duplicate producer decoding.

## Tests

- Pure source decoders/parsers can use synthetic unit fixtures. Keep commercial ROM bytes and
  derived commercial assets out of the repository.
- ROM/compiler/corpus facts use the ROM layer and declare the required capability. Do not make
  unit tests depend on a user-owned dump.
- When source compilation changes a user-visible runtime behavior, pair producer evidence with
  the cheapest runtime/acceptance evidence that proves the normalized asset is consumed
  correctly.
- Byte-for-byte/generated-output checks are appropriate when reproducibility is the actual
  compiler contract; do not snapshot incidental catalogs just to notice ordinary additions.
