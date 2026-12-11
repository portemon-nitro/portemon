# Menu assets: from source selection to prepared draw

How an ordinary two-dimensional HGSS menu gets its art: find the retail
resources, declare them as pure Lua, compile them through the current
producer, then prepare and publish them at runtime through one scoped
image lane. This is the workflow the Mart and Party menus, the Easy Chat
editor, and the Pokédex portrait lane already follow; it adds no new
schema, job registry, or loading machinery.

For composing the resulting visuals into a menu plan, see
[`libs/ui/MENU_USAGE.md`](../libs/ui/MENU_USAGE.md). For inspecting
already-derived cache files, follow the
[read-asset workflow](../.agents/skills/read-asset/SKILL.md).

## 1. Pin down the source selection first

Before writing any declaration, establish exactly which retail resources
the screen uses:

- The version (`heartgold` or `soulsilver`), the archive, and the
  zero-based member ids, together with the palette banks or overrides,
  the cell/screen mapping, and the animation sequence timing the
  hardware actually plays.
- The existing source catalogs in `romdump/src/config/` (for example
  `MartSources.lua` or `PartySources.lua`) are where curated member
  selection already lives; extend the matching catalog instead of
  guessing ids in a compiler.
- To inspect the ROM itself, use the current discovery command,
  `love romdump/ --discover-app <overlay-id> --rom-source <path>`
  (add `--template-address <hex-address>` for `arm9-main`, and
  `--resource-detail <fileId>:<memberId>` for one member). Run
  `love romdump/` with no arguments to print the exact usage line.
- To inspect derived output, prepare the owning job and materialize the
  logical file through the read-asset helper, for example
  `.agents/skills/read-asset/scripts/read-asset.sh --version heartgold --require easy-chat:global --path data/generated/easy-chat/manifest.lua`.
  Identify the job (`kind:key`) and the cache-relative path from the
  owning `libs/assets/src/*Cache.lua` reader and
  `romdump/src/build/ArtifactJobs.lua`; do not guess a job from a
  directory name.

Record what the evidence proves and what it does not. An uncertain
member, palette, or mapping stays an open question in the source
catalog, never a silent pick inside a compiler.

## 2. Declare the assets as a pure recipe

Permanent declarations live in leaf modules under
`romdump/src/build/recipes/`. They are plain data: frozen source
references, parameters, and output bindings, decoupled from any source
bytes. The constructors in
[`UiAssets.lua`](../romdump/src/build/recipes/UiAssets.lua) are the
whole vocabulary:

- `UiAssets.member(versionId, alias, memberId)` — one frozen
  `narc_member` source reference; `alias` is a curated archive alias or
  catalog symbol resolved for the version.
- `UiAssets.screen(name, sources, parameters, outputPath)` with
  `sources = { character, palette, screen }` and
  `parameters = { transparentZero, backdrop }`.
- `UiAssets.cell(name, sources, parameters, outputPath)` with
  `sources = { character, palette, cells }`,
  `parameters = { cellId, paletteOverride?, mapping?, emptyCell? }`.
- `UiAssets.animation(name, sources, parameters, outputBinding)` with
  `sources = { character, palette, cells, animation }`,
  `parameters = { sequenceId, frameIds?, paletteOverride?, mapping?, emptyCell? }`,
  and an id output binding
  `{ kind = "id", directory, prefix, suffix, minDigits }` for the
  sequence frames.
- `UiAssets.palette(name, { palette }, { entries = { { bank, index }, ... } })`
  where each entry names a bank and an index within one 4bpp bank.
- `UiAssets.messages(name, { bank }, { messageIds })` for selected
  message entries.

`name` is the frozen family name every later stage keys on. Constructors
detach and validate their inputs, so a declaration can be enumerated
before any source is read. There are no image bytes, no runtime ROM
references, and no application-specific operations in a recipe.

The Party witness declares its ball, cursor, and button sequences this
way
([`PartyUiAssets.lua`](../romdump/src/build/recipes/PartyUiAssets.lua)):

```lua
UiAssets.animation(group.family .. sequenceId, {
  character = UiAssets.member(versionId, alias, group.char),
  palette = UiAssets.member(versionId, alias, group.palette),
  cells = UiAssets.member(versionId, alias, group.cell),
  animation = UiAssets.member(versionId, alias, group.anim),
}, { sequenceId = sequenceId, paletteOverride = 0, mapping = 0 }, {
  kind = "id",
  directory = directory,
  prefix = group.stem .. "-" .. sequenceId .. "-",
  suffix = ".g4im",
  minDigits = 0,
})
```

