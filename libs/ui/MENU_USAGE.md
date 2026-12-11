# Menu composition / interaction usage

Author-facing usage for `libs.ui.src.MenuSurface` (typed component trees
compiled to a resolved plan), `libs.ui.src.MenuInteraction` (the per-open
capture/focus/publication owner), and `libs.ui.src.MenuGesture` (pure
edge policies those owners compose). This is usage guidance, not a frozen
serialization schema; menus are trusted Lua code, so authors write
ordinary functions instead of binding through a data schema.

## Composition

A component is a plain function of typed props returning nodes:

```lua
local function Slot(p)
  return MenuSurface.control({
    id = p.id, identity = p.stamp, layer = "slots",
    rect = p.visualRect, hitRect = p.pressRect, dropRect = p.dropRect,
    focusable = true,
    gesture = p.occupied and "drag" or nil,
    action = { kind = "slot", slot = p.slot },
    children = MenuSurface.list(
      p.occupied and MenuSurface.image({
        layer = "slots", at = p.iconAt, visual = p.monIcon,
      }) or nil
    ),
  })
end
```

- `control` owns hit/focus/action; children paint (and may themselves be
  controls — nesting needs no compiler change).
- `group` composes a subtree: `offset` translates descendants' paint and
  hit/drop geometry, `clip` constrains paint and default hit admission,
  `hitClip` constrains hit admission only. All clips are written in the
  local coordinates of the node declaring them and move with every
  ancestor offset, so one component subtree can be reused at any
  enclosing offset. A control's own `clip` is paint-only; its `hitClip`
  cuts only its own press admission. Constructors return opaque tokens
  backed by private records: mutating props, child lists, or the token
  after construction cannot change admitted facts.
- Repetition/omission are Lua: `MenuSurface.each(items, fn)`,
  `MenuSurface.list(...)` (varargs, so nil/false entries drop at any
  position including first and last; one dense array argument also
  works), and `MenuSurface.when(cond, node)`. There are no string
  slots; dynamic facts are the lexical values components close over.
- Paint order is layer order, then declaration order within a layer.
  Input order is scoped: declaration order by default, except a group's
  `inputAbove = true` subtree precedes its earlier siblings.
