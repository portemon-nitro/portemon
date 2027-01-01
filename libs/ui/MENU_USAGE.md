# Menu composition / interaction usage

Author-facing usage for `libs.ui.src.MenuSurface` (typed component trees
compiled to a resolved plan), `libs.ui.src.MenuInteraction` (the per-open
capture/focus/publication owner), and `libs.ui.src.MenuGesture` (pure
edge policies those owners compose). This is usage guidance, not a frozen
serialization schema; menus are trusted Lua code, so authors write
ordinary functions instead of binding through a data schema.

Before composing, prepare the screen's images through the asset path in
[`docs/menu-assets.md`](../../docs/menu-assets.md): pure source recipes,
the session image pool, and the scoped candidate/committed publication
contract. Composition itself starts only once that preparation publishes
a ready bundle.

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
- `identity` is the occupant/revision validity stamp (it defaults
  to `id`): a fact the frozen action cannot carry. Release-policy
  capture validity also compares the frozen semantic action and
  gesture policy structurally (`MenuGesture.actionsEqual`), so the
  same id and identity under a changed action still stales a held
  press — authors never copy the action into a hand-built stamp. A
  held drag is the deliberate exception: only its source identity
  validates it, because carrying legitimately disables the source
  and changes new-press eligibility under it.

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
order), `targets`, `targetById`, `targetForAction`, `hitConflicts`, and
`focusGraph`;
`targetById` answers for every compiled visible control, including a
disabled one (no hit rect, no admission); `targets`, `hitTest`, and
`dropTest` read only the eligible press/focus/drop records, and
`targetForAction` matches only the unique press/focus-activatable
control for the queried fields (an ambiguous query fails loudly;
callers that know the row use `targetById`). `hitConflicts` names
pairs of touchable controls sharing one exact effective press
rectangle with different actions; partial overlaps are declared
precedence, not conflicts.
Execute paint with `draw` (clip-capable painter) or `emit` (per-layer,
exact clips). `alignedTextX` is the shared measured-origin calculation
for painters. `isPlan` is the cheap token-membership check for plan
owners.

### Command bindings

A screen binds its semantic commands as one executable set:
`opts.commands` maps each action `kind` to a definition
`{ gestures = {...}, validate = fn, draggedCancels = bool, execute = fn }`
where `execute` is required — admission without execution is not a
binding. When bound, every compiled control's kind must be bound,
activatable controls must use a supported gesture, and validators
assert on malformed frozen payloads, so a misspelled kind, a wrong
gesture, or a missing handler fails admission before any plan
publishes instead of doing nothing on first touch. The same set is
bound into the screen's `MenuInteraction`
(`MenuInteraction.new({ commands = ... })` or `bindCommands`, once:
the binding is immutable for the open's lifetime, and producers build
the one spec table and share it with both `build` and the
interaction); publication of a plan whose admitted contract (kinds,
gesture support, dragged-release policy) the binding does not cover
fails before adoption, leaving the retained plan, capture, and
feedback intact. The bound validators are the executable authority:
a contract-bearing candidate built under a weaker validator still
proves every activatable payload against the bound set, so matching
metadata alone never admits a malformed control. A geometry-only plan built without `commands`
(host geometry overrides) is validated target-by-target against the
same binding at preparation: unknown kinds, unsupported gestures,
and malformed payloads reject before adoption, while paint-only
plans with no activatable targets stay legal. The descriptor in the plan stays plain data (no closures);
executables live with the interaction. Every input route
(keyboard, pointer, semantic activation) resolves to the same
handler with an explicit `origin` argument (`"pointer"`,
`"keyboard"`, `"focused"`, `"semantic"`); modality differences that
are real (for example a keyboard clamp vs. a touch wrap) stay
explicit there, never in a second dispatch switch.
`opts.textRoles` / `opts.customOps` close the skin vocabulary the
same way, and `opts.strictHitRects = true` refuses exact-duplicate
press rectangles with different actions at admission. Stage-specific
command sets are ordinary subsets: a browse plan and a quantity
plan each bind only their own kinds while one interaction binding
covers the union their kinds appear in. The current stage rides a
separate publication scope (`preparePublish(plan, { allowedKinds })`):
an override may omit or relocate controls, but it cannot add a
command the stage does not admit, and direct routes are checked
against the last accepted scope. The scope never infers permissions
from visible targets (keyboard-only operations may have no plate).