Assembly is the pure inverse: `MartUiAssets.assemble(results)` and
`PartyUiAssets.assemble(results)` in
[`MartUiAssets.lua`](../romdump/src/build/recipes/MartUiAssets.lua)
project compact results — paths, dimensions, signed origins, frame
durations, palette entries, message tokens, keyed by family name — into
the manifest fragments the existing writers publish. Results never
carry bulk bytes.

What is *not* in the vocabulary today: arbitrary crops or filter
graphs, models, fonts, or any transform the current producers do not
already perform. A screen that needs one keeps its existing specialized
owner until a concrete mechanism is justified; do not stretch a recipe
descriptor to imply support that is not implemented.

## 3. Wire a new screen through the existing producer

For a genuinely new application, follow the Mart/Party shape:

1. Put curated source selection in an app-owned `*Sources` module under
   `romdump/src/config/`.
2. Declare the families in an app-owned recipe under
   `romdump/src/build/recipes/`, beside `UiAssets`.
3. In the app's compiler under `romdump/src/digest/ui/`, declare once,
   then run the descriptors through the disposable legacy executor
   ([`LegacyUiAssets.lua`](../romdump/src/digest/ui/LegacyUiAssets.lua))
   with its default reader:
   `LegacyUiAssets.new(romFs, dependencies, sourceError, assets):run(descriptors)`.
   The default reader opens each declared archive, reads the declared
   member, decodes it, and records provenance itself, so an ordinary
   new screen never decodes or binds sources by hand. Assemble the
   compact results with the pure recipe and hand the fragments to the
   existing cache writer; the writer stages only the complete,
   validated root.
4. Publish through the ordinary cache schema and semantic reader in
   `libs/assets/src/` (the `*Cache.lua` owner for that app), and
   register the job in `ArtifactJobs` only where the existing
   provisioning path requires it. Declaring a recipe leaf never touches
   a common registry.

The legacy executor is an implementation seam of the current producer:
run the default reader, and discard it. Its record-binding entry point
exists only so the migrated Mart/Party witnesses can reuse their
predecessor reads and provenance order; those compilers bind each
already-decoded record under the source reference actually read and
reject a declaration that names anything else. Pure recipes and
runtime code must never import the executor.

## 4. Prepare runtime visuals through one scope

At runtime, a per-open lease owns exactly one
[`MenuImageScope`](../libs/hgss/src/presentation/MenuImageScope.lua)
over the shared session image pool. The scope tracks the committed
image set and at most one candidate set of distinct logical paths at
the fixed clamp/nearest sampler; the pool stays the only physical
owner, and the scope never disposes it.

Preparation is caller-paced and never blocks:

```lua
local outcome = scope:prepare(paths, allowance, gate)
if outcome.kind == "pending" then
  return { kind = "pending" }
elseif outcome.kind == "failed" then
  return { kind = "failed", error = outcome.error }
end
-- outcome.candidate.images[path] is the borrowed lease for path.
```

- `paths` is the wanted closure for this open: a finite set for a fixed
  screen, or the currently demanded set for a dynamic one.
- `allowance` is the preparation round's existing shared budget object.
  Pass the same allowance other families spend from; the scope charges
  one credit per new request and one per acquisition. There is no
  second, per-lane budget.
- `gate(path)`, when given, is consulted only before enrolling an
  absent path. Return `true` to admit, `false` (no cause) to stay
  pending, or `false, cause` to fail with that cause. The Pokédex
  portrait lane uses it to require the semantic portrait page to be
  compiled before the page image enrolls; paths already provisioned
  need no gate call.

A ready candidate is handed to the consumers that build over the
images — renderers, prompt factories, prepared quads for region
visuals — during preparation, never during paint. Canonical visuals
are detached records built with
[`MenuVisual`](../libs/assets/src/MenuVisual.lua)
(`MenuVisual.visual({ image = ..., width = ..., height = ..., offsetX = ..., offsetY = ..., region = ... })`,
with `region` optional, and
`MenuVisual.prepareClip({ frames = ..., direction = ..., playback = ..., loopFrom = ... })`); sampling is
pure fixed-tick arithmetic over the caller's clock. Bind each visual
to its companions once, during preparation, through the path-keyed
lookup — the lease is resolved from the candidate map by the visual's
own image path, and the quad (region visuals only) must reproduce the
canonical region:

```lua
local prepared = PreparedMenuVisual.prepare(candidate.images, visual, quad)
-- paint later, with no revalidation or allocation:
PreparedMenuVisual.drawPrepared(graphics, prepared, anchor)
```

