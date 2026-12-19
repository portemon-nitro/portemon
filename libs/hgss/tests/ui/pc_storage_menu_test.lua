-- PC Storage Move-mode slice through production composition: the box
-- grid and party panel are one admitted plan (PcStorageMenu) built from
-- a real-shaped Storage view, press admission reads that plan, custody
-- destinations resolve through PcStorageGeometry, and a held drag
-- survives panel-only republication while source replacement cancels
-- it. Custody commits themselves stay in StorageScreenState (covered by
-- game.hgss.tests.pc_storage_state_test); this file proves the slice
-- mechanics those commits now consume. Navigation is not proven here:
-- the retail grid is the sole authority and its own suite covers it.

local Assert = require("tests.support.Assert")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PcPresentationFixture = require("tests.support.PcPresentationFixture")
local PcStorageAnimation = require("libs.hgss.src.ui.PcStorageAnimation")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageMenu = require("libs.hgss.src.ui.PcStorageMenu")

local T = {}

local function view(overrides)
  local boxSlots = {}
  for index = 1, 30 do
    boxSlots[index] = false
  end
  boxSlots[1] = { iconKey = "mon:bulbasaur", species = "BULBASAUR" }
  boxSlots[8] = { iconKey = "mon:eevee", species = "EEVEE" }
  local result = {
    mode = 2,
    activeBox = 0,
    boxSlots = boxSlots,
    party = {
      { iconKey = "mon:pikachu", species = "PIKACHU" },
      { iconKey = "mon:snorlax", species = "SNORLAX" },
    },
    tray = "closed",
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      result[key] = value
    end
  end
  return result
end

local REVISIONS = { box = 3, party = 5 }

-- One box title rule: a persisted custom name wins, the compiled boxes
-- read their source labels, and expansion boxes format theirs.
function T.box_labels_prefer_the_custom_name_then_the_compiled_rule()
  local manifest = PcPresentationFixture.manifest()
  Assert.equal(PcStorageMenu.boxLabel(manifest, 0, "MY BOX"), "MY BOX", "a custom name wins")
  Assert.equal(PcStorageMenu.boxLabel(manifest, 0, nil), manifest.storage.boxNames[1], "box 0 reads its label")
  Assert.equal(PcStorageMenu.boxLabel(manifest, 17, nil), manifest.storage.boxNames[18], "box 17 reads its label")
  Assert.equal(PcStorageMenu.boxLabel(manifest, 18, nil), "BOX 19", "expansion boxes format their label")
end

function T.move_browse_plan_admits_box_slots_with_drag_only_on_occupied_cells()
  local prepared = PcStorageMenu.prepare(PcPresentationFixture.manifest())
  local plan = assert(PcStorageMenu.planFor(prepared, view(), REVISIONS), "Move browse admits a workspace plan")
  local occupied = assert(MenuSurface.targetById(plan, "box:0:0"))
  Assert.equal(occupied.gesture, "drag", "an occupied cell is a drag source")
  Assert.deepEqual(occupied.action.address, { kind = "box", box = 0, slot = 0 })
  Assert.equal(occupied.action.mode, 2)
  Assert.equal(occupied.action.sourceRevision, REVISIONS.box)
  Assert.equal(occupied.action.dragAction, "move")
  Assert.isTrue(occupied.action.occupied)
  local empty = assert(MenuSurface.targetById(plan, "box:0:1"))
  Assert.equal(empty.gesture, "activateOnDown", "an empty cell activates, never drags")
  Assert.isNil(empty.action.dragAction)
  Assert.isFalse(empty.action.occupied)
  local hit = MenuSurface.hitTest(plan, 20, 50)
  Assert.notNil(hit)
  Assert.equal(hit.id, "box:0:0")
  Assert.isNil(MenuSurface.focusGraph(plan)["box:0:0"], "box cells carry no PC focus graph")
end

function T.party_panel_group_wins_overlap_and_owns_its_region()
  local prepared = PcStorageMenu.prepare(PcPresentationFixture.manifest())
  local plan = assert(PcStorageMenu.planFor(prepared, view({ tray = "left" }), REVISIONS))
  local party = assert(MenuSurface.targetById(plan, "party:0"))
  Assert.equal(party.gesture, "drag")
  Assert.deepEqual(party.action.address, { kind = "party", slot = 0 })
  Assert.equal(party.action.sourceRevision, REVISIONS.party)
  local rect = assert(party.hitRect, "party press rects are the source grid hits")
  local hit = MenuSurface.hitTest(plan, rect.x + 2, rect.y + 2)
  Assert.notNil(hit)
  Assert.equal(hit.id, "party:0", "the inputAbove party group owns the overlap with the box grid")
  local box = assert(MenuSurface.targetById(plan, "box:0:0"))
  Assert.isFalse(box.touchable, "box press admission rests while the moveParty panel owns the grid")
  Assert.isNil(box.hitRect)
end

function T.drop_geometry_stays_with_the_custody_owner_not_the_plan()
  local prepared = PcStorageMenu.prepare(PcPresentationFixture.manifest())
  local plan = assert(PcStorageMenu.planFor(prepared, view(), REVISIONS), "Move browse admits a workspace plan")
  -- The clamped gutter belongs to PcStorageGeometry.boxDropSlot (the
  -- custody resolver), not to a second copy in the plan...
  Assert.equal(PcStorageGeometry.boxDropSlot(9, 50), 0, "the left gutter clamps into column zero")
  -- ...and press admission does not widen to the drop bounds.
  Assert.isNil(MenuSurface.hitTest(plan, 9, 50), "the press rect does not widen to the drop bounds")
  local edge = assert(MenuSurface.targetById(plan, "box:0:0"))
  Assert.isNil(edge.dropRect, "the workspace plan carries no duplicate drop geometry")
end

function T.destination_resolver_applies_custody_geometry()
  local spec = {
    source = { kind = "box", slot = 0, box = 0 },
    action = "move",
    kind = "mon",
    tray = "left",
    boxTray = "closed",
    trayBox = 0,
    activeBox = 0,
    partyCount = 2,
    firstEmptySlot = function(box)
      if box == 1 then
        return nil
      end
      return 4
    end,
  }
  -- Party drop rect for slot 0 on the left panel accepts the drop.
  local partyDest = PcStorageMenu.destinationAt(spec, 30, 62)
  Assert.notNil(partyDest)
  Assert.equal(partyDest.kind, "party")
  Assert.equal(partyDest.slot, 0)
  -- Box grid drops resolve through the clamped slot query.
  local boxDest = PcStorageMenu.destinationAt(spec, 140, 100)
  Assert.notNil(boxDest)
  Assert.equal(boxDest.kind, "box")
  Assert.notNil(boxDest.slot)
  -- A lowered party panel is off-screen: its old drop area is box grid only.
  local lowered = {
    source = { kind = "party", slot = 0 },
    action = "move",
    kind = "mon",
    tray = "left",
    boxTray = "closed",
    boxTrayBefore = "closed",
    trayBox = 0,
    activeBox = 0,
    panelLowered = 1,
    partyCount = 2,
    firstEmptySlot = function()
      return 0
    end,
  }
  local loweredDest = PcStorageMenu.destinationAt(lowered, 30, 62)
  Assert.notNil(loweredDest, "the lowered point still resolves, as box grid")
  Assert.equal(loweredDest.kind, "box", "a lowered panel no longer accepts party drops")
  local loweredBox = PcStorageMenu.destinationAt(lowered, 140, 100)
  Assert.notNil(loweredBox)
  Assert.equal(loweredBox.kind, "box")
  -- Tray thumbnail naming a full box refuses (false), like custody expects.
  local traySpec = {
    source = { kind = "box", slot = 0, box = 0 },
    action = "move",
    kind = "mon",
    tray = "right",
    boxTray = "box",
    trayBox = 0,
    activeBox = 0,
    partyCount = 2,
    firstEmptySlot = function()
      return nil
    end,
  }
  Assert.isFalse(PcStorageMenu.destinationAt(traySpec, 77, 20), "a full named tray box refuses the drop")
end

function T.slice_drag_flows_through_the_shared_interaction()
  local prepared = PcStorageMenu.prepare(PcPresentationFixture.manifest())
  local plan = assert(PcStorageMenu.planFor(prepared, view({ tray = "left" }), REVISIONS))
  local interaction = MenuInteraction.new({
    destination = function(x, y)
      return PcStorageMenu.destinationAt({
        source = { kind = "party", slot = 0 },
        action = "move",
        kind = "mon",
        tray = "left",
        boxTray = "closed",
        trayBox = 0,
        activeBox = 0,
        partyCount = 2,
        firstEmptySlot = function()
          return 0
        end,
      }, x, y)
    end,
  })
  interaction:publish(plan)
  local box = assert(MenuSurface.targetById(plan, "box:0:0"))
  Assert.isNil(box.hitRect, "box press rects rest while the party panel owns the grid")
  -- Box press admission rests while the party panel owns the grid, so
  -- the slice source here is the party panel itself.
  local party = assert(MenuSurface.targetById(plan, "party:0"))
  local partyRect = assert(party.hitRect)
  local began = interaction:pointerDown({ pointerId = "touch:1", x = partyRect.x + 2, y = partyRect.y + 2 })
  Assert.equal(began[1].type, "begin")
  Assert.equal(began[1].targetId, "party:0")
  local ended = interaction:pointerUp({ pointerId = "touch:1", x = 140, y = 100 })
  Assert.equal(ended[1].type, "end")
  Assert.equal(ended[1].targetId, "party:0", "end carries the party source, not the box destination")
  Assert.notNil(ended[1].destination)
  Assert.equal(ended[1].destination.kind, "box")
  -- A cancelled drag cannot commit: ownership loss cancels the capture.
  interaction:pointerDown({ pointerId = "touch:1", x = partyRect.x + 2, y = partyRect.y + 2 })
  local cancelled = interaction:pointerCancel("touch:1")
  Assert.equal(cancelled[1].type, "cancel")
  Assert.equal(cancelled[1].targetId, "party:0")
  Assert.equal(#interaction:pointerUp({ pointerId = "touch:1", x = 140, y = 100 }), 0)
end

function T.panel_republication_keeps_a_held_box_drag_and_swaps_the_plan()
  local prepared = PcStorageMenu.prepare(PcPresentationFixture.manifest())
  local closedPlan = assert(PcStorageMenu.planFor(prepared, view(), REVISIONS))
  local interaction = MenuInteraction.new({
    destination = function(x, y)
      return PcStorageMenu.destinationAt({
        source = { kind = "box", slot = 0, box = 0 },
        action = "move",
        kind = "mon",
        tray = "left",
        boxTray = "closed",
        trayBox = 0,
        activeBox = 0,
        partyCount = 2,
        firstEmptySlot = function()
          return 0
        end,
      }, x, y)
    end,
  })
  interaction:publish(closedPlan)
  local source = assert(MenuSurface.targetById(closedPlan, "box:0:0"))
  local rect = assert(source.hitRect)
  local began = interaction:pointerDown({ pointerId = "touch:1", x = rect.x + 2, y = rect.y + 2 })
  Assert.equal(began[1].type, "begin")
  Assert.equal(began[1].targetId, "box:0:0")
  -- Opening the tray with no revision change publishes a new plan
  -- (party targets admitted, box press resting): the interaction must
  -- retain THAT plan, and the held box drag stays valid by identity.
  local openPlan = assert(PcStorageMenu.planFor(prepared, view({ tray = "left" }), REVISIONS))
  interaction:publish(openPlan)
  Assert.equal(interaction:plan(), openPlan, "the interaction retains the latest admitted plan")
  local ended = interaction:pointerUp({ pointerId = "touch:1", x = 140, y = 100 })
  Assert.equal(#ended, 1)
  Assert.equal(ended[1].type, "end", "a panel-only change does not cancel the held drag")
  Assert.equal(ended[1].targetId, "box:0:0")
  Assert.notNil(ended[1].destination)
  Assert.equal(ended[1].destination.kind, "box")
end

function T.plan_exists_in_every_mode_and_beneath_editors()
  local prepared = PcStorageMenu.prepare(PcPresentationFixture.manifest())
  Assert.notNil(PcStorageMenu.planFor(prepared, view({ mode = 1 }), REVISIONS), "withdraw composes the workspace")
  Assert.notNil(PcStorageMenu.planFor(prepared, view({ mode = 0 }), REVISIONS), "deposit composes the workspace")
  Assert.notNil(
    PcStorageMenu.planFor(prepared, view({ editor = { kind = "wallpaper" } }), REVISIONS),
    "the workspace still composes beneath an editor"
  )
end

local function requirePrepared()
  Assert.notNil(PcStorageMenu.prepare, "the menu module prepares source geometry once per open")
  return PcStorageMenu.prepare(PcPresentationFixture.manifest())
end

local function workspaceView(overrides)
  local boxSlots = {}
  for index = 1, 30 do
    boxSlots[index] = false
  end
  boxSlots[1] = { iconKey = "mon:bulbasaur", species = "BULBASAUR", heldItem = "NONE" }
  boxSlots[8] = { iconKey = "mon:eevee", species = "EEVEE", heldItem = "POTION", itemIconKey = "potion" }
  local result = {
    mode = 2,
    activeBox = 0,
    wallpaperId = 0,
    boxName = "BOX 1",
    wallpaperUnlocks = {},
    boxSlots = boxSlots,
    party = {
      { iconKey = "mon:pikachu", species = "PIKACHU", heldItem = "NONE" },
      { iconKey = "mon:snorlax", species = "SNORLAX", heldItem = "NONE" },
    },
    tray = "closed",
    focus = { domain = "box", slot = 0 },
    cursor = { x = 24, y = 52, pose = "browse" },
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      result[key] = value
    end
  end
  return result
end

local function center(rect)
  return rect.x + rect.width / 2, rect.y + rect.height / 2
end

local function layerOps(plan, layer)
  local ops = {}
  local sink = {}
  for _, kind in ipairs({ "image", "fill", "text", "custom" }) do
    sink[kind] = function(op)
      ops[#ops + 1] = op
    end
  end
  local ok, failure = pcall(MenuSurface.emit, plan, layer, sink)
  Assert.isTrue(ok, "the resting plan carries the " .. layer .. " layer: " .. tostring(failure))
  return ops
end

local function opHasPoint(op, x, y)
  local anchor = op.anchor or op.at
  if type(anchor) == "table" and anchor.x == x and anchor.y == y then
    return true
  end
  local rect = op.rect
  if type(rect) == "table" then
    -- A resolved sprite may name its top-left or its centre; both are
    -- the same declared anchor expressed in the op's own terms.
    if rect.x == x and rect.y == y then
      return true
    end
    if rect.width ~= nil and rect.x + rect.width / 2 == x and rect.y + rect.height / 2 == y then
      return true
    end
  end
  return false
end

local function opsNear(ops, x, y)
  local found = 0
  for _, op in ipairs(ops) do
    if opHasPoint(op, x, y) then
      found = found + 1
    end
  end
  return found
end

function T.ordinary_workspace_exists_in_every_mode_with_full_source_actions()
  local prepared = requirePrepared()
  local expectedDrag = { [1] = "withdraw", [2] = "move" }
  for mode = 0, 3 do
    local tray = mode == 0 and "left" or "closed"
    local plan = PcStorageMenu.planFor(prepared, workspaceView({ mode = mode, tray = tray }), REVISIONS)
    Assert.notNil(plan, "mode " .. mode .. " composes a resting workspace plan")
    local box = assert(MenuSurface.targetById(plan, "box:0:0"), "mode " .. mode .. " declares the active-box slot")
    Assert.equal(box.action.kind, "slot")
    Assert.deepEqual(box.action.address, { kind = "box", box = 0, slot = 0 })
    Assert.equal(box.action.mode, mode)
    Assert.equal(box.action.sourceRevision, REVISIONS.box)
    Assert.isTrue(box.action.occupied)
    if expectedDrag[mode] ~= nil then
      Assert.equal(box.gesture, "drag", "mode " .. mode .. " occupied box cell drags")
      Assert.equal(box.action.dragAction, expectedDrag[mode])
    else
      Assert.isNil(box.action.dragAction, "mode " .. mode .. " occupied box cell never drags")
    end
    local empty = assert(MenuSurface.targetById(plan, "box:0:1"))
    Assert.isFalse(empty.action.occupied)
    Assert.isNil(empty.action.dragAction, "an empty cell is never a drag source")
    Assert.isNil(MenuSurface.focusGraph(plan)["box:0:0"], "mode " .. mode .. " carries no PC focus graph")
  end
  -- Item mode lifts only a mon actually holding an item (slot 7).
  local itemPlan = PcStorageMenu.planFor(prepared, workspaceView({ mode = 3 }), REVISIONS)
  local held = assert(MenuSurface.targetById(itemPlan, "box:0:7"))
  Assert.equal(held.gesture, "drag")
  Assert.equal(held.action.dragAction, "swapItems")
  local bare = assert(MenuSurface.targetById(itemPlan, "box:0:0"))
  Assert.equal(bare.gesture, "activateOnDown", "an item-less mon activates instead of dragging")
  -- Deposit party pickup drags; the box grid itself only accepts drops.
  local depositPlan = PcStorageMenu.planFor(prepared, workspaceView({ mode = 0, tray = "left" }), REVISIONS)
  local party = assert(MenuSurface.targetById(depositPlan, "party:0"))
  Assert.equal(party.gesture, "drag")
  Assert.equal(party.action.dragAction, "deposit")
  Assert.deepEqual(party.action.address, { kind = "party", slot = 0 })
  Assert.equal(party.action.sourceRevision, REVISIONS.party)
  local restingBox = assert(MenuSurface.targetById(depositPlan, "box:0:0"))
  Assert.isFalse(restingBox.touchable, "deposit box cells stay addressable but rest until a carry")
  Assert.isNil(restingBox.hitRect)
end

function T.rest_plan_paints_the_actual_workspace_on_named_layers()
  local prepared = requirePrepared()
  local plan = PcStorageMenu.planFor(prepared, workspaceView(), REVISIONS)
  local boxRect = PcStorageGeometry.boxSlotRect(0)
  local bx, by = center(boxRect)
  Assert.isTrue(opsNear(layerOps(plan, "boxIcons"), bx, by) >= 1, "the box slot sprite is declared paint")
  Assert.isTrue(opsNear(layerOps(plan, "boxIcons"), bx - 4, by - 4) >= 0)
  Assert.equal(#layerOps(plan, "partyIcons"), 0, "a closed party panel paints no resting party icons")
  Assert.isTrue(#layerOps(plan, "background") >= 1, "the pane background is declared paint")
  Assert.isTrue(#layerOps(plan, "wallpaper") >= 1, "the wallpaper is declared paint")
  -- Open party panel: party sprites ride the partyIcons layer and the
  -- panel owns the overlap, while box sources stay addressable.
  local openPlan = PcStorageMenu.planFor(prepared, workspaceView({ tray = "left" }), REVISIONS)
  local partyRect = PcStorageGeometry.partySlotRect(0, "left")
  local px, py = center(partyRect)
  Assert.isTrue(opsNear(layerOps(openPlan, "partyIcons"), px, py) >= 1, "party sprites are declared paint")
  local hit = MenuSurface.hitTest(openPlan, px, py)
  Assert.notNil(hit)
  Assert.equal(hit.id, "party:0")
  local covered = assert(MenuSurface.targetById(openPlan, "box:0:0"))
  Assert.isFalse(covered.touchable, "the open panel rests box press admission without erasing the source")
end

function T.ordinary_commands_are_declared_at_their_source_points()
  local prepared = requirePrepared()
  local plan = PcStorageMenu.planFor(prepared, workspaceView(), REVISIONS)
  local function hitAt(rect)
    local x, y = center(rect)
    return MenuSurface.hitTest(plan, x, y)
  end
  local title = hitAt(PcStorageGeometry.BOX_TITLE_RECT)
  Assert.notNil(title, "the box title answers at its source rect")
  Assert.equal(title.action.kind, "command")
  local arrow = hitAt(PcStorageGeometry.BOX_ARROW_RECTS.right)
  Assert.notNil(arrow, "the next-box arrow answers at its source rect")
  Assert.equal(arrow.action.kind, "command")
  local buttons = PcStorageGeometry.bottomButtons(workspaceView())
  Assert.isTrue(#buttons >= 1)
  local button = hitAt(buttons[1].rect)
  Assert.notNil(button, "the bottom bar answers at its source rect")
  Assert.equal(button.action.kind, "command")
  -- An open action list declares its rows over the workspace.
  local menuView =
    workspaceView({ menu = { actions = { "move", "summary" }, selected = 1, address = { kind = "box", slot = 0 } } })
  local menuPlan = PcStorageMenu.planFor(prepared, menuView, REVISIONS)
  local rowRect = PcStorageGeometry.actionButtonRect(2, 0)
  local rx, ry = center(rowRect)
  local row = MenuSurface.hitTest(menuPlan, rx, ry)
  Assert.notNil(row, "an action row answers at its source rect")
  Assert.equal(row.action.kind, "command")
  Assert.isTrue(#layerOps(menuPlan, "actionRows") >= 1, "action rows are declared paint")
  Assert.isTrue(#layerOps(menuPlan, "bottomButtons") >= 1, "bottom buttons are declared paint")
  -- The box tray strip declares thumbnails at the source columns.
  local boxes = {}
  for column = 0, 5 do
    boxes[column + 1] =
      { box = column, name = "BOX " .. (column + 1), count = 0, wallpaperId = column, dots = {}, active = column == 0 }
  end
  local trayPlan = PcStorageMenu.planFor(
    prepared,
    workspaceView({
      tray = "right",
      boxTray = { mode = "box", trayBox = 0, page = 0, changeBox = false, boxes = boxes },
    }),
    REVISIONS
  )
  local thumbRect = PcStorageGeometry.traySlotRect(2, false)
  local tx, ty = center(thumbRect)
  local thumb = MenuSurface.hitTest(trayPlan, tx, ty)
  Assert.notNil(thumb, "a tray thumbnail answers at its source rect")
  Assert.equal(thumb.action.kind, "command")
  Assert.isTrue(#layerOps(trayPlan, "tray") >= 1, "the tray strip is declared paint")
end

function T.rest_key_ignores_drag_coordinates_but_tracks_resting_facts()
  local prepared = requirePrepared()
  Assert.notNil(PcStorageMenu.restKey, "resting composition exposes its memo key")
  local resting = workspaceView()
  local dragged = workspaceView({
    drag = { kind = "mon", x = 140, y = 90, pointerId = "pen" },
    carry = { kind = "mon", action = "move", source = { kind = "box", box = 0, slot = 0 } },
  })
  local draggedElsewhere = workspaceView({
    drag = { kind = "mon", x = 40, y = 60, pointerId = "pen" },
    carry = { kind = "mon", action = "move", source = { kind = "box", box = 0, slot = 0 } },
  })
  Assert.equal(
    PcStorageMenu.restKey(prepared, dragged, REVISIONS),
    PcStorageMenu.restKey(prepared, draggedElsewhere, REVISIONS),
    "physical drag coordinates never rekey the resting plan"
  )
  Assert.isTrue(
    PcStorageMenu.restKey(prepared, resting, REVISIONS) ~= PcStorageMenu.restKey(prepared, dragged, REVISIONS),
    "starting a carry changes resting facts"
  )
  local otherBox = workspaceView({ activeBox = 1 })
  otherBox.boxSlots = workspaceView().boxSlots
  Assert.isTrue(
    PcStorageMenu.restKey(prepared, resting, REVISIONS) ~= PcStorageMenu.restKey(prepared, otherBox, REVISIONS),
    "the active box is a resting fact"
  )
  Assert.isTrue(
    PcStorageMenu.restKey(prepared, resting, REVISIONS)
      ~= PcStorageMenu.restKey(prepared, resting, { box = REVISIONS.box + 1, party = REVISIONS.party }),
    "a custody revision rekeys the resting plan"
  )
end

function T.sampled_paint_replaces_only_affected_layers_without_targets()
  local prepared = requirePrepared()
  Assert.notNil(PcStorageMenu.paintFrame, "sampled composition builds transient paint layers")
  Assert.notNil(PcStorageAnimation.restFrame, "the animator exposes the pure resting sample")
  -- The scroll runs from box 0's empty grid into box 1: the incoming
  -- view under test is box 1, so the animator sees the box change.
  local view = workspaceView({ activeBox = 1 })
  local rest = PcStorageAnimation.restFrame(view)
  Assert.isNil(PcStorageMenu.paintFrame(prepared, view, rest), "a resting sample needs no transient plan")
  -- A scroll sample owns the wallpaper pair and the whole box icon set:
  -- the incoming box's slot-0 mon must not leak at its resting anchor
  -- while its sampled cell is still the outgoing box's empty one.
  local outgoing = workspaceView({ activeBox = 0 })
  outgoing.boxSlots = {}
  for index = 1, 30 do
    outgoing.boxSlots[index] = false
  end
  local animator = PcStorageAnimation.new()
  animator:step(outgoing)
  local frame = animator:step(view)
  Assert.isTrue(frame.scrolling == true, "a scroll sample owns the complete box icon set")
  local transient = PcStorageMenu.paintFrame(prepared, view, frame)
  Assert.notNil(transient, "a scroll differs from the resting paint")
  Assert.isTrue(transient.replaced.wallpaper == true, "the wallpaper layer is replaced")
  Assert.isTrue(
    transient.replaced.boxIcons == true or transient.replaced.movingIcons == true,
    "the sampled box icons replace resting box paint"
  )
  Assert.equal(#MenuSurface.targets(transient.plan), 0, "transient paint never admits input")
  local boxRect = PcStorageGeometry.boxSlotRect(0)
  local bx, by = center(boxRect)
  local sampled = 0
  for _, layer in ipairs({ "boxIcons", "movingIcons" }) do
    if transient.replaced[layer] then
      sampled = sampled + opsNear(layerOps(transient.plan, layer), bx, by)
    end
  end
  Assert.equal(sampled, 0, "no resting occupant leaks into an empty sampled scroll cell")
end

function T.editor_overlay_keeps_the_workspace_plan_beneath_it()
  local prepared = requirePrepared()
  local plan = PcStorageMenu.planFor(
    prepared,
    workspaceView({ editor = { kind = "markings", mask = 0, selected = 0 } }),
    REVISIONS
  )
  Assert.notNil(plan, "the ordinary workspace still composes beneath an editor")
  Assert.isTrue(#layerOps(plan, "wallpaper") >= 1, "beneath the editor the workspace paint remains")
  -- The marking editor's own scope: six toggles and OK/Cancel are
  -- admitted touchable controls, and no workspace control under the
  -- editor grants activation.
  local touchable = {}
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.touchable == true then
      touchable[target.id] = target
    end
  end
  for bit = 0, 5 do
    local toggle = assert(touchable["editor:marking:" .. bit], "marking bit " .. bit .. " is an admitted control")
    Assert.deepEqual(toggle.hitRect, PcStorageGeometry.markingRect(bit))
    Assert.equal(toggle.action.kind, "markingChoice")
    Assert.equal(toggle.action.bit, bit)
  end
  Assert.equal(touchable["editor:marking:ok"].action.kind, "markingSubmit")
  Assert.equal(touchable["editor:marking:cancel"].action.kind, "markingCancel")
  Assert.isFalse(
    assert(MenuSurface.targetById(plan, "box:0:0")).touchable,
    "workspace slots grant no activation beneath the editor"
  )
  Assert.isFalse(
    assert(MenuSurface.targetById(plan, "party:0")).touchable,
    "party slots grant no activation beneath the editor"
  )
end

-- The tray pick-up dip is consumed by paint: the cursor custom node
-- carries the open-hand (grab) pose during the descent, and the carried
-- icon stays at its slot height while the hand descends around it.
function T.tray_pickup_dip_pose_and_carried_icon_are_consumed_by_paint()
  local prepared = requirePrepared()
  local tray = { mode = "box", trayBox = 0, page = 0, changeBox = false }
  local resting = workspaceView({
    cursor = { x = 24, y = 36, pose = "browse", layout = "tray", node = 0 },
    boxTray = tray,
  })
  local carried = workspaceView({
    cursor = { x = 24, y = 36, pose = "carry", layout = "tray", node = 0 },
    boxTray = tray,
    carry = { kind = "mon", holding = true, mon = { iconKey = "mon:bulbasaur" } },
  })
  local animator = PcStorageAnimation.new()
  animator:step(resting)
  local function cursorPoseAndCarriedY(frame)
    local transient = assert(PcStorageMenu.paintFrame(prepared, carried, frame), "the dip sample replaces paint")
    local pose, carriedY
    for _, op in ipairs(layerOps(transient.plan, "cursor")) do
      if op.name == "storageCursor" then
        pose = op.value and op.value.pose
      end
    end
    for _, op in ipairs(layerOps(transient.plan, "carried")) do
      local anchor = op.anchor or op.at
      if anchor ~= nil and op.name == "storageMonIcon" then
        carriedY = anchor.y + (op.value and op.value.dy or 0)
      end
    end
    return pose, carriedY
  end
  local firstPose, firstY = cursorPoseAndCarriedY(animator:step(carried))
  Assert.equal(firstPose, "grab", "the descent draws the open hand")
  local fourthPose, fourthY = nil, firstY
  for _ = 1, 3 do
    fourthPose, fourthY = cursorPoseAndCarriedY(animator:step(carried))
  end
  Assert.equal(fourthPose, "grab", "the fourth descent step still draws the open hand")
  Assert.equal(fourthY, firstY, "the carried icon holds its slot height during the descent")
end

function T.ordinary_cursor_pose_and_focus_movement_reuses_the_rest_plan_while_paint_follows()
  local prepared = requirePrepared()
  local base = workspaceView()
  local moved = workspaceView({
    cursor = { x = 72, y = 76, pose = "browse" },
    focus = { domain = "box", slot = 7 },
  })
  local baseKey = PcStorageMenu.restKey(prepared, base, REVISIONS)
  Assert.equal(
    baseKey,
    PcStorageMenu.restKey(prepared, moved, REVISIONS),
    "ordinary cursor and focus movement keeps the resting key"
  )
  local plan = assert(PcStorageMenu.planFor(prepared, base, REVISIONS), "the base view composes its resting plan")
  Assert.notNil(plan)
  Assert.isNil(
    PcStorageMenu.paintFrame(prepared, base, PcStorageAnimation.restFrame(base)),
    "a sample matching the last composed plan needs no transient replacement"
  )
  local transient = assert(
    PcStorageMenu.paintFrame(prepared, moved, PcStorageAnimation.restFrame(moved)),
    "cursor movement at the same resting key still supplies sampled cursor paint"
  )
  Assert.deepEqual(transient.replaced, { cursor = true }, "cursor movement replaces only the cursor layer")
  Assert.equal(#MenuSurface.targets(transient.plan), 0, "transient cursor paint admits no input")
  local cursorOps = layerOps(transient.plan, "cursor")
  Assert.equal(#cursorOps, 1, "one cursor sprite paints")
  Assert.deepEqual(cursorOps[1].anchor, { x = 72, y = 76 }, "the cursor paints at its current position")
  Assert.equal(cursorOps[1].value.pose, "browse", "the resting pose stands")
  Assert.isNil(
    PcStorageMenu.paintFrame(prepared, base, PcStorageAnimation.restFrame(base)),
    "returning to the plan's resting cursor reuses the resting paint"
  )

  local posed = workspaceView({ cursor = { x = 24, y = 52, pose = "menu" } })
  Assert.equal(baseKey, PcStorageMenu.restKey(prepared, posed, REVISIONS), "a cursor pose change keeps the resting key")
  local poseTransient = assert(
    PcStorageMenu.paintFrame(prepared, posed, PcStorageAnimation.restFrame(posed)),
    "a cursor pose change supplies sampled cursor paint"
  )
  Assert.deepEqual(poseTransient.replaced, { cursor = true }, "a pose-only change replaces only the cursor layer")
  local posedOps = layerOps(poseTransient.plan, "cursor")
  Assert.equal(posedOps[1].value.pose, "menu", "the cursor paints its current pose")
end

function T.focus_only_keys_sensitive_where_focus_changes_rest_paint()
  local prepared = requirePrepared()
  local first = workspaceView({ focus = { domain = "box", slot = 0 } })
  local second = workspaceView({ focus = { domain = "box", slot = 1 } })
  Assert.equal(
    PcStorageMenu.restKey(prepared, first, REVISIONS),
    PcStorageMenu.restKey(prepared, second, REVISIONS),
    "ordinary selection focus does not rebuild the resting workspace"
  )
  local menu = { actions = { "summary", "cancel" }, selected = 1, address = { kind = "box", slot = 0 } }
  local menuFirst = workspaceView({ focus = { domain = "box", slot = 0 }, menu = menu })
  local menuSecond = workspaceView({ focus = { domain = "box", slot = 1 }, menu = menu })
  Assert.isTrue(
    PcStorageMenu.restKey(prepared, menuFirst, REVISIONS) ~= PcStorageMenu.restKey(prepared, menuSecond, REVISIONS),
    "focus that outlines a selected icon inside an open menu rekeys"
  )
  local editor = { kind = "markings", mask = 0, selected = 0 }
  local markingFirst = workspaceView({ focus = { domain = "box", slot = 0 }, editor = editor })
  local markingSecond = workspaceView({ focus = { domain = "box", slot = 1 }, editor = editor })
  Assert.isTrue(
    PcStorageMenu.restKey(prepared, markingFirst, REVISIONS)
      ~= PcStorageMenu.restKey(prepared, markingSecond, REVISIONS),
    "focus that dims markings editor icons rekeys"
  )
  local function iconValue(plan, iconKey)
    for _, op in ipairs(layerOps(plan, "boxIcons")) do
      if type(op.value) == "table" and op.value.iconKey == iconKey then
        return op.value
      end
    end
  end
  local menuPlan = assert(PcStorageMenu.planFor(prepared, menuFirst, REVISIONS))
  Assert.isTrue(iconValue(menuPlan, "mon:bulbasaur").outlined, "the focused cell paints its menu outline")
  Assert.isFalse(iconValue(menuPlan, "mon:eevee").outlined, "other cells paint no menu outline")
  local markingPlan = assert(PcStorageMenu.planFor(prepared, markingFirst, REVISIONS))
  Assert.equal(iconValue(markingPlan, "mon:bulbasaur").alpha, 1, "the focused marking cell paints undimmed")
  Assert.equal(iconValue(markingPlan, "mon:eevee").alpha, 0.375, "other marking cells paint dimmed")
end

function T.tray_cursor_node_rekeys_and_swaps_the_wide_plate_control()
  local prepared = requirePrepared()
  local boxes = {}
  for column = 0, 5 do
    boxes[column + 1] =
      { box = column, name = "BOX " .. (column + 1), count = 0, wallpaperId = column, dots = {}, active = column == 0 }
  end
  local tray = { mode = "box", trayBox = 0, page = 0, changeBox = true, boxes = boxes }
  local function trayView(cursor)
    return workspaceView({ tray = "right", boxTray = tray, cursor = cursor })
  end
  local onOccupied = trayView({ x = 24, y = 40, pose = "browse", layout = "tray", node = 0 })
  local onOccupiedElsewhere = trayView({ x = 99, y = 80, pose = "menu", layout = "tray", node = 0 })
  local onThumbnail = trayView({ x = 43, y = 27, pose = "browse", layout = "tray", node = 37 })
  Assert.equal(
    PcStorageMenu.restKey(prepared, onOccupied, REVISIONS),
    PcStorageMenu.restKey(prepared, onOccupiedElsewhere, REVISIONS),
    "tray cursor coordinates and pose do not rekey while the plate stays on the same node"
  )
  Assert.isTrue(
    PcStorageMenu.restKey(prepared, onOccupied, REVISIONS) ~= PcStorageMenu.restKey(prepared, onThumbnail, REVISIONS),
    "a tray cursor node that changes the wide plate rekeys the resting plan"
  )
  local occupiedPlan = assert(PcStorageMenu.planFor(prepared, onOccupied, REVISIONS))
  local summaryHit = assert(MenuSurface.hitTest(occupiedPlan, 68, 180), "the occupied tray node admits its wide plate")
  Assert.deepEqual(
    summaryHit.action.event,
    { type = "action", action = "summary", subject = { kind = "box", box = 0, slot = 0 } }
  )
  local thumbnailPlan = assert(PcStorageMenu.planFor(prepared, onThumbnail, REVISIONS))
  local changeHit = assert(MenuSurface.hitTest(thumbnailPlan, 68, 180), "the thumbnail node admits its wide plate")
  Assert.deepEqual(changeHit.action.event, { type = "box_tray_change", box = 0 })
end

function T.reused_rest_plan_moves_carried_and_held_item_sprites_with_the_cursor()
  local prepared = requirePrepared()
  local carry = { kind = "mon", action = "move", holding = true, mon = { iconKey = "mon:bulbasaur" } }
  local base = workspaceView({ carry = carry, cursor = { x = 24, y = 52, pose = "carry" } })
  local moved = workspaceView({ carry = carry, cursor = { x = 72, y = 76, pose = "carry" } })
  Assert.equal(
    PcStorageMenu.restKey(prepared, base, REVISIONS),
    PcStorageMenu.restKey(prepared, moved, REVISIONS),
    "cursor movement while carrying keeps the resting key"
  )
  Assert.notNil(PcStorageMenu.planFor(prepared, base, REVISIONS))
  local carriedTransient = assert(PcStorageMenu.paintFrame(prepared, moved, PcStorageAnimation.restFrame(moved)))
  Assert.deepEqual(
    carriedTransient.replaced,
    { cursor = true, carried = true },
    "cursor movement carries only the cursor and carried layers"
  )
  local carriedOps = layerOps(carriedTransient.plan, "carried")
  Assert.equal(#carriedOps, 1, "one carried sprite paints")
  Assert.deepEqual(carriedOps[1].anchor, { x = 72, y = 76 }, "the carried sprite follows the moved hand")
  Assert.equal(carriedOps[1].value.dy, -12, "the resting carry drop stays at its source offset")

  local items = {
    kind = "items",
    action = "swapItems",
    holding = true,
    mon = { iconKey = "mon:eevee", heldItem = "POTION", itemIconKey = "potion" },
  }
  local itemBase = workspaceView({ mode = 3, carry = items, cursor = { x = 24, y = 52, pose = "carry" } })
  local itemMoved = workspaceView({ mode = 3, carry = items, cursor = { x = 72, y = 76, pose = "carry" } })
  Assert.equal(
    PcStorageMenu.restKey(prepared, itemBase, REVISIONS),
    PcStorageMenu.restKey(prepared, itemMoved, REVISIONS),
    "cursor movement while carrying an item keeps the resting key"
  )
  Assert.notNil(PcStorageMenu.planFor(prepared, itemBase, REVISIONS))
  local itemTransient = assert(PcStorageMenu.paintFrame(prepared, itemMoved, PcStorageAnimation.restFrame(itemMoved)))
  Assert.deepEqual(
    itemTransient.replaced,
    { cursor = true, heldItem = true },
    "cursor movement carries only the cursor and held-item layers"
  )
  local itemOps = layerOps(itemTransient.plan, "heldItem")
  Assert.equal(#itemOps, 1, "one held-item sprite paints")
  Assert.deepEqual(itemOps[1].anchor, { x = 72, y = 84 }, "the held item rides the moved hand offset")
end

return { tests = T }
