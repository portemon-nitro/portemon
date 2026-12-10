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

function T.move_browse_plan_admits_box_slots_with_drag_only_on_occupied_cells()
  local plan = assert(PcStorageMenu.planFor(view(), REVISIONS), "Move browse admits a slice plan")
  local targets = MenuSurface.targets(plan)
  Assert.equal(#targets, 30, "the slice carries the 30-cell box grid")
  local occupied = assert(MenuSurface.targetById(plan, "box:0"))
  Assert.equal(occupied.gesture, "drag", "an occupied cell is a drag source")
  Assert.equal(occupied.action.domain, "box")
  Assert.equal(occupied.action.occupied, true)
  local empty = assert(MenuSurface.targetById(plan, "box:1"))
  Assert.isNil(empty.gesture, "an empty cell is a focus/drop target, never a drag source")
  local hit = MenuSurface.hitTest(plan, 20, 50)
  Assert.notNil(hit)
  Assert.equal(hit.id, "box:0")
  local graph = MenuSurface.focusGraph(plan)
  Assert.notNil(graph["box:0"], "box cells join the focus graph in the move layout")
end

function T.party_panel_group_wins_overlap_and_owns_its_region()
  local plan = assert(PcStorageMenu.planFor(view({ tray = "left" }), REVISIONS))
  local party = assert(MenuSurface.targetById(plan, "party:0"))
  Assert.equal(party.gesture, "drag")
  local rect = assert(party.hitRect, "party press rects are the source grid hits")
  local hit = MenuSurface.hitTest(plan, rect.x + 2, rect.y + 2)
  Assert.notNil(hit)
  Assert.equal(hit.id, "party:0", "the inputAbove party group owns the overlap with the box grid")
  local box = assert(MenuSurface.targetById(plan, "box:0"))
  Assert.isFalse(box.touchable, "box press admission rests while the moveParty panel owns the grid")
end

function T.drop_geometry_stays_with_the_custody_owner_not_the_plan()
  local plan = assert(PcStorageMenu.planFor(view(), REVISIONS), "Move browse admits a slice plan")
  -- The clamped gutter belongs to PcStorageGeometry.boxDropSlot (the
  -- custody resolver), not to a second copy in the plan...
  Assert.equal(PcStorageGeometry.boxDropSlot(9, 50), 0, "the left gutter clamps into column zero")
  -- ...and press admission does not widen to the drop bounds.
  Assert.isNil(MenuSurface.hitTest(plan, 9, 50), "the press rect does not widen to the drop bounds")
  local edge = assert(MenuSurface.targetById(plan, "box:0"))
  Assert.isNil(edge.dropRect, "the slice plan carries no duplicate drop geometry")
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
  local plan = assert(PcStorageMenu.planFor(view({ tray = "left" }), REVISIONS))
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
  local box = assert(MenuSurface.targetById(plan, "box:0"))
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
  local closedPlan = assert(PcStorageMenu.planFor(view(), REVISIONS))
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
  local source = assert(MenuSurface.targetById(closedPlan, "box:0"))
  local rect = assert(source.hitRect)
  local began = interaction:pointerDown({ pointerId = "touch:1", x = rect.x + 2, y = rect.y + 2 })
  Assert.equal(began[1].type, "begin")
  Assert.equal(began[1].targetId, "box:0")
  -- Opening the tray with no revision change publishes a new plan
  -- (party targets admitted, box press resting): the interaction must
  -- retain THAT plan, and the held box drag stays valid by identity.
  local openPlan = assert(PcStorageMenu.planFor(view({ tray = "left" }), REVISIONS))
  interaction:publish(openPlan)
  Assert.equal(interaction:plan(), openPlan, "the interaction retains the latest admitted plan")
  local ended = interaction:pointerUp({ pointerId = "touch:1", x = 140, y = 100 })
  Assert.equal(#ended, 1)
  Assert.equal(ended[1].type, "end", "a panel-only change does not cancel the held drag")
  Assert.equal(ended[1].targetId, "box:0")
  Assert.notNil(ended[1].destination)
  Assert.equal(ended[1].destination.kind, "box")
end


function T.plan_is_nil_outside_the_slice()
  Assert.isNil(PcStorageMenu.planFor(view({ mode = 1 }), REVISIONS), "withdraw keeps its existing path")
  Assert.isNil(PcStorageMenu.planFor(view({ mode = 0 }), REVISIONS), "deposit keeps its existing path")
  Assert.isNil(
    PcStorageMenu.planFor(view({ editor = { kind = "wallpaper" } }), REVISIONS),
    "editors keep their existing path"
  )
end

return { tests = T }