[`PreparedMenuVisual`](../libs/hgss/src/ui/PreparedMenuVisual.lua)
paints the record through the shared exact sampler, applying the
signed offsets at the anchor; preparation rejects a quad on a
full-image visual, any viewport that disagrees with the region, and
any quad constructed for texture dimensions other than the lease's.
The one inherited exception to paint-time purity is the sampler's own
one-time lazy shader creation and filter normalization on first use.
The Easy Chat renderer prepared clips and the Party renderer draw
through exactly this seam.

Publication is two-phase. Build and validate everything fallible about
the candidate first (renderer construction, caller plan checks), then:

```lua
local retire = scope:adopt(outcome.candidate)
committed = nextBundle        -- no fallible work between adopt and here
local retirementFailure = retire()
```

`adopt` marks the candidate committed and returns a single-use closure
that returns old-only borrows. Invoke it immediately after publishing
the committed state; if it reports a failure, surface it as a
post-publication failure — the committed state stands, it is never
rolled back to already-released resources. Whole-bundle leases whose
resource layer adopts before the screen installs the bundle report
exactly this case as a ready outcome carrying `retirementError`:
install the live committed bundle first, then surface the cleanup
fault. The visible generation is a triplet — view, bundle, and host
plan — so the candidate plan must be validated *before* the
resource layer commits, and the three install together. When no
display facts exist to validate a plan, defer resource adoption
and keep the presented generation pinned; if a committed
replacement still cannot be made drawable, invalidate the
presentation and terminate rather than publishing one generation's
plan over another. While a candidate is pending or failed *before*
adoption, the committed set stays pinned and drawable.
Superseding a pending demand discards its candidate (candidate-only
borrows return at once, shared borrows stay), and a failed preparation
discards likewise, preserving the original cause. Closing the lease
releases the scope exactly once, after dependent derivatives (composed
canvases, quads) release.

Two witnesses cover the shapes:

- **Finite:** the Easy Chat lease
  ([`EasyChatPresentationResources.lua`](../game/hgss/src/easychat/EasyChatPresentationResources.lua))
  prepares one fixed editor-plus-prompt path union, builds the prompt
  and renderer over `candidate.images`, adopts, publishes, then
  retires.
- **Dynamic:** each Pokédex lease
  ([`PokedexPresentationResources.lua`](../game/hgss/src/pokedex/PokedexPresentationResources.lua))
  carries its own scope for the changing portrait set. Its wider
  contract differs in one respect: the Pokédex publishes whole bundles
  for a demand key, so the portrait candidate feeds Spinda
  personalization and the `pictures` projection inside the bundle, and
  the scope adopts only when the whole bundle publishes for that exact
  key — never when the portrait lane alone is ready. New screens adopt
  at their own plan publication; do not copy the Pokédex whole-bundle
  deferral, and do not claim the scope commits other resource families.

Overlapping opens each hold their own scope; the pool deduplicates the
physical image while borrows stay independent. Never release a lease
out of `candidate.images` directly, never keep a private image cache
beside the scope, and never acquire or allocate in paint or pointer
handling: paint only reads the committed, borrowed handles.

## 5. Compose, then verify

Compose the committed visuals with `MenuSurface` and drive input
through `MenuInteraction` exactly as
[`MENU_USAGE.md`](../libs/ui/MENU_USAGE.md) describes, keeping the
controller and domain state separate from presentation. Validate the
complete candidate plan before adoption (see the host-publication
split in that guide), so a rejected candidate leaves the displayed
generation intact.

Verification for a new or changed menu, following `tests/AGENTS.md`:

- Recipe and compiler conformance against the predecessor output for
  the witnessed families (`scripts/test.sh --filter ui_asset_recipe`,
  `--filter mart_asset_compiler`, `--filter party_asset_compiler`, and
  the matching conformance filters, with ROM capabilities recorded).
- Scope lifecycle at the owner boundary: gate-before-enroll, shared
  allowance accounting, candidate discard on supersession and failure,
  committed retention while pending, exactly-once retirement, and
  overlapping leases (`scripts/test.sh --filter menu_image_scope`,
  `--filter pokedex_presentation_resources`).
- The real renderer path with graphics capability where the screen
  draws, plus the source-choice evidence from step 1 rechecked against
  the derived output.

## 6. Keep the legacy seam isolated

Pure recipes stay free of decoded bytes and executor internals so they
survive the producer's internals being replaced: descriptors are frozen
data, results are compact projections, and assembly is pure. Runtime
code consumes generated paths and the pool/scope seam only. Specialized
computations that do not fit the declared operations (for example
copying from a live decoded map) stay with their existing owners; the
recipe vocabulary grows only for a demonstrated mechanism, never per
application.