Controls carry fixed semantic subjects in their descriptors wherever
the command names a specific thing (a summary address, a staged box
destination); genuinely relative commands (confirm the current
selection) declare that relativity instead of growing per-control
exceptions in stale-batch admission. `MenuSurface.checkCommands`
is the one validator both admission and binding share; a surface
prepared without handlers composes paint-only plans for tests and
renderers, while production composition always passes its screen's
handlers so plans admit under executable bindings.

Focus is declared per control (`focusable`, `neighbors`) or as one
graph in `opts.focus`; controls named by either are focusable by
default. `opts.spatialFocus = true` derives neighbors spatially
(from rects, via `FocusGraph.spatialCandidate`) for focusable
controls that declare neither; explicit neighbors and `opts.focus`
always win, and derivation never wraps. A target's `hitRect` is the effective touch rectangle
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

Ordinary pointer edges go through the one edge-to-command
dispatch, `pointer({ type = "down"|"move"|"up"|"cancel", pointerId, x, y, dragged })`,
which returns at most one outcome (`activate`/`begin`/`move`/`end`/
`cancel`) or nil when the edge was consumed without a semantic
event, and executes the bound command inside the activate/begin
edges — a begin handler returning `false` retires the capture at
once. An activate-on-down edge completes its press at activation
and holds no capture or completed-pointer state afterward: the
host session guarantees one down per physical contact, so a
release a modal owner consumes or drops can never suppress the
next click from the same stable pointer id. A binding declaring
`draggedCancels` rejects a host-dragged release as a cancel.
Specialized owners that resolve destinations or raw custody
continuations themselves may still use the lower-level
`pointerDown`/`pointerMove`/`pointerUp`/`pointerCancel`, which
return normalized event arrays and never execute commands. Every
edge carries the same frozen source descriptor (`action`,
`targetId`, `identity`); the resolved destination rides separately
on `end` as `destination` (nil when nothing admitted the drop).
One pointer owns the capture; wrong-pointer and second-pointer
input is ignored.

- Drags: `end` events carry the destination resolved by the injected
  `destination(x, y, plan)` resolver, or by default the admitted
  `dropRect` geometry only — press geometry never accepts a drop by
  default. Domain owners decide commits from that destination. A
  resolver may return `false` for an explicit refusal.
- Activation: `activateId`, `activateAction`, and `activateFocused`
  dispatch through the same bound handlers as pointer activation —
  no synthesized touch coordinates — and `executeCommand(action, origin)`
  runs a bound kind directly for keyboard routes whose selection is
  domain state rather than a plan target. That direct route is
  checked like every other ordinary route: while feedback gates
  input it executes nothing (returning nil), and while a bound plan
  is published the kind must be one that plan's contract admits
  (handlers still validate payloads against live domain state).
  It takes no event argument: already-admitted pointer/semantic
  edges dispatch privately inside the interaction, so no caller can
  opt out of the gate or scope by handing a direct call an event.
  Drag-only, disabled, and
  drop-only targets refuse semantic activation. A release-policy
  control emits its `activate` only through the gesture policies in
  `MenuGesture`; owners that support only release activation assert
  the down outcome is nil, so a policy change fails loudly
  instead of being silently discarded.
- Focus: `focusByIndex(ids, index)`, `focusIndex(ids)`, and
  `moveFocusCursor(direction, ids)` bind a domain-owned cursor (a
dense id list plus an index) to the interaction focus without
  string-parsing target ids; `moveFocusCursor` seeds the first id
  when no focus is published yet. `focusChange(direction)` retains the focused id across plans
  over the published graph (`FocusGraph.move`) and reports
  `{ previousId, id, direction, moved }` — the caller supplies its
  source cue exactly when `moved` is true. `moveFocus` returns just
  the id. Stateful source navigators with their own cursor authority
  (for example the PC storage grid) stay sole owners of navigation
  and do not route through a second focus mirror. Hover, focus,
  press, and carrying stay distinct events/states.
