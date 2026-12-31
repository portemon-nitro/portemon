# Menu visual bundles

`libs/hgss/src/ui/MenuVisualBundle.lua` is the one way to prepare
generated menu artwork. A feature declares the visuals it can reach as
opaque declarations, selects a tree of them for the current state, and
draws the prepared tree the bundle returns. The selection alone
derives image demand: there is no separate path list, demand
signature, per-menu quad, or species/role readiness set to maintain
beside it.

## Declarations

Declare visuals once per catalog or newly encountered group; they
are pure data and perform no I/O. An image declaration takes a
`MenuVisual` record; a clip takes the `MenuVisual.prepareClip` spec
(frames with signed offsets and `durationTicks`, direction, playback,
and one-based `loopFrom`).

```lua
local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")

local background = MenuVisualBundle.image({
  image = PREFIX .. "top.g4im",
  width = 256,
  height = 192,
  offsetX = 0,
  offsetY = 0,
})
local soil = MenuVisualBundle.clip({
  frames = {
    { visual = { image = PREFIX .. "soil-1.g4im", width = 24, height = 16, offsetX = 1, offsetY = 0 }, durationTicks = 2 },
    { visual = { image = PREFIX .. "soil-2.g4im", width = 24, height = 16, offsetX = 2, offsetY = -1 }, durationTicks = 2 },
  },
  direction = "forward",
  playback = "loop",
  loopFrom = 1,
})
```

## Selection and preparation

A selection is an ordinary tree of named groups, dense arrays,
declaration leaves, and explicit `false` (only for art that is
legitimately absent in that state — never for a failed lookup). The
prepared tree mirrors the selection shape exactly. Compose dynamic
groups with ordinary table composition: base groups are stable, and a
previously committed subtree can be overlaid with the current
projection's groups so visited content stays warm without preparing
the whole catalog.

```lua
local scope = MenuVisualBundle.new(imagePool, graphics)
local selection = {
  backgrounds = { top = background },
  common = { soil = soil },
  plants = selectedPlants, -- berryKey -> { growing, bloom, ripe }
}

local allowance = { remaining = 64 } -- one mutable budget per update
local outcome = scope:prepare(selection, allowance)
```

Groups in the returned prepared tree are read-only by contract:
an equivalent preparation can return the identical tree object, so
never store caller presentation state in them. A candidate token
is not a selection — neither at the root nor nested in a group —
and admission rejects it before touching any staged generation.

`prepare` returns exactly one of:

- `{ kind = "pending" }` — keep polling on later updates with fresh
  allowance; publish nothing new.
- `{ kind = "failed", error = ... }` — the stage was dropped; the
  committed generation is untouched.
- `{ kind = "ready", candidate = ..., assets = ... }` — `assets` is
  the prepared tree, still staged: its leaves cannot draw until
  adoption.

Draw-time work is zero: no acquisition, decoding, or quad creation
happens while painting. Semantic provisioning (for example a
`requestBerryPots("required")` family) stays a separate, earlier step
owned by the feature; the bundle consumes only what the selection
names.

## Publication order

Prepare, validate the rest of the candidate (host plan, menu plan,
feature resources), then adopt synchronously — resource candidate
first, then the plans — assign the published status, and only then
run the retirement closure (the Berry Pots leaf wraps the same
`scope:adopt(candidate)` call behind its own `adopt()`):

```lua
local retire = scope:adopt(outcome.candidate) -- single-use
adoptHost()
adoptMenu()
publishedStatus = candidateStatus
local failure = retire()
if failure ~= nil then
  error(failure, 0)
end
```

No callbacks, yields, or new preparation between adoption and
retirement draining. `scope:discard()` drops only the staged
candidate; `scope:release()` drains everything once. Retirement
closures, `discard`, and `release` are idempotent; adoption is
single-use. Stale, discarded,
superseded, or foreign candidates and leaves fail loudly. After a
generation is replaced or released its leaves can no longer draw or
sample — never retain them in a published snapshot.

## Drawing

Prepared image leaves draw directly; clip sampling resolves the
frame, and the frame's signed offset rides the anchor exactly once.
Clip `sample(tick)` takes the zero-based elapsed tick;
`frame(index)` is one-based and rejects out-of-range indexes instead
of falling back.

```lua
visuals.backgrounds.top:draw(graphics, 0, 0)
visuals.common.soil:frame(pot.soil + 1):draw(graphics, anchorX, 99)
plant[stageRole]:sample(pot.clipElapsed * 2):draw(graphics, anchorX, 96)
```

For standard `MenuSurface`/`MenuPainter` surfaces, omit the `image`
adapter and put prepared leaves (or clip frames) in
`MenuSurface.image` nodes; the painter defaults to the authenticated
prepared draw. Supplying an explicit adapter keeps its exact legacy
behavior. Specialized renderers that own their layout draw the leaves
directly, as Berry Pots does.

## Strictness

- Every role reachable in a ready snapshot must be in the selection.
  The runtime cannot infer a missing intended group, so assert role
  presence at the consumer (`assert(visuals.plants[key], ...)`) rather
  than falling back to substitutes.
- Malformed declarations, non-integer anchors, invalid frames, stale
  handles, and foreign graphics hosts are errors, not partial art.
- Text, fonts, windows, item icons, and other non-bundle collaborators
  keep their existing owners and preparation paths; the bundle owns
  only menu images, quads, and clip playback.

## Reference

Berry Pots is the end-to-end example: declarations and selection in
`game/hgss/src/berrypots/BerryPotsPresentationResources.lua`, direct
prepared draws in `game/hgss/src/berrypots/BerryPotsSurface.lua`, and
gated staged publication in
`game/hgss/src/berrypots/BerryPotsScreenState.lua`. Provider behavior
is covered by `libs/hgss/tests/presentation/menu_visual_bundle_test.lua`;
the leaf boundary by
`game/hgss/tests/berry_pots_presentation_resources_test.lua`.

## Checklist

- [ ] Declarations compiled once; selection composed per state.
- [ ] Every reachable role selected; `false` only when truly absent.
- [ ] Preparation funded by the caller's per-update allowance.
- [ ] Plans validated before adoption; retirement drained last.
- [ ] Draw reads only the published prepared tree; no loading at paint.
- [ ] Release/discard paths exercised, including a staged failure.
