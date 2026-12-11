# libs/ui Agent Guidance

This package owns the narrow game-independent widget primitives:

- `Button` — generic layered rounded-rectangle geometry and hit-test.
- `TextButton` and `ImageButton` — composition over `Button`.
- `LayoutGeometry` — generic rectangle/fit/host↔logical geometry (copied rects, containment, overlap, inset, centered uniform fit, host/logical transforms). Semantic game layouts stay consumers and keep their own placement policy.
- `PixelScale` owns integer presentation policy: preferred integer scale selection, ceil-covered logical allocations, and logical-pixel snapping. Generic rectangle validation, fit geometry, placement records, and host↔logical transforms belong to `LayoutGeometry`. `PixelScale` composes `LayoutGeometry`; it must not reproduce or wrap its generic public APIs.
- Pixel-authored raster content on the integer lane uses a positive integer physical framebuffer magnification, including widgets, sprites, glyphs, and frame surfaces. Host-unit scale may be fractional only when the display pixel ratio makes the physical magnification integral. Responsive content reflows or clips at native scale; fixed surfaces with no safe integer fit stay unavailable unless an explicit uncropped fit is published. Explicit fractional-fit placements (marked `pixelMode = "fit"`) deliberately allow fractional physical magnification and share the one published placement between paint and pointer inversion. `PixelScale` assertions stay strict and never admit the fit marker.
- `LogicalSurface` owns stateless execution of one logical coordinate boundary: `draw` applies a resolved placement (single root transform with intersected clipping) and `clip` scopes a logical subregion, both restoring borrowed graphics state even on callback failure. It allocates no GPU objects, retains no state, and knows no application, topology, or device.
- `ListSurface` owns framed scrollable list geometry (surface, content, visible-row windows, marker/label/value rects, preferred width) and the row-marker outline. Row content, frame art, text, and selection state stay with the consumer.
- `FocusGraph` owns stateless ordered directional candidate resolution (`FocusGraph.move`), stateless reconciliation across explicit replacement graphs (`FocusGraph.reconcile`), and pure rectangle candidate ranking (`FocusGraph.spatialCandidate`). Graph construction, semantic regions, current focus state, wrap policy, enabled state, pointer behavior, history, layout, and rendering remain consumer-owned.
- `MenuSurface` owns typed menu composition: Lua component functions return opaque node tokens (`control`/`group`/`image`/`fill`/`text`/`custom`, composed with `each`/`list`/`when`); the constructors are the one node admission boundary (validate+detach once into private records, raw records rejected, caller mutation after construction cannot rewrite admitted facts), and `build(layers, root, opts?)` compiles constructor nodes into an opaque snapshot plan queried through `hitTest`/`dropTest`/`targets`/`targetById`/`targetForAction`/`focusGraph`/`isPlan` and executed through `emit`/`draw`. Groups compose offset/clip and scoped input order (`inputAbove`); clips are declared in the declaring node's local coordinates and translate with ancestor offsets, uniformly at root, group, and control children. Press (`hitRect`) and drop (`dropRect`) geometry stay independent, `identity` is the single capture validity stamp, and `targetById` answers for every compiled visible control (including disabled ones, with no hit rect or admission) while `targets`/`targetForAction` expose only eligible/activatable records. Shared controls admit only `sameTargetRelease`/`activateOnDown`/`drag`; there is no string-binding recipe schema for trusted Lua code. It owns no resources, input/session state, game actions, or source formats. See `MENU_USAGE.md` beside this file.
- `MenuInteraction` owns the per-open menu mechanics over one admitted plan: publication that always swaps the current plan (`publish(nil)` retires the scope; the owner is composed once per open and injected into its controller, never carried in plan content), single-pointer capture validated at each edge by frozen source identity, drag destination resolution (injected resolver or admitted drop rects only), semantic activation without synthesized coordinates, retained focus over the published graph, and one exclusive caller-clock feedback sequence with input gating. Domain commits stay with screens. `ApplicationPresentation` remains the application/pane publication boundary beneath it — `prepare` builds and validates a host candidate without publishing, and its single-use synchronous `adopt()` closure installs that candidate only after the leaf has validated its menu token — so a rejected candidate never partially replaces the host/menu pair; menu plans publish into interactions only at that adoption, never through competing per-screen getters/keys.
- `MenuGesture` owns the small pure activation policies over resolved targets (`sameTargetRelease` by target id plus semantic identity, `activateOnDown`, `releaseWithinTolerance` with travel cancellation and owner/target scope matching, `drag` emitting `begin`/`drag`/`dragEnd` with endpoint coordinates) and the `validateParams` policy-parameter validator raw owners use at capture. Shared plan admission admits only the non-tolerance policies; owners needing tolerance/region routing keep raw events via this reducer and never enter `MenuInteraction` for them. Ordinary capture lifetime lives in `MenuInteraction`; owners needing raw routing keep raw events themselves and never enter the reducer. There is no `custom` policy.
- `MenuTimeline` owns pure fixed-tick stage arithmetic over opaque prepared schedules (`prepare`/`phase`/`advance`/`total`); callers own elapsed ticks and any pending action.
- `ScreenTopology` describes host display capabilities and surfaces. `DisplayContext` measures
  drawable and topology facts. `ApplicationLayout` resolves shared placement and frame
  geometry, and `ApplicationPresentation` owns publication of a resolved presentation plan.
  These mechanisms do not own feature-specific semantic layouts or retail application policy.

## Ownership

- No first-party production dependencies. Game and asset state stays in consumers.
- Widgets receive an injected LÖVE-like graphics object (`setColor`, `rectangle`, plus transform/line stack for TextButton) and caller-owned color/content adapters. They never read global `love`, own GPU resources, or require `game`, `libs/hgss`, `libs/assets`, or `romdump`.
- Resolved geometry is a caller-owned snapshot; widgets retain no state, resources, or semantic selection/navigation between calls.

## Boundaries

- Generic widgets, display facts, and shared presentation behavior belong here. HGSS-specific
  dialogue, field-menu, font, or source-aware UI stays in `libs/hgss/src/ui`. Semantic retail
  layouts and interfaces remain in their feature consumers and keep their own placement policy.
- Every new shared abstraction needs a concrete current consumer in the repository. A single caller is evidence to keep code local.

## Verification

- `scripts/test.sh --filter "libs.ui.tests"` proves the family.
- `tests/architecture/module_boundaries_test.lua` enforces the leaf package and allowed consumers.