- Feedback: one exclusive caller-clock sequence per interaction that
  owns the latched payload, its prepared `MenuTimeline` schedule,
  and the input gate together. `beginFeedback(now, duration, opts)`
  arms it with `{ payload, schedule, gateInput, onComplete }`
  (asserting none is pending, and — with `gateInput` — that no
  capture is held, so the caller retires it first and consumes its
  cancel), `sampleFeedback(now)` exposes elapsed/progress, the
  schedule `phase`, and the frozen `payload` to components,
  `advanceFeedback(now)` retires the slot and fires completion with
  the payload exactly once, and `cancelFeedback()` retires it
  silently — together with its input gate, so a cancelled press can
  never leave input gated behind a dead timer. While gated, every
  new activation route is refused at this boundary: `pointerDown`,
  `activateId`/`activateAction`/`activateFocused`, direct
  `executeCommand`, and `moveFocus`.
  Releases and cancellations of already-held captures stay routable,
  so no required drag cleanup is dropped. `publish(nil)` cancels it
  with the scope. The interaction's timer is the one clock: leaf
  phase and pending-action state derive from `sampleFeedback`,
  never a mirrored record. `MenuTimeline` remains the pure
  stage-schedule arithmetic (`prepare`/`phase`/`advance`/`total`).

## Host publication

`ApplicationPresentation:resolve(measurement, view)` publishes a host
plan in one call. Screens whose plan carries a leaf menu token that
must validate before the host plan swaps use the split form:
`prepare(measurement, view)` builds and validates the complete host
candidate without touching the published plan, capture, or pending
cancellation, and returns it with a synchronous single-use `adopt()`
closure. The screen validates its own leaf content against the
candidate, then prepares the menu side with
`interaction:preparePublish(token)` — which runs every fallible
menu admission check and resolves retained focus before either side
adopts — then calls the host `adopt()`, the menu adoption, and
commits its accepted markers, in that order, with no fallible work
between those assignments. Adopting a stale, disposed, or
already-used closure fails before anything changes (a menu adoption
is bound to its preparation epoch: a candidate prepared before a
later publication or command binding rejects instead of overwriting
it), and a rejected candidate leaves
the previous host/menu pair, markers, capture, and feedback intact for
a retry before the next input. `publish(nil)` is scope retirement at
close/dispose only, never a missing-layout fallback: a live screen
whose candidate lacks its required token rejects instead.
`MenuSession` composes this whole sequence: give it the presentation
and interaction plus `tokenOf`/`stageKinds`/`focusId` resolvers, then
`publish(measurement, status, { memoKey = ... })` (or
`publishWithAssets` for a ready lease bundle, adopting assets first
and retiring last). A memo-key hit returns the remembered plan
without re-resolving the host but re-syncs the menu token and focus
when they drifted (for example across a child excursion); the caller
guarantees status and measurement coherence under the key.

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

local commands = {
  choose = {
    gestures = { sameTargetRelease = true },
    validate = function(action, id)
      assert(type(action.index) == "number", id .. " choose needs an index")
    end,
    execute = function(action)
      assert(entries[action.index] ~= nil, "choose names a real entry")
      playDecideCue() -- the screen's own source cue, owned here
      interaction:beginFeedback(now, PRESS_TICKS, { gateInput = true,
        payload = action,
        onComplete = function(done) commitChoice(entries[done.index]) end })
    end,
  },
}
local interaction = MenuInteraction.new({ commands = commands })

local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
  children = MenuSurface.each(entries, function(entry, index)
    return Row({ id = "entry:" .. index, index = index,
      label = entry.label, rect = rects[index], face = FACE })
  end),
}), {
  focus = graph,
  -- Bound at admission: a misspelled kind, a wrong gesture, or a
  -- missing handler fails this build instead of no-oping on touch.
  commands = commands,
  textRoles = { ui = true },
})
```

Every route resolves to the one bound handler — cues, gating, and
the commit live there, never on an input branch:

```lua
interaction:pointer({ type = "up", pointerId = id, x = x, y = y })  -- touch release
interaction:activateFocused()          -- keyboard confirm
interaction:activateId("entry:" .. n)  -- scripted intent
-- (a keyboard route whose selection is domain state instead:)
interaction:executeCommand({ kind = "choose", index = n }, "keyboard")
```

No generic cue is inferred from the command kind, and genuinely
different keyboard/touch behavior stays explicit (here: none —
choose means one thing). The PC marking editor is the production
proof: its bit toggles and OK/Cancel plates are admitted controls
whose commands run the same submit/cancel operations as the
keyboard grid nodes.