- `dropRect` is independent source geometry (offsets and enclosing group
  clips apply; the control's own `hitClip` does not). Press and drop
  regions are deliberately separate in the source; keep them separate.
- `identity` is the one validity stamp (it defaults to `id`): the
  occupant/revision fact a held press or drag was taken under. Capture
  validity keys on it alone — there is no second subject stamp to keep
  in agreement.

## Admission

Nodes are admitted by the constructors (`control`/`group`/`image`/
`fill`/`text`/`custom`), which validate the static shape and detach
owned records where written; `MenuSurface.build(layers, root, opts?)`
compiles constructor-produced nodes only (raw hand-assembled records are
rejected) and resolves the tree once into an opaque plan: layer
membership, duplicate ids, focus links, group offsets and clip algebra,
and scoped input order. Present-payload companions (a text with a value
needs role + placement; an image needs visual + anchor) fail at
construction, never at first touch. Shared controls admit only the
`sameTargetRelease` (default), `activateOnDown`, and `drag` policies;
raw tolerance/region policies live in `MenuGesture` for owners that
route raw events themselves. Asset payloads (`visual`, text/custom
`value`) are borrowed immutable records; everything else (geometry,
colors, actions) is detached at construction. Neither construction nor build acquires
resources or graphics state. Query the plan with `hitTest` (first
touchable in scoped input order), `dropTest` (first drop rect in input
order), `targets`, `targetById`, `targetForAction`, and `focusGraph`;
`targetById` answers for every compiled visible control, including a
disabled one (no hit rect, no admission); `targets`, `hitTest`, and
`dropTest` read only the eligible press/focus/drop records, and
`targetForAction` matches only press/focus-activatable controls.
Execute paint with `draw` (clip-capable painter) or `emit` (per-layer,
exact clips). `alignedTextX` is the shared measured-origin calculation
for painters. `isPlan` is the cheap token-membership check for plan
owners.

Focus is declared per control (`focusable`, `neighbors`) or as one
graph in `opts.focus`; controls named by either are focusable by
default. A target's `hitRect` is the effective touch rectangle
(source ∩ effective hit clip), present exactly when `touchable` is true;
focus-only targets stay queryable with no hit rect. `targets` and
`hitTest` read the same resolved records, so admission never disagrees
between query paths.

## Interaction owner

One `MenuInteraction` instance per open menu owns capture, focus,
semantic activation, drag destinations, and the one pending feedback
sequence. The screen that owns the facts publishes the plan painters
read (`publish(plan)` always swaps it in). The interaction is composed
once per open and injected into its controller; it never rides inside
plan content, and leaf builders never publish into it. Publication has
no lifetime semantics of its own:

- Capture validity is decided at the next pointer edge against the
  frozen source descriptor (target id + `identity`). A paint-, focus-,
  or panel-only replacement keeps a held press or drag; removal of the
  source or an identity change turns the next move/release into a
  `cancel` event. Owners must consume that cancel — never fall back to
  a raw path after a migrated gesture was rejected or cancelled.
- `publish(nil)` retires the whole scope: plan, capture, feedback, and
  focus. Absence is a real publication state.
- `invalidate()` / `pointerCancel(id)` retire the held capture with an
  observable `cancel` event and leave feedback alone.

Pointer edges route through `pointerDown`/`pointerMove`/`pointerUp`/
`pointerCancel` and return normalized `activate`/`begin`/`move`/`end`/
`cancel` events. Every edge carries the same frozen source descriptor
(`action`, `targetId`, `identity`); the resolved destination rides
separately on `end` as `destination` (nil when nothing admitted the
drop). One pointer owns the capture; wrong-pointer and second-pointer
input is ignored.

- Drags: `end` events carry the destination resolved by the injected
  `destination(x, y, plan)` resolver, or by default the admitted
  `dropRect` geometry only — press geometry never accepts a drop by
  default. Domain owners decide commits from that destination. A
  resolver may return `false` for an explicit refusal.
- Activation: `activateId`, `activateAction`, and `activateFocused`
  dispatch through the same path as pointer activation — no synthesized
  touch coordinates. Drag-only, disabled, and drop-only targets refuse
  semantic activation. A
  release-policy control emits its `activate` only through the gesture
  policies in `MenuGesture`; owners that support only release
  activation assert the down edge is empty, so a policy change fails
  loudly instead of being silently discarded.
- Focus: `moveFocus(direction)` retains the focused id across plans
  over the published graph (`FocusGraph.move`). Stateful source
  navigators with their own cursor authority (for example the PC
  storage grid) stay sole owners of navigation and do not route through
  a second focus mirror. Hover, focus, press, and carrying stay
  distinct events/states.
- Feedback: one exclusive caller-clock sequence per interaction.
  `beginFeedback(now, duration, opts)` arms it (asserting none is
  pending), `sampleFeedback(now)` exposes progress to components,
  `advanceFeedback(now)` retires the slot and fires completion exactly
  once, and `cancelFeedback()` retires it silently — together with its
  input gate, so a cancelled press can never leave input gated behind
  a dead timer. `publish(nil)` cancels it with the scope.
  `MenuTimeline` remains the pure stage-schedule arithmetic
  (`prepare`/`phase`/`advance`/`total`) feedback durations are derived
  from.

## Host publication

`ApplicationPresentation:resolve(measurement, view)` publishes a host
plan in one call. Screens whose plan carries a leaf menu token that
must validate before the host plan swaps use the split form:
`prepare(measurement, view)` builds and validates the complete host
candidate without touching the published plan, capture, or pending
cancellation, and returns it with a synchronous single-use `adopt()`
closure. The screen validates its own leaf content against the
candidate, then calls `adopt()` and publishes the admitted token into
its interaction and commits its accepted markers — no fallible work
between those assignments. Adopting a stale, disposed, or already-used
closure fails before anything changes, and a rejected candidate leaves
the previous host/menu pair, markers, capture, and feedback intact for
a retry before the next input. `publish(nil)` is scope retirement at
close/dispose only, never a missing-layout fallback: a live screen
whose candidate lacks its required token rejects instead.

## Animated composition: rest plan plus sampled paint

A screen with source-specific animation keeps one admitted *resting*
plan — the token input reads and settled paint executes — and lets
its animator sample pure per-frame facts. Each presented frame, the
screen asks its own composition layer which paint layers that sample
differs on and builds at most one transient paint-only plan for
those layers (an intentionally empty replacement hides resting
paint); unchanged layers emit from the resting plan. Paint-only
nodes never admit input, focus, or drops, and a visual-only
replacement never republishes the interaction. The PC Storage
workspace is the production example: `PcStorageMenu.planFor` composes
the resting workspace in all four modes from components that declare
control and sprite together, `PcStorageAnimation` supplies the
sampled frame (scroll sets, panel slide offsets, flights, release
scale), `PcStorageMenu.paintFrame` selects the replaced layers, and
`PcStorageRenderer` executes the chosen plan per layer through
`MenuSurface.emit` with narrow skin adapters — no second painter, no
per-frame control rebuild, and no generic animation runtime. A
resting token is memoized on the facts that affect it (custody
revisions, mode, tray/menu scope, carry existence), never on pointer
coordinates or animation ticks.

## Example

One static button row set, built per state:

```lua
local function Row(p)
  return MenuSurface.control({
    id = p.id, layer = "rows", rect = p.rect,
    action = { kind = "choose", index = p.index },
    focusable = true,
    children = {
      MenuSurface.fill({ layer = "rows", rect = p.rect, color = p.face }),
      MenuSurface.text({
        layer = "rows",
        placement = { mode = "box", box = p.rect, alignment = "center" },
        value = p.label, role = "ui",
      }),
    },
  })
end

local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
  children = MenuSurface.each(entries, function(entry, index)
    return Row({ id = "entry:" .. index, index = index,
      label = entry.label, rect = rects[index], face = FACE })
  end),
}), { focus = graph })
```
