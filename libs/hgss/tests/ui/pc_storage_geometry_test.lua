-- Source geometry for the Storage custody drop resolver and release timing.

local Assert = require("tests.support.Assert")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")

local T = {}

function T.box_drop_slot_clamps_the_edge_columns_and_rejects_the_gutter()
  -- PCBox_GetTouchedBoxSlot uses the inclusive grid rect and clamps the outer
  -- columns instead of rejecting points in the one-pixel border.
  Assert.equal(PcStorageGeometry.boxDropSlot(8, 40), 0, "the left grid edge clamps to column zero")
  Assert.equal(PcStorageGeometry.boxDropSlot(11, 63), 0, "the dead gutter still names the first cell")
  Assert.equal(PcStorageGeometry.boxDropSlot(12, 40), 0, "the first cell starts at its source corner")
  Assert.equal(PcStorageGeometry.boxDropSlot(35, 63), 0, "the first cell ends at its source width")
  Assert.equal(PcStorageGeometry.boxDropSlot(36, 40), 1, "the next cell starts on the 24 px pitch")
  Assert.equal(PcStorageGeometry.boxDropSlot(156, 158), 29, "the last row's final pixel row is the last cell")
  -- PCBox_IsPointInRect is strict on the bottom edge (y < top + height).
  Assert.isNil(PcStorageGeometry.boxDropSlot(156, 159), "the bottom edge itself names no cell")
  Assert.isNil(PcStorageGeometry.boxDropSlot(7, 80), "a point left of the grid names no cell")
  Assert.isNil(PcStorageGeometry.boxDropSlot(80, 160), "a point below the grid names no cell")
end

function T.party_drop_rects_match_the_source_columns_and_rows()
  local first = PcStorageGeometry.partyDropRect(0, "left")
  Assert.deepEqual(first, { x = 26, y = 58, width = 32, height = 23 }, "the first left drop rect is 32x23")
  Assert.equal(PcStorageGeometry.partyDropSlot(26, 58, "left"), 0, "the rect is inclusive on its source corner")
  Assert.equal(PcStorageGeometry.partyDropSlot(57, 80, "left"), 0, "the rect covers its last row and column")
  Assert.isNil(PcStorageGeometry.partyDropSlot(58, 80, "left"), "the next column starts a new cell")
  local right = PcStorageGeometry.partyDropRect(5, "right")
  Assert.deepEqual(right, { x = 214, y = 130, width = 32, height = 23 }, "the second column keeps its source stagger")
  Assert.equal(PcStorageGeometry.partyDropSlot(230, 130, "right"), 5, "the last right cell resolves")
end

function T.tray_drop_columns_use_the_source_thumbnail_rects()
  Assert.deepEqual(
    PcStorageGeometry.trayDropRect(0, false),
    { x = 31, y = 15, width = 24, height = 23 },
    "the tray row starts at the source rect"
  )
  Assert.equal(PcStorageGeometry.trayDropColumn(31, 15, false), 0)
  Assert.equal(PcStorageGeometry.trayDropColumn(205, 30, false), 5, "columns step on the 34 px pitch")
  Assert.isNil(PcStorageGeometry.trayDropColumn(60, 30, false), "the 10 px gap between wells names nothing")
  Assert.deepEqual(
    PcStorageGeometry.trayDropRect(0, true),
    { x = 31, y = 71, width = 24, height = 23 },
    "the deposit selector keeps its lower row"
  )
end

function T.tray_summary_plate_covers_occupied_box_and_party_cells()
  -- PCBox_State_BoxTrayInput offers SUMMARY on any occupied input below 0x25.
  local function trayView(node)
    return {
      mode = 2,
      tray = "right",
      boxTray = { mode = "box", changeBox = false },
      cursor = { layout = "tray", node = node },
      boxSlots = { [1] = { species = "CHIKORITA" } },
      party = { { species = "CYNDAQUIL" } },
    }
  end
  local function hasSummary(view)
    for _, button in ipairs(PcStorageGeometry.bottomButtons(view)) do
      if button.style == "summary" then
        return true
      end
    end
    return false
  end
  Assert.isTrue(hasSummary(trayView(0)), "an occupied box cell offers SUMMARY")
  Assert.isTrue(hasSummary(trayView(30)), "an occupied party cell offers SUMMARY")
  Assert.isFalse(hasSummary(trayView(31)), "an empty party cell offers nothing")
  Assert.isFalse(hasSummary(trayView(1)), "an empty box cell offers nothing")
end

function T.party_panel_label_touch_uses_the_source_node_rect()
  local left = assert(PcStorageGeometry.partyPanelLabel({ mode = 2, tray = "left" }))
  Assert.deepEqual(left.hit, { x = 26, y = 162, width = 67, height = 27 }, "SWITCH answers the 67x27 node rect")
  local right = assert(PcStorageGeometry.partyPanelLabel({ mode = 2, tray = "right", boxTray = { mode = "box" } }))
  Assert.deepEqual(right.hit, { x = 178, y = 162, width = 67, height = 27 }, "EXIT answers the right node rect")
end

function T.release_timing_matches_the_source_affine_contract()
  Assert.equal(PcStorageGeometry.RELEASE_SHRINK_TICKS, 40, "the shrink runs forty fixed ticks")
  Assert.equal(PcStorageGeometry.RELEASE_GROW_TICKS, 20, "the grow-back runs twenty fixed ticks")
  Assert.equal(PcStorageGeometry.RELEASE_SHRINK_STEP, 0.025, "the shrink removes one fortieth per tick")
  Assert.equal(PcStorageGeometry.RELEASE_GROW_STEP, 0.05, "the grow adds one twentieth per tick")
end

-- Marking touch hitboxes are 15x15 strict rects in the source
-- (touchscreen.c), one pixel narrower than the 16x16 mark sprites.
function T.marking_hitboxes_are_fifteen_by_fifteen()
  local rect = PcStorageGeometry.markingRect(0)
  Assert.equal(rect.width, 15)
  Assert.equal(rect.height, 15)
end

return { tests = T }
