-- Single-pane battle composition over the shared battle controller. One
-- 256x192 logical surface carries the battlefield scene above a framed
-- dock: the question on the left with a two-by-two text command grid on
-- the right, a taller move dock with a type/PP panel and a Back cell, a
-- full-width target dock, or a full-width narration dock. The scene keeps
-- both combatant HUDs from the selected source artwork with their dynamic
-- name, level, condition and health regions at the plan bounds. Framed
-- boxes derive from their outer allocations through the real dialogue theme
-- insets; borders come from the shared application-frame renderer after
-- text draws; pointer regions are the same half-open cells the drawing
-- uses. Selection, timeline, messages and reply submission stay with the
-- existing screen controller: this module only resolves geometry, draws
-- the scene HUD and the dock, and maps pointer input to the shared
-- semantic controls.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local NamingScreenLayout = require("libs.hgss.src.ui.NamingScreenLayout")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local BattleBagPockets = require("game.hgss.src.battle.BattleBagPockets")
local BattleChildText = require("game.hgss.src.battle.BattleChildText")
local BattlePartyPages = require("game.hgss.src.battle.BattlePartyPages")
local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")
local BattleViewRoster = require("game.hgss.src.battle.BattleViewRoster")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class BattleCompactInterface
local BattleCompactInterface = {}

BattleCompactInterface.NATIVE = { id = "compact", width = 256, height = 192 }

local INPUT_KEY = "battle-compact"
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }
local CURSOR = "‣"

-- Fixed single-pane allocations; all rect intervals are half-open.
local SCENE = { x = 0, y = 0, width = 256, height = 136 }
local PROMPT_OUTER = { x = 0, y = 136, width = 112, height = 56 }
local COMMAND_OUTER = { x = 112, y = 136, width = 144, height = 56 }
local MOVE_DOCK = { x = 0, y = 120, width = 256, height = 72 }
local MOVE_LEFT_OUTER = { x = 0, y = 120, width = 192, height = 72 }
local MOVE_RIGHT_OUTER = { x = 192, y = 120, width = 64, height = 72 }
local TARGET_OUTER = { x = 0, y = 120, width = 256, height = 72 }
local NARRATION_OUTER = { x = 0, y = 136, width = 256, height = 56 }
local PROMPT_ORIGIN = { x = 12, y = 146 }
local PROMPT_MAX_WIDTH = 88
-- Adapted two-option dock: one framed window holds the staged question
-- over the two source answers, mirroring the paired lower screen's source
-- Yes/No cells while keeping the long replacement wording whole. It rises
-- above the narration dock like the move and target docks do, because a
-- two-line question and two answer rows do not fit the command strip.
local TWO_OPTION_OUTER = { x = 0, y = 96, width = 256, height = 96 }
local TWO_OPTION_QUESTION_LINES = 2
local TWO_OPTION_ROW_HEIGHT = 20
local COMMAND_IDS = { "fight", "bag", "pokemon", "run" }
local COMMAND_CELL_WIDTH = 64
local COMMAND_CELL_HEIGHT = 20
local MOVE_GRID_X = 8
local MOVE_GRID_TOP = 128
local MOVE_COLUMN_WIDTH = 88
local MOVE_ROW_HEIGHT = 28
local MOVE_LABEL_WIDTH = 79
local MOVE_BACK_RECT = { x = 200, y = 164, width = 48, height = 20 }
local MOVE_BACK_LABEL = { x = 204, y = 166 }
-- Each move cell stacks the name over a retail-sized 32x16 type icon row
-- (sTypeIconPositions) with the PP readout right of the icon.
local MOVE_NAME_DY = 2
local MOVE_ICON_DX = 8
local MOVE_ICON_DY = 11
local MOVE_ICON_WIDTH = 32
local MOVE_ICON_HEIGHT = 16
local MOVE_PP_DX = 44
local MOVE_PP_DY = 15
local MOVE_PP_WIDTH = 42
local TARGET_FIRST_Y = 130
local TARGET_ROW_HEIGHT = 16
local TARGET_ROW_X = 12
local TARGET_ROW_WIDTH = 232
local NARRATION_ORIGIN = { x = 12, y = 146 }
local NARRATION_WIDTH = 232
local CONTINUE_MARK = ">"
local CONTINUE_ORIGIN = { x = 232, y = 166 }
local HUD_ENEMY = { x = 4, y = 4 }
local HUD_PLAYER_RIGHT = 252
local HUD_PLAYER_TOP = 4
-- Fixed single-pane HUD boxes: the enemy bounds sit at the left/top
-- anchor, the player bounds sit at the upper-right. Rows follow the paired
-- name/level pitch with the paired 48-pixel health bar; the player box adds
-- an experience row.
local HUD_ENEMY_BOX = { width = 96, height = 36 }
local HUD_PLAYER_BOX = { width = 104, height = 36 }
local HUD_BAR_WIDTH = 48
local HUD_BAR_HEIGHT = 4
local HUD_ROW_HEIGHT = 12
local DOUBLES_HUD_CELLS = {
  enemy = { { x = 4, y = 0 }, { x = 132, y = 0 } },
  player = { { x = 4, y = 80 }, { x = 132, y = 80 } },
}
local DOUBLES_HUD_WIDTH = 120
local DOUBLES_HUD_HEIGHT = 40
local DOUBLES_BAR_X = 4
local DOUBLES_BAR_Y = 35
local DOUBLES_BAR_WIDTH = 48
local DOUBLES_NAME_WIDTH = 76
local DOUBLES_LEVEL_WIDTH = 32
local DOUBLES_CONDITION_WIDTH = 44
local DOUBLES_HEALTH_WIDTH = 59

---@param outer table<string, unknown> half-open outer allocation
---@return table<string, unknown> framed content box derived through the real theme insets
local function contentOf(outer)
  local insets = FieldDialogueTheme.applicationFrameInsets()
  return {
    x = outer.x + insets.left,
    y = outer.y + insets.top + 1,
    width = outer.width - insets.left - insets.right,
    height = outer.height - insets.top - insets.bottom - 2,
  }
end

---@param enabledCount integer admitted enabled target rows behind the dock
---@return table<string, unknown> plan-resolved target dock outer allocation
local function targetDockOuter(enabledCount)
  -- The two-row body is fixed: each extra enabled row extends the dock
  -- upward one 16px line, so Back stays on its established line and every
  -- legal target keeps its own hit row inside the 192-line surface.
  local extraRows = math.max(0, enabledCount - 2)
  return {
    x = TARGET_OUTER.x,
    y = TARGET_OUTER.y - extraRows * TARGET_ROW_HEIGHT,
    width = TARGET_OUTER.width,
    height = TARGET_OUTER.height + extraRows * TARGET_ROW_HEIGHT,
  }
end

---@param enabledCount integer admitted enabled target rows behind the dock
---@return integer plan-resolved first target row origin
local function targetFirstY(enabledCount)
  return TARGET_FIRST_Y - math.max(0, enabledCount - 2) * TARGET_ROW_HEIGHT
end

---@param rows table<integer, table<string, unknown>> target rows under layout
---@return table<integer, table<string, unknown>> positioned target rows with a Back row beneath
local function dockRows(rows)
  local firstY = targetFirstY(#rows)
  local out = {}
  for index, row in ipairs(rows) do
    out[#out + 1] = {
      id = row.id,
      name = row.name,
      level = row.level,
      gender = row.gender,
      iconKey = row.iconKey,
      iconFrameIndex = row.iconFrameIndex,
      position = row.position,
      combatant = row.combatant,
      side = row.side,
      sideType = row.sideType,
      tag = row.tag,
      x = TARGET_ROW_X,
      y = firstY + (index - 1) * TARGET_ROW_HEIGHT,
      width = TARGET_ROW_WIDTH,
      height = TARGET_ROW_HEIGHT,
    }
  end
  out[#out + 1] = {
    id = "cancel",
    x = TARGET_ROW_X,
    y = firstY + #rows * TARGET_ROW_HEIGHT,
    width = TARGET_ROW_WIDTH,
    height = TARGET_ROW_HEIGHT,
  }
  return out
end

-- Concise side/slot identity for same-label battlers: the side letter
-- with the ordinal of the candidate's native position within its side.
-- Ordinals count every admitted candidate on the side, never the
-- filtered row index, so a disabled neighbor never renumbers a survivor.
---@param candidates table<integer, table<string, unknown>> admitted candidates in snapshot order
---@param candidate table<string, unknown> enabled candidate under tagging
---@return string? stable side/slot tag, nil without side and position identity
local function slotTag(candidates, candidate)
  if type(candidate.side) ~= "number" or type(candidate.position) ~= "number" then
    return nil
  end
  local ordinal = 1
  for _, other in ipairs(candidates) do
    if
      type(other) == "table"
      and other ~= candidate
      and other.side == candidate.side
      and type(other.position) == "number"
      and other.position < candidate.position
    then
      ordinal = ordinal + 1
    end
  end
  return (candidate.side == 1 and "A" or "F") .. tostring(ordinal)
end

---@param view table<string, unknown> internal semantic snapshot under resolution
---@return table<integer, table<string, unknown>> admitted target rows with a Back row beneath
local function targetRows(view)
  -- The internal snapshot carries the admitted records as
  -- targetCandidates; the detached public view carries those same
  -- records as targets. The compact plan resolves from either published
  -- shape so a detached translation names the same controls the screen
  -- consumes, with the internal snapshot winning when both exist.
  local candidates = view.targetCandidates --[[@as table<integer, table<string, unknown>>?]]
  if type(candidates) ~= "table" then
    candidates = view.targets --[[@as table<integer, table<string, unknown>>?]]
  end
  if type(candidates) == "table" then
    -- Projected candidate order owns the rows: every enabled candidate
    -- resolves in exactly this order, never truncated to a fixed count.
    local rows = {}
    for _, candidate in ipairs(candidates) do
      if type(candidate) == "table" and candidate.enabled == true and type(candidate.id) == "string" then
        rows[#rows + 1] = {
          id = candidate.id,
          name = candidate.name,
          level = candidate.level,
          gender = candidate.gender,
          iconKey = candidate.iconKey,
          iconFrameIndex = candidate.iconFrameIndex,
          position = candidate.position,
          combatant = candidate.combatant,
          side = candidate.side,
          sideType = candidate.sideType,
          tag = slotTag(candidates, candidate),
        }
      end
    end
    return dockRows(rows)
  end
  -- Without admitted candidates the dock offers only Back: rows never
  -- infer targets from the party layout.
  return dockRows({})
end

---@param mode string controller mode under resolution
---@param view table<string, unknown>? active screen view under resolution
---@return string layout scope behind the current mode
local function scopeFor(mode, view)
  if mode == "moves" then
    return "moves"
  elseif mode == "target" then
    return "target"
  elseif mode == "narration" then
    return "narration"
  elseif mode == "shift" or mode == "use-next" or mode == "confirm" then
    -- The held Shift offer, the wild replacement offer, and the learn
    -- asking questions answer through the source two-option identities
    -- instead of the command menu, with the compact dock adapting those
    -- cells to one surface.
    return "two-option"
  elseif mode == "outcome" and type(view) == "table" and view.completionQuestion == true then
    return "two-option"
  end
  return "command"
end

-- Layout family follows occupied native slots, never transient
-- visibility: a double battle keeps its four cells while a neighbor
-- hides mid-transition. Single battles never reach doubles occupancy,
-- so their legacy geometry stays untouched.
---@param view table<string, unknown> internal semantic snapshot under resolution
---@param players table<integer, table<string, unknown>> live allies in slot order
---@param enemies table<integer, table<string, unknown>> live foes in slot order
---@return boolean true while the battle occupies doubles slots
local function doublesFormat(view, players, enemies)
  if #BattleViewRoster.claimedPositions(view, true) >= 2 or #BattleViewRoster.claimedPositions(view, false) >= 2 then
    return true
  end
  if #players == 2 and #enemies == 2 then
    for _, battler in ipairs({ players[1], players[2], enemies[1], enemies[2] }) do
      if type(battler.position) ~= "number" then
        return false
      end
    end
    return true
  end
  return false
end

-- Adapted compact doubles geometry: a modern one-screen arrangement
-- inside the 256x136 scene, explicitly NOT a copy of DS positions.
-- Foe boxes share the top row, ally boxes the bottom row above the
-- dock; every box stays inside the scene and pairwise disjoint while
-- the lower dock keeps its full interactive bounds. Sprite anchors sit
-- in the free middle band in deterministic slot order.

---@param hp unknown health value under bounding
---@param maxHp unknown health ceiling under bounding
---@return number fraction clamped to valid pixel bounds
local function hudFraction(hp, maxHp)
  if type(maxHp) ~= "number" or maxHp <= 0 or type(hp) ~= "number" then
    return 0
  end
  local fraction = hp / maxHp
  if fraction < 0 then
    return 0
  end
  if fraction > 1 then
    return 1
  end
  return fraction
end

---@param battler table<string, unknown>? combatant facts under resolution
---@param fallback string name wording when the snapshot carries none
---@return string resolved display name
local function hudName(battler, fallback)
  if battler ~= nil and type(battler.name) == "string" and battler.name ~= "" then
    return battler.name --[[@as string]]
  end
  return fallback
end

---@param battler table<string, unknown>? combatant facts under resolution
---@return string level wording, empty when the snapshot carries no level
local function hudLevel(battler)
  if battler ~= nil and type(battler.level) == "number" then
    return "Lv" .. tostring(battler.level)
  end
  return ""
end

---@param battler table<string, unknown>? combatant facts under resolution
---@return string condition wording, empty when healthy
local function hudCondition(battler)
  if battler ~= nil and type(battler.condition) == "string" and battler.condition ~= "" then
    return battler.condition --[[@as string]]
  end
  return ""
end

---@param battler table<string, unknown>? combatant facts under resolution
---@return string numeric health wording, empty without both facts
local function hudHealth(battler)
  if battler ~= nil and type(battler.hp) == "number" and type(battler.maxHp) == "number" then
    return tostring(battler.hp) .. "/" .. tostring(battler.maxHp)
  end
  return ""
end

---@param battler table<string, unknown>? combatant facts under resolution
---@return string gender mark wording, empty without a binary gender fact
local function hudGender(battler)
  if battler ~= nil and battler.gender == "male" then
    return "\226\153\130"
  elseif battler ~= nil and battler.gender == "female" then
    return "\226\153\128"
  end
  return ""
end

---@param battler table<string, unknown>? combatant facts under resolution
---@return string caught mark wording, empty without the caught fact
local function hudCaught(battler)
  if battler ~= nil and battler.caught == true then
    return "\226\151\143"
  end
  return ""
end

-- One side HUD box with its dynamic regions and health bar: the bounds
-- anchor the complete box while every region carries the resolved
-- snapshot wording for the draw clip. The name row reserves two mark
-- cells for the gender and caught facts; the player box keeps an
-- experience row that carries no numeric wording because experience is
-- bar work, never printed totals.
---@param battler table<string, unknown>? combatant facts under resolution
---@param fallback string name wording when the snapshot carries none
---@param origin table<string, number> bounds left/top under resolution
---@param size table<string, number> bounds width/height under resolution
---@param withExp boolean true for the player experience row
---@return table<string, unknown> anchored HUD box content
local function hudBox(battler, fallback, origin, size, withExp)
  local hp = (battler ~= nil and type(battler.hp) == "number" and battler.hp or 0) --[[@as number]]
  local maxHp = (battler ~= nil and type(battler.maxHp) == "number" and battler.maxHp or 0) --[[@as number]]
  local fraction = hudFraction(hp, maxHp)
  local levelWidth = size.width
  local markWidth = 14
  local rowHeight = withExp and 7 or HUD_ROW_HEIGHT
  local regions = {
    {
      id = "name",
      x = origin.x,
      y = origin.y,
      width = size.width - 2 * markWidth,
      height = rowHeight,
      text = hudName(battler, fallback),
    },
    {
      id = "gender",
      x = origin.x + size.width - 2 * markWidth,
      y = origin.y,
      width = markWidth,
      height = rowHeight,
      text = hudGender(battler),
    },
    {
      id = "caught",
      x = origin.x + size.width - markWidth,
      y = origin.y,
      width = markWidth,
      height = rowHeight,
      text = hudCaught(battler),
    },
    {
      id = "level",
      x = origin.x,
      y = origin.y + rowHeight,
      width = levelWidth,
      height = rowHeight,
      text = hudLevel(battler),
    },
    {
      id = "condition",
      x = origin.x + levelWidth,
      y = origin.y + rowHeight,
      width = size.width - levelWidth,
      height = rowHeight,
      text = hudCondition(battler),
    },
  }
  regions[#regions + 1] = {
    id = "hp",
    x = origin.x + HUD_BAR_WIDTH + 4,
    y = origin.y + 2 * rowHeight,
    width = size.width - HUD_BAR_WIDTH - 4,
    height = rowHeight,
    text = withExp and hudHealth(battler) or "",
  }
  if withExp then
    regions[#regions + 1] = {
      id = "exp",
      x = origin.x,
      y = origin.y + 3 * rowHeight,
      width = size.width,
      height = rowHeight,
      text = "",
    }
  end
  return {
    x = origin.x,
    y = origin.y,
    width = size.width,
    height = size.height,
    regions = regions,
    bar = {
      x = origin.x,
      y = origin.y + 2 * rowHeight,
      width = HUD_BAR_WIDTH * fraction,
      height = HUD_BAR_HEIGHT,
      fraction = fraction,
    },
  }
end

---@param battler table<string, unknown>? current owner of one compact doubles slot
---@param fallback string fallback wording when the slot is temporarily ownerless
---@param origin table<string, number> authored panel origin
---@param position integer opaque source slot identity
---@param side integer side identity for an ownerless transition slot
---@return table<string, unknown> compact doubles panel geometry and its own semantic fields
local function compactDoublesHudBox(battler, fallback, origin, position, side)
  local hp = battler ~= nil and battler.hp or 0
  local maxHp = battler ~= nil and battler.maxHp or 0
  local fraction = hudFraction(hp, maxHp)
  return {
    x = origin.x,
    y = origin.y,
    width = DOUBLES_HUD_WIDTH,
    height = DOUBLES_HUD_HEIGHT,
    position = position,
    side = battler ~= nil and battler.side or side,
    regions = {
      {
        id = "name",
        x = origin.x + 4,
        y = origin.y + 1,
        width = DOUBLES_NAME_WIDTH,
        height = 16,
        text = hudName(battler, fallback),
      },
      {
        id = "level",
        x = origin.x + 84,
        y = origin.y + 1,
        width = DOUBLES_LEVEL_WIDTH,
        height = 16,
        text = hudLevel(battler),
      },
      {
        id = "condition",
        x = origin.x + 4,
        y = origin.y + 17,
        width = DOUBLES_CONDITION_WIDTH,
        height = 16,
        text = hudCondition(battler),
      },
      {
        id = "hp",
        x = origin.x + 57,
        y = origin.y + 17,
        width = DOUBLES_HEALTH_WIDTH,
        height = 16,
        text = battler ~= nil and battler.side == 2 and "" or hudHealth(battler),
      },
    },
    bar = {
      x = origin.x + DOUBLES_BAR_X,
      y = origin.y + DOUBLES_BAR_Y,
      width = DOUBLES_BAR_WIDTH * fraction,
      height = HUD_BAR_HEIGHT,
      fraction = fraction,
    },
  }
end

-- Canonical child plan content with the same row numbers the modal
-- paint uses: six rows, a footer Back, and bag page stepping. Draw
-- and input mapping consume these same rects. Battle bag rows paint
-- inside their retail hitboxes so compact paint and taps agree with
-- the decomp geometry exactly like the paired case.
---@param child table<string, unknown> detached child view under resolution
---@return table<string, unknown> canonical child plan content
local function childContent(child)
  local rows = {}
  local source = child.rows --[[@as table<integer, table<string, unknown>>?]]
  local bagRegions = nil
  if child.kind == "bag" and child.empty ~= true then
    bagRegions = {}
    for _, region in
      ipairs(BattleBagPockets.hitRegions(type(child.bagPage) == "string" and child.bagPage or "item_list"))
    do
      bagRegions[region.id] = region
    end
  end
  if type(source) == "table" then
    for index, row in ipairs(source) do
      if index <= 6 then
        local box = row --[[@as table<string, unknown>]]
        local rect = bagRegions ~= nil and type(box.id) == "string" and bagRegions[box.id] or nil
        rows[#rows + 1] = {
          id = box.id,
          x = rect ~= nil and rect.x or 8,
          y = rect ~= nil and rect.y or (32 + (index - 1) * 20),
          width = rect ~= nil and rect.w or 240,
          height = rect ~= nil and rect.h or 20,
          label = box.label,
          sub = box.sub,
          detail = box.detail,
          enabled = box.enabled,
          empty = box.empty,
        }
      end
    end
  end
  local backRect = { x = 8, y = 152, width = 80, height = 40 }
  -- Wrapper pages carry their transcribed hitbox regions for taps;
  -- the roster paints through the native renderer alone.
  local partyPage = type(child.partyPage) == "string" and child.partyPage or nil
  local pageRegions = nil
  if type(child.pageRegions) == "table" then
    pageRegions = child.pageRegions
  end
  -- Party and target titles stay blank without staged wording: the
  -- native roster and the retail wrapper pages carry their own chrome
  -- instead of an invented modal title.
  local title = BattleChildText.title(child)
  if child.kind == "party" or child.kind == "target" then
    if type(child.sourceTitle) ~= "string" then
      title = ""
    end
  end
  return {
    kind = child.kind,
    focusId = child.focusId,
    title = title,
    rows = rows,
    partyPage = partyPage,
    pageRegions = pageRegions,
    bagPage = type(child.bagPage) == "string" and child.bagPage or nil,
    -- The native roster and the transcribed wrapper regions own their
    -- cancel paths; the generic modal Back stays with bag/move.
    hasBack = child.kind ~= "party" and child.kind ~= "target" and child.kind ~= "learn" and child.cancellable == true,
    hasPocketNav = false,
    back = backRect,
    pocketPrev = { x = 96, y = 152, width = 76, height = 40 },
    pocketNext = { x = 176, y = 152, width = 72, height = 40 },
  }
end

---@param players table<integer, table<string, unknown>> live allies in slot order
---@param enemies table<integer, table<string, unknown>> live foes in slot order
---@return table<integer, table<string, unknown>> live battlers keyed by their native position
local function livePositions(players, enemies)
  local live = {} ---@type table<integer, table<string, unknown>>
  for _, side in ipairs({ players, enemies }) do
    for _, battler in ipairs(side) do
      if type(battler.position) == "number" then
        live[
          battler.position --[[@as integer]]
        ] = battler
      end
    end
  end
  return live
end

---@param view table<string, unknown> internal semantic snapshot under resolution
---@param players table<integer, table<string, unknown>> live allies in slot order under resolution
---@param enemies table<integer, table<string, unknown>> live foes in slot order under resolution
---@return table<string, unknown> position-keyed HUD boxes in deterministic slot order
local function doublesHud(view, players, enemies)
  -- Cells follow the canonical claimed order, keyed by the opaque
  -- native position of each row. A hidden transition slot keeps its
  -- cell with no live owner: paint skips ownerless boxes while the
  -- survivors stay on their rows. Draw and hit regions consume these
  -- same bounds.
  local live = livePositions(players, enemies)
  -- Side identity behind an ownerless transition cell comes from the
  -- side's live records; every doubles view fields one, so the plan
  -- keeps the owner's side without guessing it.
  local function sideOf(list, playerSide)
    for _, battler in ipairs(list) do
      if type(battler.side) == "number" then
        return battler.side --[[@as integer]]
      end
    end
    if type(view.battlers) == "table" then
      for _, battler in ipairs(view.battlers) do
        if type(battler) == "table" and (battler.side == 1) == playerSide and type(battler.side) == "number" then
          return battler.side --[[@as integer]]
        end
      end
    end
    return playerSide and 1 or 2
  end
  local foeSide = sideOf(enemies, false)
  local allySide = sideOf(players, true)
  local boxes = {} ---@type table<integer, table<string, unknown>>
  local function add(order, cells, fallback, side)
    for index, position in ipairs(order) do
      local cell = cells[index]
      assert(cell ~= nil, "the compact doubles cells cover every claimed slot")
      local owner = live[position]
      boxes[#boxes + 1] = compactDoublesHudBox(owner, fallback, cell, position, side)
    end
  end
  add(BattleViewRoster.claimedPositions(view, false), DOUBLES_HUD_CELLS.enemy, "FOE", foeSide)
  add(BattleViewRoster.claimedPositions(view, true), DOUBLES_HUD_CELLS.player, "LEAD", allySide)
  table.sort(boxes, function(a, b)
    if a.y ~= b.y then
      return a.y < b.y
    end
    return a.x < b.x
  end)
  return { boxes = boxes }
end
-- One shared battlefield transform behind every world picture,
-- particle, background and managed sprite: the native lattice fits
-- uniformly inside the scene rectangle, centered on both axes.
---@param scene table<string, unknown> fixed half-open scene rectangle
---@return table<string, unknown> shared world fit behind the compact present
local function worldTransformFor(scene)
  local scale = math.min(scene.width / 256, scene.height / 192)
  return {
    scale = scale,
    offsetX = scene.x + (scene.width - 256 * scale) / 2,
    offsetY = scene.y + (scene.height - 192 * scale) / 2,
  }
end

---@param rect table<string, unknown> fixed half-open rect
---@return table<string, unknown> caller-owned copy of the rect
local function copyRect(rect)
  return { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
end

---@param memo table<string, unknown> one HUD box memo slot
---@param battler table<string, unknown>? combatant facts under resolution
---@param battleKind unknown launch kind behind the box
---@return boolean true when the slot's box was resolved from identical facts
local function hudMemoCurrent(memo, battler, battleKind)
  if memo.box == nil or memo.battleKind ~= battleKind or memo.present ~= (battler ~= nil) then
    return false
  end
  if battler == nil then
    return true
  end
  return memo.name == battler.name
    and memo.gender == battler.gender
    and memo.caught == battler.caught
    and memo.level == battler.level
    and memo.condition == battler.condition
    and memo.hp == battler.hp
    and memo.maxHp == battler.maxHp
end

---@param memo table<string, unknown> one HUD box memo slot
---@param battler table<string, unknown>? combatant facts behind the box
---@param battleKind unknown launch kind behind the box
---@param box table<string, unknown> resolved box
local function hudMemoStore(memo, battler, battleKind, box)
  memo.box, memo.battleKind, memo.present = box, battleKind, battler ~= nil
  if battler ~= nil then
    memo.name, memo.gender, memo.caught = battler.name, battler.gender, battler.caught
    memo.level, memo.condition, memo.hp, memo.maxHp = battler.level, battler.condition, battler.hp, battler.maxHp
  end
end

-- Resolved singles HUD boxes are pure in the displayed facts they print,
-- so plans share the previous read-only boxes while those facts hold.
local enemyHudMemo, playerHudMemo, singlesHudMemo = {}, {}, {}
local NO_HUD_REGIONS = {}

-- The legacy single-side HUD boxes: the foe box at the left/top anchor
-- and the player box at the upper-right with its experience row.
---@param view table<string, unknown> internal semantic snapshot under resolution
---@return table<string, unknown> side-keyed shared read-only HUD boxes
local function singlesHud(view)
  local player, enemy = BattleViewRoster.firstPerSide(view)
  local battleKind = view.battleKind
  local foe = enemyHudMemo.box
  if not hudMemoCurrent(enemyHudMemo, enemy, battleKind) then
    foe = hudBox(enemy, "FOE", { x = HUD_ENEMY.x, y = HUD_ENEMY.y }, HUD_ENEMY_BOX, false)
    hudMemoStore(enemyHudMemo, enemy, battleKind, foe)
  end
  local ally = playerHudMemo.box
  if not hudMemoCurrent(playerHudMemo, player, battleKind) then
    ally =
      hudBox(player, "LEAD", { x = HUD_PLAYER_RIGHT - HUD_PLAYER_BOX.width, y = HUD_PLAYER_TOP }, HUD_PLAYER_BOX, true)
    if battleKind == "safari" then
      -- The safari box carries the ball-counter windows only: the
      -- ordinary name, level, condition, and health regions never
      -- print over the source bar.
      ally.regions = NO_HUD_REGIONS
    end
    ally.rightEdge = HUD_PLAYER_RIGHT
    ally.bottomEdge = HUD_PLAYER_TOP + HUD_PLAYER_BOX.height
    hudMemoStore(playerHudMemo, player, battleKind, ally)
  end
  local hud = singlesHudMemo.hud
  if hud == nil or hud.enemy ~= foe or hud.player ~= ally then
    hud = { enemy = foe, player = ally }
    singlesHudMemo.hud = hud
  end
  return hud
end

-- The mode-independent compact geometry: every field derives from fixed
-- layout constants, so all plans share one read-only resolution.
local staticContent = nil

---@return table<string, unknown> shared read-only static compact geometry
local function compactStaticContent()
  if staticContent ~= nil then
    return staticContent
  end
  local commandsContent = contentOf(COMMAND_OUTER)
  local cells = {}
  local cursors = {}
  for index, id in ipairs(COMMAND_IDS) do
    local column = (index - 1) % 2
    local row = math.floor((index - 1) / 2)
    local x = commandsContent.x + column * COMMAND_CELL_WIDTH
    local y = commandsContent.y + row * COMMAND_CELL_HEIGHT
    cells[#cells + 1] = { id = id, x = x, y = y, width = COMMAND_CELL_WIDTH, height = COMMAND_CELL_HEIGHT }
    cursors[#cursors + 1] = { x = x, y = y + 2 }
  end
  local moveLabels = {}
  local moveSlots = {}
  for index = 1, 4 do
    local column = (index - 1) % 2
    local row = math.floor((index - 1) / 2)
    local cellX = MOVE_GRID_X + column * MOVE_COLUMN_WIDTH
    local cellY = MOVE_GRID_TOP + row * MOVE_ROW_HEIGHT
    moveSlots[#moveSlots + 1] = {
      icon = { x = cellX + MOVE_ICON_DX, y = cellY + MOVE_ICON_DY, width = MOVE_ICON_WIDTH, height = MOVE_ICON_HEIGHT },
      pp = { x = cellX + MOVE_PP_DX, y = cellY + MOVE_PP_DY, width = MOVE_PP_WIDTH },
    }
    moveLabels[#moveLabels + 1] = { x = cellX + 8, y = cellY + MOVE_NAME_DY, width = MOVE_LABEL_WIDTH, height = 16 }
  end
  local twoOptionContent = contentOf(TWO_OPTION_OUTER)
  local questionHeight = TWO_OPTION_QUESTION_LINES * 16
  local twoOptionRows = {}
  for index, id in ipairs({ "confirm", "back" }) do
    twoOptionRows[index] = {
      id = id,
      x = TWO_OPTION_OUTER.x,
      y = twoOptionContent.y + questionHeight + (index - 1) * TWO_OPTION_ROW_HEIGHT,
      width = TWO_OPTION_OUTER.width,
      height = TWO_OPTION_ROW_HEIGHT,
    }
  end
  staticContent = {
    commandDock = { x = 0, y = 136, width = 256, height = 56 },
    scene = copyRect(SCENE),
    prompt = {
      outer = copyRect(PROMPT_OUTER),
      content = contentOf(PROMPT_OUTER),
    },
    promptOrigin = { x = PROMPT_ORIGIN.x, y = PROMPT_ORIGIN.y },
    commands = {
      outer = copyRect(COMMAND_OUTER),
      content = commandsContent,
      cells = cells,
      cursors = cursors,
    },
    twoOption = {
      outer = copyRect(TWO_OPTION_OUTER),
      content = twoOptionContent,
      rows = twoOptionRows,
    },
    movePanels = { left = contentOf(MOVE_LEFT_OUTER), right = contentOf(MOVE_RIGHT_OUTER) },
    moveGrid = { x = MOVE_GRID_X, columnWidth = MOVE_COLUMN_WIDTH, rowHeight = MOVE_ROW_HEIGHT },
    moveBack = {
      rect = copyRect(MOVE_BACK_RECT),
      label = { x = MOVE_BACK_LABEL.x, y = MOVE_BACK_LABEL.y },
    },
    moveSlots = moveSlots,
    moveLabels = moveLabels,
    targetBox = contentOf(TARGET_OUTER),
    narration = {
      content = contentOf(NARRATION_OUTER),
      origin = { x = NARRATION_ORIGIN.x, y = NARRATION_ORIGIN.y },
      width = NARRATION_WIDTH,
    },
    worldTransform = worldTransformFor(SCENE),
  }
  return staticContent
end

-- Target rows are pure in the published candidate facts, so a plan over
-- equal facts shares the previous read-only rows. Facts compare by
-- value: producers may rewrite their candidate records in place.
local targetRowsMemo = { rows = nil }

---@param view table<string, unknown> internal semantic snapshot under resolution
---@return table<integer, table<string, unknown>> shared read-only target rows
local function memoTargetRows(view)
  local rows = targetRowsMemo.rows
  if rows ~= nil then
    local candidates = view.targetCandidates
    if type(candidates) ~= "table" then
      candidates = view.targets
    end
    local matched = 0
    local same = true
    if type(candidates) == "table" then
      for _, candidate in ipairs(candidates) do
        if type(candidate) == "table" and candidate.enabled == true and type(candidate.id) == "string" then
          matched = matched + 1
          local row = rows[matched]
          if
            row == nil
            or row.id ~= candidate.id
            or row.name ~= candidate.name
            or row.level ~= candidate.level
            or row.gender ~= candidate.gender
            or row.iconKey ~= candidate.iconKey
            or row.iconFrameIndex ~= candidate.iconFrameIndex
            or row.position ~= candidate.position
            or row.combatant ~= candidate.combatant
            or row.side ~= candidate.side
            or row.sideType ~= candidate.sideType
            or row.tag ~= slotTag(candidates, candidate)
          then
            same = false
            break
          end
        end
      end
    end
    if same and matched == #rows - 1 then
      return rows
    end
  end
  rows = targetRows(view)
  targetRowsMemo.rows = rows
  return rows
end

-- The previous plan content and the inputs behind it: a plan whose every
-- resolved part is unchanged shares the previous read-only content.
local contentMemo = {}

---@param view table<string, unknown> internal semantic snapshot under resolution
---@return table<string, unknown> canonical compact plan content, shared and read-only
function BattleCompactInterface.contentFor(view)
  local mode = view.mode
  local static = compactStaticContent()
  -- The target plan resolves once: draw, hit mapping, and the dock
  -- frame all consume these same rows, never a recalculated subset.
  local planRows = memoTargetRows(view)
  local dock = NARRATION_OUTER
  local targetBox = static.targetBox
  if mode == "moves" then
    dock = MOVE_DOCK
  elseif mode == "target" then
    local enabledCount = #planRows - 1
    if contentMemo.targetDockCount ~= enabledCount then
      local outer = targetDockOuter(enabledCount)
      contentMemo.targetDockCount, contentMemo.targetDock, contentMemo.targetDockBox =
        enabledCount, outer, contentOf(outer)
    end
    dock = contentMemo.targetDock
    targetBox = contentMemo.targetDockBox
  elseif mode == "command" then
    dock = static.commandDock
  end
  local childPlan = nil
  if mode == "child" and type(view.childView) == "table" then
    childPlan = childContent(view.childView --[[@as table<string, unknown>]])
  end
  local twoOptionDock = nil
  if
    mode == "shift"
    or mode == "use-next"
    or mode == "confirm"
    or (mode == "outcome" and type(view) == "table" and view.completionQuestion == true)
  then
    twoOptionDock = static.twoOption
  end
  -- Doubles take the position-keyed layout whenever some side claims
  -- doubles slots, even while a neighbor hides mid-transition; hidden
  -- slots keep their cells with no live owner. Every other occupancy
  -- keeps the legacy single-side geometry untouched.
  local players, enemies = BattleViewRoster.liveSides(view)
  local doubles = doublesFormat(view, players, enemies)
  local hud = doubles and doublesHud(view, players, enemies) or singlesHud(view)
  local layout = scopeFor(type(mode) == "string" and mode or "command", view)
  local content = contentMemo.content
  if
    content ~= nil
    and content.layout == layout
    and content.dock == dock
    and content.twoOption == twoOptionDock
    and content.child == childPlan
    and content.targetBox == targetBox
    and content.targetRows == planRows
    and content.hud == hud
  then
    return content
  end
  content = {
    kind = "battle",
    layout = layout,
    compact = true,
    scene = static.scene,
    dock = dock,
    prompt = static.prompt,
    promptOrigin = static.promptOrigin,
    commands = static.commands,
    twoOption = twoOptionDock,
    movePanels = static.movePanels,
    moveGrid = static.moveGrid,
    moveBack = static.moveBack,
    moveSlots = static.moveSlots,
    moveLabels = static.moveLabels,
    child = childPlan,
    targetBox = targetBox,
    targetRows = planRows,
    narration = static.narration,
    hud = hud,
    worldTransform = static.worldTransform,
  }
  contentMemo.content = content
  return content
end

---@param regions table<integer, table<string, unknown>> half-open logical hit regions
---@param x number logical horizontal position under test
---@param y number logical vertical position under test
---@return table<string, unknown>? hit region, nil outside every region
local function hitRegion(regions, x, y)
  for _, region in ipairs(regions) do
    if x >= region.x and x < region.x + region.width and y >= region.y and y < region.y + region.height then
      return region
    end
  end
  return nil
end

-- Child hit regions from the same canonical rows the modal paints,
-- plus the footer Back; battle bag pages resolve through the shared
-- retail hitbox order so compact taps agree with the decomp geometry
-- exactly like the paired case.
---@param child table<string, unknown>? canonical child plan content under mapping
---@return table<integer, table<string, unknown>>? active hit regions with their scopes
local function childRegions(child)
  if type(child) ~= "table" then
    return nil
  end
  if child.kind == "bag" and type(child.bagPage) == "string" then
    local regions = {}
    for _, region in ipairs(BattleBagPockets.hitRegions(child.bagPage)) do
      regions[#regions + 1] = {
        id = region.id,
        x = region.x,
        y = region.y,
        width = region.w,
        height = region.h,
        scope = "child",
      }
    end
    return regions
  end
  -- Wrapper pages resolve through their transcribed hitbox regions
  -- with the shared cancel rect; the roster paints through the native
  -- renderer alone, so without it taps name nothing.
  local page = type(child.partyPage) == "string" and child.partyPage or nil
  if
    page == "mon_menu"
    or page == "summary"
    or page == "moves"
    or page == "move_detail"
    or page == "learn_move"
    or page == "forget_move"
  then
    local regions = {}
    if type(child.pageRegions) == "table" then
      for _, region in ipairs(child.pageRegions) do
        if type(region) == "table" and type(region.id) == "string" then
          regions[#regions + 1] = {
            id = region.id,
            x = region.x,
            y = region.y,
            width = region.w,
            height = region.h,
            scope = "child",
          }
        end
      end
      return regions
    end
    return nil
  end
  if child.kind == "party" or child.kind == "target" then
    return nil
  end
  local regions = {}
  local function add(id, rect)
    regions[#regions + 1] =
      { id = id, x = rect.x, y = rect.y, width = rect.width, height = rect.height, scope = "child" }
  end
  local rows = child.rows --[[@as table<integer, table<string, unknown>>?]]
  if type(rows) == "table" then
    for _, row in ipairs(rows) do
      local box = row --[[@as table<string, unknown>]]
      if box.empty ~= true and type(box.id) == "string" then
        add(box.id, box)
      end
    end
  end
  if child.hasBack == true then
    add("back", child.back)
  end
  if child.hasPocketNav == true then
    add("pocket_prev", child.pocketPrev)
    add("pocket_next", child.pocketNext)
  end
  return regions
end

---@param view table<string, unknown>? internal semantic snapshot under mapping
---@return boolean true while narration owns input
local function hasDialogue(view)
  if type(view) ~= "table" then
    return false
  end
  if type(view.levelUpStats) == "table" then
    return true
  end
  return type(view.message) == "string" and view.message ~= ""
end

---@param content table<string, unknown> canonical compact plan content
---@param mode string controller mode under mapping
---@param view table<string, unknown> internal semantic snapshot carrying the mode scope
---@return table<integer, table<string, unknown>>? active hit regions with their scopes
local function regionsFor(content, mode, view)
  if mode == "child" then
    return childRegions(content.child --[[@as table<string, unknown>?]])
  end
  if mode == "outcome" and type(view) == "table" and view.completionQuestion == true then
    -- The capture-nickname Yes/No question answers its adapted dock rows
    -- directly through the two-option scope while the outcome narration
    -- holds the question text.
    local dock = content.twoOption --[[@as table<string, unknown>?]]
    if type(dock) ~= "table" then
      return nil
    end
    local regions = {}
    for _, row in
      ipairs(dock.rows --[[@as table<integer, table<string, unknown>> ]])
    do
      regions[#regions + 1] = {
        id = row.id,
        x = row.x,
        y = row.y,
        width = row.width,
        height = row.height,
        scope = "two-option",
      }
    end
    return regions
  end
  if mode == "narration" or mode == "outcome" then
    return { { id = "dialogue", x = 0, y = 0, width = 256, height = 192, scope = mode } }
  end
  if (mode == "awaiting_resolution" or mode == "intro") and hasDialogue(view) then
    -- Resolution and intro narration own the same full-surface dialogue
    -- tap as the menu-owned narration modes, so a tap acknowledges the
    -- shown message or stat window while the timeline plays.
    return { { id = "dialogue", x = 0, y = 0, width = 256, height = 192, scope = mode } }
  end
  if mode == "shift" or mode == "use-next" or mode == "confirm" then
    -- Pointer taps arm the two adapted answer rows directly: confirm
    -- answers the source top option and back the bottom one through the
    -- same semantic edges as the keypad.
    local dock = assert(content.twoOption, "the held offers carry their two-option dock")
    local regions = {}
    for _, row in
      ipairs(dock.rows --[[@as table<integer, table<string, unknown>> ]])
    do
      regions[#regions + 1] = {
        id = row.id,
        x = row.x,
        y = row.y,
        width = row.width,
        height = row.height,
        scope = mode,
      }
    end
    return regions
  end
  local regions = {}
  local function add(id, rect)
    regions[#regions + 1] = { id = id, x = rect.x, y = rect.y, width = rect.width, height = rect.height, scope = mode }
  end
  if mode == "command" then
    for _, cell in ipairs(content.commands.cells) do
      add(cell.id, cell)
    end
    return regions
  elseif mode == "moves" then
    for slot = 0, 3 do
      add("move:" .. tostring(slot), {
        x = MOVE_GRID_X + slot % 2 * MOVE_COLUMN_WIDTH,
        y = MOVE_GRID_TOP + math.floor(slot / 2) * MOVE_ROW_HEIGHT,
        width = MOVE_COLUMN_WIDTH,
        height = MOVE_ROW_HEIGHT,
      })
    end
    add("cancel", MOVE_BACK_RECT)
    return regions
  elseif mode == "target" then
    for _, row in ipairs(content.targetRows) do
      add(row.id, row)
    end
    return regions
  end
  return nil
end

-- Semantic input types behind the pointer gestures: the open child
-- drives its bound child owner, every other mode the battle controller.
local CHILD_INPUT = {
  pointer_down = "child_press",
  pointer_move = "child_slide",
  pointer_up = "child_activate",
  pointer_cancel = "child_cancel",
}
local BATTLE_INPUT = {
  pointer_down = "battle_press",
  pointer_move = "battle_slide",
  pointer_up = "battle_activate",
  pointer_cancel = "pointer_cancel",
}

-- Maps session-inverted logical input to the shared semantic battle
-- input: presses arm, slides track, releases confirm through the same
-- press convention as the paired panes, each control carrying its hit
-- region's scope. Presses outside every control map to nothing; semantic
-- keys pass through to the shared controller. Narration and outcome
-- share one full-surface dialogue tap, so the screen acknowledges the
-- shown page on a matched gesture only.
---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> internal semantic snapshot carrying the mode scope
---@param plan table<string, unknown> resolved plan carrying the canonical content
---@return table<string, unknown>? semantic battle input, nil when the battle ignores it
function BattleCompactInterface.mapInput(event, view, plan)
  local content = plan.content
  if type(content) ~= "table" or content.compact ~= true then
    return nil
  end
  local eventType = event.type
  if eventType == "pointer_down" and event.outside == true then
    return nil
  end
  local kinds = view.mode == "child" and CHILD_INPUT or BATTLE_INPUT
  local regions = nil
  if view.mode == "child" then
    local child = content.child
    local childView = view.childView
    local native = type(childView) == "table" and childView.native or nil
    local page = type(childView) == "table" and childView.partyPage or nil
    local isWrapper = page == "mon_menu"
      or page == "summary"
      or page == "moves"
      or page == "move_detail"
      or page == "learn_move"
      or page == "forget_move"
    -- The native roster resolves through the full-surface native tap;
    -- wrapper pages own their transcribed hitbox regions instead, since
    -- the child answers wrapper taps by stable identity, not coordinates.
    local nativeChild = type(child) == "table"
      and not isWrapper
      and (child.kind == "bag" or child.kind == "party" or child.kind == "target")
      and type(native) == "table"
      and type(native.layout) == "table"
    if nativeChild then
      regions = { { id = "native", x = 0, y = 0, width = 256, height = 192, scope = "child" } }
    else
      regions = regionsFor(content, view.mode --[[@as string]], view)
    end
  else
    regions = regionsFor(content, view.mode --[[@as string]], view)
  end
  if eventType == "pointer_cancel" then
    return { type = kinds.pointer_cancel, pointerId = event.pointerId }
  end
  -- The open naming lane owns its semantic edges ahead of the battle
  -- handlers: text, keyboard cells/controls, and the shared keys travel
  -- to the native controller instead of the dialogue tap. Pointer taps
  -- resolve through the published canonical naming layout, falling back
  -- to the freshly computed canonical layout on headless/pre-chrome
  -- paths where the snapshot carries no layout.
  local childView = view.childView --[[@as table<string, unknown>?]]
  if
    view.mode == "outcome"
    and type(childView) == "table"
    and childView.kind == "naming"
    and view.completionQuestion ~= true
  then
    if eventType == "pointer_down" and event.outside ~= true then
      local naming = view.namingScreen --[[@as table<string, unknown>?]]
      local layout = type(naming) == "table" and naming.layout or nil
      if type(layout) ~= "table" then
        layout =
          NamingScreenLayout.compute({ x = 0, y = 0, width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT })
      end
      if type(layout) == "table" then
        local x, y = event.x, event.y
        if type(x) == "number" and type(y) == "number" then
          for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok" }) do
            local control = layout.controls ~= nil and layout.controls[id] or nil
            if control ~= nil and NamingScreenLayout.contains(control, x, y) then
              return { type = "name_control", id = id }
            end
          end
          for row = 1, 6 do
            for column = 1, 13 do
              local cell = layout.cells ~= nil and layout.cells[row] ~= nil and layout.cells[row][column] or nil
              if cell ~= nil and NamingScreenLayout.contains(cell, x, y) then
                return { type = "name_cell", row = row, column = column }
              end
            end
          end
        end
        return nil
      end
    end
    if
      eventType == "confirm"
      or eventType == "cancel"
      or eventType == "navigate"
      or eventType == "text"
      or eventType == "name_cell"
      or eventType == "name_control"
    then
      return {
        type = eventType,
        text = event.text,
        row = event.row,
        column = event.column,
        id = event.id,
        direction = event.direction,
        pointerId = event.pointerId,
      }
    end
  end
  if regions == nil then
    return nil
  end
  local gesture = kinds[eventType]
  if gesture ~= nil and type(event.x) == "number" and type(event.y) == "number" then
    local region = hitRegion(regions, event.x, event.y)
    if region == nil and eventType == "pointer_down" then
      return nil
    end
    local control = region ~= nil and { scope = region.scope, id = region.id } or nil
    return { type = gesture, control = control, pointerId = event.pointerId, x = event.x, y = event.y }
  end
  if eventType == "confirm" or eventType == "cancel" then
    return { type = eventType, source = event.source }
  end
  if eventType == "navigate" then
    return { type = "navigate", direction = event.direction, pointerId = event.pointerId }
  end
  return nil
end

---@param resources table<string, unknown> borrowed application collaborators
---@return number[] shared window background behind dock fills and text
local function backgroundOf(resources)
  local windows = resources.windows
  assert(type(windows) == "table", "compact battle presentation requires its window service")
  if type(windows.background) == "table" then
    return windows.background --[[@as table]]
  end
  local text = resources.text
  assert(
    type(text) == "table" and type(text.windowBackgroundColor) == "function",
    "compact battle windows publish their fill color"
  )
  local color = text.windowBackgroundColor(text)
  assert(type(color) == "table", "compact battle windows publish an RGBA fill color")
  return color --[[@as table]]
end

-- Per-service text metric memos: measurement is pure in the borrowed
-- font and wording, so steady frames reuse prior widths, fitted labels,
-- and wrapped prompts instead of re-measuring. Weak keys release a
-- retired service; each memo resets past a small bound so varying
-- wording never grows it without limit.
local TEXT_MEMO_LIMIT = 256
---@type table<table, { count: integer, widths: table<string, number>, fits: table<number, table<string, string>>, wraps: table<string, table<number, string[]>> }>
local textMemos = setmetatable({}, { __mode = "k" })

---@param text table<string, unknown> borrowed text services
---@return { count: integer, widths: table<string, number>, fits: table<number, table<string, string>>, wraps: table<string, table<number, string[]>> }
local function textMemo(text)
  local memo = textMemos[text]
  if memo == nil or memo.count > TEXT_MEMO_LIMIT then
    memo = { count = 0, widths = {}, fits = {}, wraps = {} }
    textMemos[text] = memo
  end
  return memo
end

---@param text table<string, unknown> borrowed text services
---@param content string wording under measurement
---@return number measured width, falling back to the plain glyph estimate
local function measureUncached(text, content)
  if type(text.measure) == "function" then
    local ok, measured = pcall(text.measure, content)
    if ok and type(measured) == "table" and type(measured.width) == "number" then
      return measured.width
    end
  end
  return #tostring(content) * 8
end

---@param text table<string, unknown> borrowed text services
---@param content string wording under measurement
---@return number measured width, falling back to the plain glyph estimate
local function measureText(text, content)
  if type(content) ~= "string" then
    return measureUncached(text, content)
  end
  local memo = textMemo(text)
  local width = memo.widths[content]
  if width == nil then
    width = measureUncached(text, content)
    memo.widths[content] = width
    memo.count = memo.count + 1
  end
  return width
end

---@param text table<string, unknown> borrowed text services
---@param content string label wording under fitting
---@param maxWidth number region width under fitting
---@return string label fitting its region through the live service when available
local function fitUncached(text, content, maxWidth)
  local label = tostring(content)
  if type(text.measure) ~= "function" or maxWidth <= 0 then
    return label
  end
  local glyphs = {}
  for _, char in Utf8Glyphs.each(label) do
    glyphs[#glyphs + 1] = char
  end
  local ok, measured = pcall(text.measure, label)
  if not ok or type(measured) ~= "table" or type(measured.width) ~= "number" then
    return label
  end
  while #glyphs > 1 do
    local probe = table.concat(glyphs)
    local probeOk, probeMeasured = pcall(text.measure, probe)
    if probeOk and type(probeMeasured) == "table" and type(probeMeasured.width) == "number" then
      if probeMeasured.width <= maxWidth then
        return probe
      end
    else
      return probe
    end
    glyphs[#glyphs] = nil
  end
  return table.concat(glyphs)
end

---@param text table<string, unknown> borrowed text services
---@param content string label wording under fitting
---@param maxWidth number region width under fitting
---@return string label fitting its region through the live service when available
local function fitText(text, content, maxWidth)
  if type(content) ~= "string" then
    return fitUncached(text, content, maxWidth)
  end
  local memo = textMemo(text)
  local byWidth = memo.fits[maxWidth]
  if byWidth == nil then
    byWidth = {}
    memo.fits[maxWidth] = byWidth
  end
  local fitted = byWidth[content]
  if fitted == nil then
    fitted = fitUncached(text, content, maxWidth)
    byWidth[content] = fitted
    memo.count = memo.count + 1
  end
  return fitted
end

---@param color table<string|integer, number> font palette color, byte-valued or normalized
---@return table<string, number> byte-valued RGB color
local function labelChannel(color)
  local r = assert(tonumber(color.r or color[1]))
  local g = assert(tonumber(color.g or color[2]))
  local b = assert(tonumber(color.b or color[3]))
  if r > 1 or g > 1 or b > 1 then
    r, g, b = r / 255, g / 255, b / 255
  end
  return { r = r * 255, g = g * 255, b = b * 255 }
end

-- Dialogue copy triples per staged font palette: the palette never
-- mutates, so every label shares one read-only triple.
---@type table<table, table<string, table<string, number>>>
local labelPalettes = setmetatable({}, { __mode = "k" })

---@param text table<string, unknown> borrowed text services
---@param content string label wording under drawing
---@param x number logical horizontal origin under drawing
---@param y number logical vertical origin under drawing
local function drawLabel(text, content, x, y)
  -- The adapted choice treatment draws through the dialogue copy triple
  -- when the service carries the field font definition; recording and
  -- battle doubles without a font definition take the plain entry.
  if type(text.drawTextWithPalette) == "function" and type(text.fontDef) == "table" then
    local palette = text.fontDef.palette
    if type(palette) == "table" and palette[2] ~= nil and palette[3] ~= nil and palette[16] ~= nil then
      local triple = labelPalettes[palette]
      if triple == nil then
        triple = {
          foreground = labelChannel(palette[2]),
          shadow = labelChannel(palette[3]),
          background = labelChannel(palette[16]),
        }
        labelPalettes[palette] = triple
      end
      text.drawTextWithPalette(content, x, y, triple)
      return
    end
  end
  text.drawText(content, x, y)
end

---@param text table<string, unknown> borrowed text services
---@param message string prompt wording under wrapping
---@param maxWidth number line width under wrapping
---@param maxLines integer line count under wrapping
---@return string[] wrapped lines fitting the prompt panel
local function wrapUncached(text, message, maxWidth, maxLines)
  local lines = {}
  -- Staged wording keeps its explicit line breaks: each paragraph
  -- wraps on its own so a source page break never glues two pages
  -- onto one overflowing line. The panel cap still applies overall.
  for paragraph in (tostring(message) .. "\n"):gmatch("([^\n]*)\n") do
    local words = {}
    for word in paragraph:gmatch("%S+") do
      words[#words + 1] = word
    end
    if #words > 0 then
      local current = ""
      for _, word in ipairs(words) do
        local candidate = current == "" and word or (current .. " " .. word)
        if measureText(text, candidate) <= maxWidth or current == "" then
          current = candidate
        else
          lines[#lines + 1] = current
          if #lines >= maxLines then
            return lines
          end
          current = word
        end
      end
      if current ~= "" and #lines < maxLines then
        lines[#lines + 1] = current
      end
      if #lines >= maxLines then
        return lines
      end
    end
  end
  return lines
end

---@param text table<string, unknown> borrowed text services
---@param message string prompt wording under wrapping
---@param maxWidth number line width under wrapping
---@param maxLines integer line count under wrapping
---@return string[] shared read-only wrapped lines fitting the prompt panel
local function wrapPrompt(text, message, maxWidth, maxLines)
  local memo = textMemo(text)
  local wording = tostring(message)
  local byMessage = memo.wraps[wording]
  if byMessage == nil then
    byMessage = {}
    memo.wraps[wording] = byMessage
  end
  local key = maxWidth * 64 + maxLines
  local lines = byMessage[key]
  if lines == nil then
    lines = wrapUncached(text, wording, maxWidth, maxLines)
    byMessage[key] = lines
    memo.count = memo.count + 1
  end
  return lines
end

---@param graphics table<string, unknown> injected host graphics
---@param background number[] shared window background under filling
---@param box table<string, unknown> half-open rect under filling
local function fillBox(graphics, background, box)
  graphics.setColor(background[1], background[2], background[3], background[4] or 1)
  graphics.rectangle("fill", box.x, box.y, box.width, box.height)
end

-- Draws the lesson finger over a compact control label: the adapted docks
-- keep the retail bob and press pose around the label instead of the
-- native sprite spot (battle_input.c BattleInput_CatchingTutorialCB_*).
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param id string control identity whose label is drawn
---@param x number label origin
---@param y number label origin
local function drawLabelFinger(resources, view, id, x, y)
  local finger = view.tutorialFinger
  if type(finger) ~= "table" or finger.id ~= id then
    return
  end
  local assets = assert(resources.assets, "the compact render borrows its finger art")
  local fingerArt = assets:drawable("battle:finger")
  if fingerArt == nil then
    return
  end
  local width, height = 32, 32
  if type(fingerArt.getDimensions) == "function" then
    width, height = fingerArt:getDimensions()
  end
  local fingerX = x + 8 - math.floor(width / 2)
  local fingerY = y + 8 + finger.dy - math.floor(height / 2)
  if type(fingerArt.draw) == "function" then
    fingerArt:draw(resources.graphics, fingerX, fingerY)
  else
    resources.graphics.draw(fingerArt, fingerX, fingerY)
  end
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content under drawing
local function drawCommandDock(resources, view, content)
  local text = assert(resources.text, "the compact render borrows its text services")
  local windows = assert(resources.windows, "the compact render borrows its window services")
  local background = backgroundOf(resources)
  local frame = resources.frameKey
  fillBox(resources.graphics, background, content.prompt.outer)
  fillBox(resources.graphics, background, content.commands.outer)
  -- Multi-actor turns name the acting battler first so staged choices
  -- are never mistaken for the previous entry's selection.
  local acting = BattleViewRoster.actingName(view)
  -- The contest command surface reserves the prompt box's second line
  -- for its held facts and ball counter, the compact adaptation of the
  -- detail overlay's source strip; the prompt itself keeps the first
  -- line. Without held facts only the counter row paints.
  local held = view.contestHeld --[[@as table<string, unknown>?]]
  local contestRow = view.battleKind == "bug-contest"
    and (
      type(view.contestGenderText) == "string"
      or type(view.contestLevelText) == "string"
      or type(view.contestRemainingText) == "string"
    )
  local promptLines =
    wrapPrompt(text, view.message or "", PROMPT_MAX_WIDTH, acting ~= nil and 1 or (contestRow and 1 or 2))
  local promptY = PROMPT_ORIGIN.y
  if acting ~= nil then
    drawLabel(text, fitText(text, acting, PROMPT_MAX_WIDTH), PROMPT_ORIGIN.x, promptY)
    promptY = promptY + 16
  end
  for index, line in ipairs(promptLines) do
    drawLabel(text, line, PROMPT_ORIGIN.x, promptY + (index - 1) * 16)
  end
  local contestRowY = promptY + #promptLines * 16
  if contestRow then
    local promptContent = assert(content.prompt.content, "the compact prompt carries its content box") --[[@as table<string, number>]]
    local function drawContestRow()
      local x = PROMPT_ORIGIN.x
      if type(held) == "table" and type(held.iconKey) == "string" then
        local assets = assert(resources.assets, "the compact render borrows its icon assets")
        local icon = assets:drawable("battle:icon:" .. tostring(held.iconKey) .. ":frame:1")
        if icon ~= nil and type(icon.draw) == "function" then
          icon.draw(icon, resources.graphics, x, contestRowY, 0, 0.5, 0.5)
          x = x + 20
        end
      end
      if type(view.contestGenderText) == "string" and view.contestGenderText ~= "" then
        drawLabel(text, view.contestGenderText, x, contestRowY)
        x = x + measureText(text, view.contestGenderText) + 4
      end
      if type(view.contestLevelText) == "string" and view.contestLevelText ~= "" then
        drawLabel(text, view.contestLevelText, x, contestRowY)
        x = x + measureText(text, view.contestLevelText) + 4
      end
      if type(view.contestRemainingText) == "string" and view.contestRemainingText ~= "" then
        local remainingWidth = measureText(text, view.contestRemainingText)
        local remainingX = math.max(x, promptContent.x + promptContent.width - remainingWidth)
        drawLabel(text, view.contestRemainingText, remainingX, contestRowY)
      end
    end
    LogicalSurface.clip(resources.graphics, promptContent, drawContestRow)
  end
  -- Surface facts follow native slot order even when their identities
  -- replace the ordinary command in that slot.
  local commands = type(view.commands) == "table" and view.commands or nil
  for index, id in ipairs(COMMAND_IDS) do
    local command = commands ~= nil and commands[index] or nil
    if type(command) == "table" then
      local column = (index - 1) % 2
      local row = math.floor((index - 1) / 2)
      local label = assert(command.label, "offered command controls carry their source label")
      if view.selection == command.id then
        label = CURSOR .. " " .. label
      end
      local x = COMMAND_OUTER.x + 16 + column * COMMAND_CELL_WIDTH
      local y = COMMAND_OUTER.y + 10 + row * COMMAND_CELL_HEIGHT
      if id == "fight" and type(view.commandIcon) == "table" then
        local iconFacts = view.commandIcon --[[@as table<string, unknown>]]
        local assets = assert(resources.assets, "the compact render borrows its icon assets")
        local icon =
          assets:drawable("battle:icon:" .. tostring(iconFacts.key) .. ":frame:" .. tostring(iconFacts.frameIndex or 1))
        if icon ~= nil then
          local draw = assert(icon.draw, "the party icon uses the shared palette-exact draw handle")
          LogicalSurface.pushClip(resources.graphics, x, y, COMMAND_CELL_WIDTH, COMMAND_CELL_HEIGHT)
          draw(icon, resources.graphics, x + 2, y + 2, 0, 0.5, 0.5)
          resources.graphics.pop()
          x = x + 20
        end
      end
      drawLabel(text, label, x, y)
      drawLabelFinger(resources, view, id, x, y)
    end
  end
  windows.drawApplicationFrame(content.prompt.content, frame)
  windows.drawApplicationFrame(content.commands.content, frame)
end

-- Draws the adapted two-option dock: the staged question over the two
-- source answers, with the text cursor on the selected row.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content under drawing
local function drawTwoOptionDock(resources, view, content)
  local text = assert(resources.text, "the compact render borrows its text services")
  local windows = assert(resources.windows, "the compact render borrows its window services")
  local background = backgroundOf(resources)
  local frame = resources.frameKey
  local dock = assert(content.twoOption, "the held offers carry their two-option dock") --[[@as table<string, unknown>]]
  local inner = assert(dock.content, "the two-option dock carries its framed content") --[[@as table<string, number>]]
  fillBox(resources.graphics, background, dock.outer --[[@as table<string, unknown>]])
  local lines = wrapPrompt(text, view.message or "", inner.width, TWO_OPTION_QUESTION_LINES)
  for index, line in ipairs(lines) do
    drawLabel(text, line, inner.x, inner.y + (index - 1) * 16)
  end
  local labels = view.twoOption --[[@as table<string, unknown>?]]
  if type(labels) == "table" then
    local right = inner.x + inner.width
    for _, row in
      ipairs(dock.rows --[[@as table<integer, table<string, unknown>> ]])
    do
      local wording = row.id == "confirm" and labels.top or labels.bottom
      if type(wording) == "string" then
        local selected = (row.id == "confirm" and view.selection == "yes")
          or (row.id == "back" and view.selection == "no")
        local textX = inner.x + 16
        if selected then
          drawLabel(text, CURSOR, inner.x, row.y --[[@as integer]] + 2)
        end
        drawLabel(text, fitText(text, wording --[[@as string]], right - textX), textX, row.y --[[@as integer]] + 2)
      end
    end
  end
  windows.drawApplicationFrame(dock.content, frame)
end

---@param resources table<string, unknown> borrowed application collaborators
---@param entry table<string, unknown> move facts under drawing
---@param box table<string, number> the 32x16 icon cell the sprite centers on
local function drawMoveTypeIcon(resources, entry, box)
  if type(entry.moveType) ~= "string" or entry.moveType == "" then
    return
  end
  local assets = assert(resources.assets, "the compact render borrows its icon assets")
  local icon = assets:drawable("battle:move-type-icon:" .. entry.moveType:lower())
  if icon == nil then
    return
  end
  local width, height
  if type(icon.getDimensions) == "function" then
    width, height = icon:getDimensions()
  else
    width, height = icon.width, icon.height
  end
  assert(type(width) == "number" and type(height) == "number", "move-type icons carry measurable extents")
  local offset = icon.offset --[[@as table<string, number>?]]
  local x = box.x + math.floor((box.width - width) / 2) + (offset and offset.x or 0)
  local y = box.y + math.floor((box.height - height) / 2) + (offset and offset.y or 0)
  if type(icon.draw) == "function" then
    icon:draw(resources.graphics, x, y)
  else
    resources.graphics.draw(icon, x, y)
  end
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content under drawing
local function drawMoveDock(resources, view, content)
  local text = assert(resources.text, "the compact render borrows its text services")
  local windows = assert(resources.windows, "the compact render borrows its window services")
  local background = backgroundOf(resources)
  local frame = resources.frameKey
  fillBox(resources.graphics, background, MOVE_LEFT_OUTER)
  fillBox(resources.graphics, background, MOVE_RIGHT_OUTER)
  local movesBySlot = {}
  if type(view.moves) == "table" then
    for _, move in ipairs(view.moves) do
      if type(move) == "table" and type(move.slot) == "number" then
        movesBySlot[move.slot] = move
      end
    end
  end
  for slot = 0, 3 do
    local column = slot % 2
    local row = math.floor(slot / 2)
    local entry = movesBySlot[slot]
    if entry ~= nil and type(entry.name) == "string" and entry.name ~= "" then
      local label = fitText(text, entry.name, MOVE_LABEL_WIDTH)
      if view.selection == "move:" .. tostring(slot) then
        label = fitText(text, CURSOR .. " " .. entry.name, MOVE_LABEL_WIDTH)
      end
      local labelX = MOVE_GRID_X + 8 + column * MOVE_COLUMN_WIDTH
      local labelY = MOVE_GRID_TOP + MOVE_NAME_DY + row * MOVE_ROW_HEIGHT
      drawLabel(text, label, labelX, labelY)
      drawLabelFinger(resources, view, "move:" .. tostring(slot), labelX, labelY)
      local geometry = content.moveSlots[slot + 1]
      drawMoveTypeIcon(resources, entry, geometry.icon)
      drawLabel(
        text,
        fitText(text, tostring(entry.pp or "--") .. "/" .. tostring(entry.maxPp or "--"), geometry.pp.width),
        geometry.pp.x,
        geometry.pp.y
      )
    end
  end
  drawLabel(text, "BACK", MOVE_BACK_LABEL.x, MOVE_BACK_LABEL.y)
  local acting = BattleViewRoster.actingName(view)
  if acting ~= nil then
    drawLabel(text, fitText(text, acting, MOVE_LABEL_WIDTH), MOVE_GRID_X + 8, MOVE_GRID_TOP - 16)
  end
  windows.drawApplicationFrame(content.movePanels.left, frame)
  windows.drawApplicationFrame(content.movePanels.right, frame)
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content under drawing
local function drawTargetDock(resources, view, content)
  local graphics = assert(resources.graphics, "the compact render borrows its graphics host")
  local assets = assert(resources.assets, "the compact render borrows its icon assets")
  local text = assert(resources.text, "the compact render borrows its text services")
  local windows = assert(resources.windows, "the compact render borrows its window services")
  local background = backgroundOf(resources)
  -- The dock frame, its fill, and every row come from the resolved
  -- plan: the drawing never recalculates the fixed two-row constants.
  local dockBox = assert(content.dock, "the compact target plan carries its dock")
  local rows = assert(content.targetRows, "the compact target plan carries its rows")
  fillBox(resources.graphics, background, dockBox)
  local acting = BattleViewRoster.actingName(view)
  if acting ~= nil and #rows > 0 then
    drawLabel(text, fitText(text, acting, TARGET_ROW_WIDTH), TARGET_ROW_X + 8, rows[1].y - 18)
  end
  for _, row in ipairs(rows) do
    local label = "BACK"
    local labelX = row.x + 8
    if row.id ~= "cancel" then
      label = tostring(row.name or row.id)
      local marker = row.gender == "male" and " ♂" or row.gender == "female" and " ♀" or ""
      label = label .. marker
      if type(row.level) == "number" then
        label = label .. " Lv" .. tostring(row.level)
      end
      if type(row.tag) == "string" and row.tag ~= "" then
        label = label .. " [" .. row.tag .. "]"
      end
      if type(row.iconKey) == "string" then
        local icon = assets:drawable("battle:icon:" .. row.iconKey .. ":frame:" .. tostring(row.iconFrameIndex or 1))
        if icon ~= nil then
          local draw = assert(icon.draw, "target icons use the shared palette-exact draw handle")
          draw(icon, graphics, row.x + 2, row.y, 0, 0.5, 0.5)
          labelX = row.x + 20
        end
      end
    end
    local grouped = false
    local targetGroup = view.targetGroup --[[@as table<string, unknown>?]]
    local groups = type(targetGroup) == "table" and targetGroup.groups or nil
    if type(groups) == "table" and row.id ~= "cancel" then
      for _, group in ipairs({ groups.own, groups.foes }) do
        for _, id in ipairs(group or {}) do
          if id == row.id then
            grouped = true
            break
          end
        end
      end
    end
    if view.selection == row.id or grouped then
      label = CURSOR .. " " .. label
    end
    drawLabel(text, fitText(text, label, row.width - (labelX - row.x)), labelX, row.y)
  end
  windows.drawApplicationFrame(content.targetBox, resources.frameKey)
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content under drawing
local function drawNarrationDock(resources, view, content)
  local text = assert(resources.text, "the compact render borrows its text services")
  local windows = assert(resources.windows, "the compact render borrows its window services")
  local background = backgroundOf(resources)
  fillBox(resources.graphics, background, NARRATION_OUTER)
  local lines = wrapPrompt(text, view.message or "", NARRATION_WIDTH, 2)
  for index, line in ipairs(lines) do
    drawLabel(text, line, NARRATION_ORIGIN.x, NARRATION_ORIGIN.y + (index - 1) * 16)
  end
  if view.mode == "narration" then
    drawLabel(text, CONTINUE_MARK, CONTINUE_ORIGIN.x, CONTINUE_ORIGIN.y)
  end
  windows.drawApplicationFrame(content.narration.content, resources.frameKey)
end

-- Per-draw strip state for one compact HUD cell: the render thread draws
-- one cell at a time, so the cell painters share this rewritten scratch
-- record instead of capturing closures per draw.
local hudStrip = {
  graphics = nil,
  sampler = nil,
  art = nil,
  width = 0,
  height = 0,
  originX = 0,
  originY = 0,
  scale = 1,
  objects = nil,
}

-- The printer transform scratch handed to the HUD printers for the
-- current cell draw.
local hudPrinterTransform = { x = 0, y = 0, scale = 1 }

---@param x number source x coordinate
---@param y number source y coordinate
---@param scale number fitted scale
---@return table<string, number> scratch printer transform valid for the current cell draw
local function printerTransform(x, y, scale)
  hudPrinterTransform.x, hudPrinterTransform.y, hudPrinterTransform.scale = x, y, scale
  return hudPrinterTransform
end

local quadFor = BattleRenderer.quadFor

local function drawHudStripTile(strip, quad, x, y, sx, sy)
  local sampler = strip.sampler
  if sampler ~= nil then
    sampler:drawQuad(strip.graphics, quad, x, y, 0, sx, sy)
  else
    strip.graphics.draw(strip.art, quad, x, y, 0, sx, sy)
  end
end

local function drawHudObjects(strip)
  local scale = strip.scale
  for _, object in ipairs(strip.objects) do
    if not object.disabled then
      local columns = object.width / 8
      for row = 0, object.height / 8 - 1 do
        local sourceTile = object.tile + row * columns
        local quad = quadFor(strip.graphics, sourceTile * 8, 0, object.width, 8, strip.width, strip.height)
        drawHudStripTile(
          strip,
          quad,
          strip.originX + object.x * scale,
          strip.originY + (object.y + row * 8) * scale,
          scale,
          scale
        )
      end
    end
  end
end

local function drawHudPatches(strip, patches, componentBase)
  local scale = strip.scale
  for _, patch in ipairs(patches) do
    if patch.fill == nil or patch.fill > 0 then
      local tile = patch.tile
      for _, object in ipairs(strip.objects) do
        if not object.disabled then
          local columns = object.width / 8
          local offset = tile - object.tile
          if offset >= 0 and offset < columns * (object.height / 8) then
            local quad =
              quadFor(strip.graphics, (componentBase + patch.sourceTile) * 8, 0, 8, 8, strip.width, strip.height)
            drawHudStripTile(
              strip,
              quad,
              strip.originX + (object.x + offset % columns * 8) * scale,
              strip.originY + (object.y + math.floor(offset / columns) * 8) * scale,
              scale,
              scale
            )
          end
        end
      end
    end
  end
end

-- Draws one side HUD inside the scene clip: the selected source artwork
-- sampled through quads at the plan bounds, the resolved name, level,
-- condition and health wording through the borrowed text services at the
-- plan region origins, and the health bar as native tile work beside the
-- numeric health region. Missing artwork draws nothing, never a
-- substitute, and the wording always draws so actual health stays
-- visible. Empty bar tiles stay transparent like the native patch: only
-- filled tiles sample the strip. Artwork draws under the neutral image
-- tint however hostile the incoming graphics state is.
---@param graphics table<string, unknown> injected host graphics
---@param text table<string, unknown> borrowed text services
---@param assets table<string, unknown> generated battle assets
---@param art table<string, unknown> staged source character strip
---@param section table<string, unknown> staged source HUD section
---@param side table<string, unknown> anchored HUD box content under drawing
---@param battler table<string, unknown>? combatant facts under drawing
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param artKey string semantic HUD art key to pass to the printer
---@param sideType integer native side type used by source HUD spans
---@param wildEnemy boolean whether caught-marker art is source-visible
local function drawCompactHudCell(
  graphics,
  text,
  assets,
  art,
  section,
  side,
  battler,
  view,
  artKey,
  sideType,
  wildEnemy
)
  local layout = assert(side, "compact HUD artwork has an anchored box")
  local displayed = assert(battler, "compact HUD artwork belongs to a visible battler")
  local animation = assert(section.animation, "compact HUD artwork carries its native animation")
  local frame = assert(animation.frames[1], "compact HUD artwork carries its opening frame")
  local cell = assert(section.cells[frame.cell + 1], "compact HUD animation selects its opening cell")
  local objects = cell.objs
  local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
  for _, object in ipairs(objects) do
    if not object.disabled then
      left = math.min(left, object.x)
      top = math.min(top, object.y)
      right = math.max(right, object.x + object.width)
      bottom = math.max(bottom, object.y + object.height)
    end
  end
  local width, height = right - left, bottom - top
  local layoutX, layoutY = layout.x, layout.y
  local layoutWidth, layoutHeight = layout.width, layout.height
  assert(type(layoutX) == "number" and type(layoutY) == "number", "compact HUD box has native coordinates")
  assert(type(layoutWidth) == "number" and type(layoutHeight) == "number", "compact HUD box has native dimensions")
  local scale = math.min(layoutWidth / width, layoutHeight / height)
  local originX = layoutX + (layoutWidth - width * scale) / 2 - left * scale
  local originY = layoutY + (layoutHeight - height * scale) / 2 - top * scale
  -- Pool leases resolve to their staged image for the raw sampler calls
  -- while owned and test handles draw as resolved; pixel-less stand-ins
  -- skip the cell exactly like an unstaged strip.
  local source = art.image or (art.lease and art.lease.image) or art
  if type(source.setFilter) ~= "function" or type(source.getWidth) ~= "function" then
    return
  end
  source:setFilter("nearest", "nearest")
  local stripWidth = source:getWidth()
  local stripHeight = source:getHeight()
  local stripArt = source
  -- The drawable sampler is the handle itself when it samples (pool
  -- and test leases), else its admitted effect lease: pool borrows
  -- keep the sampler on the outer handle while the inner borrow token
  -- only pins the physical entry. Sampling through the shared rule
  -- resolves indexed strips exactly; raw images and recording
  -- stand-ins draw directly.
  local sampler = nil
  if type(art) == "table" then
    if type(art.drawQuad) == "function" then
      sampler = art
    elseif type(art.lease) == "table" and type(art.lease.drawQuad) == "function" then
      sampler = art.lease
    end
  end
  local strip = hudStrip
  strip.graphics, strip.sampler, strip.art = graphics, sampler, stripArt
  strip.width, strip.height = stripWidth, stripHeight
  strip.originX, strip.originY, strip.scale, strip.objects = originX, originY, scale, objects
  drawHudObjects(strip)
  -- The safari player cell scales the same source bar and windows;
  -- no health patches, icons, or experience row overlay it.
  if view.battleKind == "safari" and sideType == 0 then
    BattleRenderer.drawCompactHudPrinters(
      graphics,
      text,
      assets,
      view,
      artKey,
      section,
      objects,
      displayed,
      sideType,
      false,
      printerTransform(originX, originY, scale)
    )
    return
  end
  local patchSpans = assert(view.hudPatchSpans, "compact HUD uses the source patch spans")
  local gaugePatches = view.gaugePatchTiles --[[@as table<integer, table<string, table<integer, table>>>?]]
  local sidePatches = gaugePatches ~= nil and gaugePatches[sideType] or nil
  local hp, maxHp = displayed.hp, displayed.maxHp
  assert(type(hp) == "number" and type(maxHp) == "number", "compact HUD carries numeric HP values")
  local health = sidePatches ~= nil and sidePatches.health or BattleScene.hpPatchTiles(patchSpans, sideType, hp, maxHp)
  -- Bar patches name component-relative source tiles like the icon
  -- patches below, so they ride the same staged component base.
  local componentBase = assert(section.componentBase, "compact HUD publishes the native component tile base")
  drawHudPatches(strip, health, componentBase)
  local condition, gender, caught = displayed.condition, displayed.gender, displayed.caught
  assert(condition == nil or type(condition) == "string", "compact HUD status is a source status name")
  assert(gender == nil or type(gender) == "string", "compact HUD gender is a source category when present")
  assert(caught == nil or type(caught) == "boolean", "compact HUD caught marker is a source flag")
  caught = wildEnemy and caught or nil
  drawHudPatches(strip, BattleScene.hudIconPatchTiles(patchSpans, sideType, condition, gender, caught), componentBase)
  if sideType == 0 then
    local into, span, level = displayed.expInto, displayed.expSpan, displayed.level
    if type(level) == "number" and level >= 100 then
      into, span = 0, 0
    end
    drawHudPatches(
      strip,
      sidePatches ~= nil and sidePatches.experience
        or BattleScene.expPatchTiles(patchSpans, BattleScene.expTileFills(into, span)),
      componentBase
    )
  end
  BattleRenderer.drawCompactHudPrinters(
    graphics,
    text,
    assets,
    view,
    artKey,
    section,
    objects,
    displayed,
    sideType,
    sideType == 0,
    printerTransform(originX, originY, scale)
  )
end

-- The slide-shifted HUD box of the cell under drawing, rewritten per
-- draw.
local shiftedHudSide = { x = 0, y = 0, width = 0, height = 0 }

-- HUD regions the native cell printers write once the strip carries
-- pixels; the remaining regions always draw through the text services.
local PRINTED_HUD_REGIONS = { name = true, level = true, hp = true, gender = true, caught = true }

---@param graphics table<string, unknown> injected host graphics
---@param assets table<string, unknown> injected asset holder
---@param text table<string, unknown> borrowed text services
---@param artKey string artwork identity under drawing
---@param battler table<string, unknown>? combatant facts under drawing
---@param side table<string, unknown>? anchored HUD box content under drawing
---@param section table<string, unknown> staged source HUD section
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param sideType integer native side type used by source HUD spans
---@param wildEnemy boolean whether caught-marker art is source-visible
local function drawHudSide(graphics, assets, text, artKey, battler, side, section, view, sideType, wildEnemy)
  if type(side) ~= "table" then
    return
  end
  if battler == nil or battler.hudVisible == false or (battler.visible == false and battler.hudVisible ~= true) then
    return
  end
  local r, g, b, a = graphics.getColor()
  graphics.setColor(1, 1, 1, 1)
  local art = assets:drawable(artKey)
  local printerReady = false
  local animation = assert(section.animation, "compact HUD section carries its source animation")
  local frame = assert(animation.frames[1], "compact HUD animation carries its opening frame")
  local cell = assert(section.cells[frame.cell + 1], "compact HUD animation selects its opening cell")
  local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
  for _, object in ipairs(cell.objs) do
    if not object.disabled then
      left = math.min(left, object.x)
      top = math.min(top, object.y)
      right = math.max(right, object.x + object.width)
      bottom = math.max(bottom, object.y + object.height)
    end
  end
  local scale = math.min(side.width / (right - left), side.height / (bottom - top))
  local offsetX = (type(battler.hudOffsetX) == "number" and battler.hudOffsetX or 0) * scale
  local offsetY = (type(battler.hudOffsetY) == "number" and battler.hudOffsetY or 0) * scale
  if art ~= nil then
    local source = art.image or (art.lease and art.lease.image) or art
    printerReady = type(source.getWidth) == "function"
    local shiftedSide = shiftedHudSide
    shiftedSide.x, shiftedSide.y = side.x + offsetX, side.y + offsetY
    shiftedSide.width, shiftedSide.height = side.width, side.height
    drawCompactHudCell(graphics, text, assets, art, section, shiftedSide, battler, view, artKey, sideType, wildEnemy)
  end
  if type(side.regions) == "table" then
    for _, region in ipairs(side.regions) do
      if
        not (printerReady and PRINTED_HUD_REGIONS[region.id])
        and type(region.text) == "string"
        and region.text ~= ""
      then
        -- Wording never overflows its resolved region into the
        -- neighboring marks: the paired doubles panels fit the same
        -- way, so an overlong name truncates instead of painting over
        -- the gender and caught facts.
        text.drawText(fitText(text, region.text, region.width), region.x + offsetX, region.y + offsetY)
      end
    end
  end
  graphics.setColor(r, g, b, a)
end

---@param resources table<string, unknown> borrowed presentation services
---@param box table<string, unknown> one live, position-matched compact doubles panel
---@param battler table<string, unknown> displayed battler supplying the slide pose
local function drawCompactDoublesPanel(resources, box, battler)
  local graphics = assert(resources.graphics, "the compact render borrows its host graphics")
  local text = assert(resources.text, "the compact render borrows its text services")
  local windows = assert(resources.windows, "the compact render borrows its window services")
  local background = backgroundOf(resources)
  local scale = math.min(box.width / 128, box.height / 64)
  local offsetX = (type(battler.hudOffsetX) == "number" and battler.hudOffsetX or 0) * scale
  local offsetY = (type(battler.hudOffsetY) == "number" and battler.hudOffsetY or 0) * scale
  local shifted = {}
  for key, value in pairs(box) do
    shifted[key] = value
  end
  shifted.x = box.x + offsetX
  shifted.y = box.y + offsetY
  shifted.regions = {}
  for index, region in ipairs(box.regions) do
    shifted.regions[index] = {
      id = region.id,
      x = region.x + offsetX,
      y = region.y + offsetY,
      width = region.width,
      height = region.height,
      text = region.text,
    }
  end
  local sourceBar = box.bar
  shifted.bar = {
    x = sourceBar.x + offsetX,
    y = sourceBar.y + offsetY,
    width = sourceBar.width,
    height = sourceBar.height,
    fraction = sourceBar.fraction,
  }
  LogicalSurface.clip(graphics, shifted, function()
    fillBox(graphics, background, shifted)
    for _, region in ipairs(shifted.regions) do
      if not (shifted.side == 2 and region.id == "hp") and type(region.text) == "string" and region.text ~= "" then
        drawLabel(text, fitText(text, region.text, region.width), region.x, region.y)
      end
    end
    local bar = shifted.bar
    local fraction = assert(bar.fraction, "a compact doubles bar carries its own fraction")
    local r, g, b, a = graphics.getColor()
    if fraction > 0.5 then
      graphics.setColor(0.2, 0.8, 0.2, 1)
    elseif fraction > 0.2 then
      graphics.setColor(0.9, 0.8, 0.2, 1)
    else
      graphics.setColor(0.9, 0.2, 0.2, 1)
    end
    graphics.rectangle("fill", bar.x, bar.y, bar.width, bar.height)
    graphics.setColor(r, g, b, a)
    windows.drawApplicationFrame(contentOf(shifted), resources.frameKey)
  end)
end

local DEFAULT_HUD_VIEWPORT = { x = 0, y = 0, width = 256, height = 136 }

-- Draws both combatant HUDs at the plan bounds clipped to the scene
-- viewport. Hidden battlers draw neither artwork nor bar; the selection
-- arrow and party gauges stay hidden because the text cursor and the
-- Party action carry the corresponding interaction.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content under drawing
local function drawCompactHud(resources, view, content)
  local graphics = assert(resources.graphics, "the compact render borrows its host graphics")
  local assets = assert(resources.assets, "the compact render borrows its asset holder")
  local text = assert(resources.text, "the compact render borrows its text services")
  local hud = content.hud
  if type(hud) ~= "table" then
    return
  end
  local viewport = content.scene
  if type(viewport) ~= "table" then
    viewport = DEFAULT_HUD_VIEWPORT
  end
  local boxes = (type(hud.boxes) == "table" and hud.boxes or nil) --[[@as table<integer, table<string, unknown>>?]]
  if boxes ~= nil then
    -- Doubles: one HUD box per live slot, matched by native position
    -- in the plan's box order with its own name, health and bar. The
    -- same resolved bounds drive paint; hidden slots draw nothing.
    local live = livePositions(BattleViewRoster.liveSides(view))
    for _, box in ipairs(boxes) do
      local battler = live[box.position]
      if battler ~= nil and battler.hudVisible ~= false then
        drawCompactDoublesPanel(resources, box, battler)
      end
    end
    return
  end
  local player, enemy = BattleViewRoster.firstPerSide(view)
  LogicalSurface.pushClip(graphics, viewport.x, viewport.y, viewport.width, viewport.height)
  do
    local sections = assert(view.hudSections, "compact HUD carries staged native cell sections")
    drawHudSide(
      graphics,
      assets,
      text,
      "hud:enemy",
      enemy,
      hud.enemy --[[@as table<string, unknown>?]],
      sections.enemy,
      view,
      1,
      view.battleKind == "wild"
    )
    drawHudSide(
      graphics,
      assets,
      text,
      view.battleKind == "safari" and "hud:safari" or "hud:player",
      player,
      hud.player --[[@as table<string, unknown>?]],
      sections.player,
      view,
      0,
      false
    )
  end
  graphics.pop()
end

-- Tabular row columns relative to the row origin: the entry name width,
-- the level or quantity column, and the health or legality column with
-- its width. Bag rows trade the level column for a wider item name.
local CHILD_ROW_COLUMNS = { nameWidth = 68, subX = 116, detailX = 156, detailWidth = 80 }
local CHILD_BAG_ROW_COLUMNS = { nameWidth = 100, subX = 146, detailX = 180, detailWidth = 56 }

---@param text table<string, unknown> borrowed text services
---@param box table<string, unknown> canonical party, target, or bag row under drawing
---@param index integer one-based row number
---@param focused boolean true when the row holds the child focus
---@param columns table<string, number> tabular columns relative to the row origin
local function drawTabularRow(text, box, index, focused, columns)
  local x, y =
    box.x, --[[@as number]]
    box.y --[[@as number]]
  drawLabel(text, (focused and CURSOR or " ") .. " " .. tostring(index) .. ".", x + 4, y + 4)
  local name = tostring(box.label or "")
  if box.enabled ~= true and box.empty ~= true then
    name = name .. " [X]"
  end
  drawLabel(text, fitText(text, name, columns.nameWidth), x + 36, y + 4)
  if type(box.sub) == "string" and box.sub ~= "" then
    drawLabel(text, tostring(box.sub), x + columns.subX, y + 4)
  end
  if type(box.detail) == "string" and box.detail ~= "" then
    drawLabel(text, fitText(text, box.detail, columns.detailWidth), x + columns.detailX, y + 4)
  end
end

-- The modal footer: Back or the forced-choice notice, bag pocket
-- stepping, and the notice or guidance caption. Wrapper children
-- (party, target, learn) own no modal footer: the native roster and
-- the retail wrapper pages carry their own chrome.
---@param text table<string, unknown> borrowed text services
---@param childPlan table<string, unknown> canonical child plan content
---@param childView table<string, unknown>? detached child view under drawing
local function drawChildFooter(text, childPlan, childView)
  -- Wrapper children own no modal footer: the native roster and the
  -- retail wrapper pages carry their own chrome.
  local kind = type(childPlan) == "table" and childPlan.kind or nil
  if kind == "party" or kind == "target" or kind == "learn" then
    return
  end
  local view = type(childView) == "table" and childView or nil
  if childPlan.hasBack == true then
    local back = childPlan.back --[[@as table<string, unknown>]]
    drawLabel(text, "BACK", back.x --[[@as number]] + 4, back.y --[[@as number]] + 4)
  elseif view ~= nil and (view.kind == "party" or view.kind == "target") then
    drawLabel(text, "No retreat!", 12, 156)
  end
  if childPlan.hasPocketNav == true then
    drawLabel(text, "<", 100, 156)
    drawLabel(text, ">", 232, 156)
  end
  if view == nil then
    return
  end
  local notice = view.notice
  if type(notice) ~= "string" or notice == "" then
    notice = BattleChildText.subtitle(view)
  end
  drawLabel(text, fitText(text, notice, 232), 12, 172)
end

-- Measures one compact label through the text service, falling back
-- to the raw width when the service carries no measure.
---@param text table<string, unknown> borrowed text services
---@param content string text under measuring
---@return number measured width
local function compactMeasure(text, content)
  if type(text.measure) == "function" then
    local ok, measured = pcall(text.measure, content)
    if ok and type(measured) == "table" and type(measured.width) == "number" then
      return measured.width
    end
  end
  return #tostring(content) * 8
end

---@param childView table<string, unknown> detached wrapper child view under lookup
---@param index integer code window index under lookup
---@return table<string, number>? pixel origin, extent, and palette bank, nil without a staged template
local function compactWindowBox(childView, index)
  local boxes = childView.windowBoxes --[[@as table<integer, table<string, number>>?]]
  local box = type(boxes) == "table" and boxes[index + 1] or nil
  if type(box) ~= "table" then
    return nil
  end
  return {
    x = box.left * 8,
    y = box.top * 8,
    w = box.width * 8,
    h = box.height * 8,
    bank = box.palette,
  }
end

-- Fills one wrapper HP bar through the staged party palette like the
-- paired painter: the retail color pair over the staged track, with
-- byte channels normalized to the host color range.
---@param graphics table<string, unknown> borrowed host graphics under drawing
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param entry table<string, unknown> projected HP bar window under drawing
---@param box table<string, number> window pixel origin, extent, and palette bank under drawing
local function drawCompactBar(graphics, view, entry, box)
  local current = tonumber(entry.current) or 0
  local max = tonumber(entry.max) or 0
  if current <= 0 or max <= 0 then
    return
  end
  local pixels = BattleScene.hpPixels(current, max)
  local colorIdx = BattleScene.hpColorIdx(pixels)
  if pixels <= 0 or colorIdx == 0 then
    return
  end
  local dark, light = 1, 2
  if colorIdx == 2 then
    dark, light = 3, 4
  elseif colorIdx == 1 then
    dark, light = 5, 6
  end
  -- The bar window fills through its own template palette bank like
  -- every wrapper text role; a box without its bank paints nothing.
  local bank = box.bank
  if type(bank) ~= "number" then
    return
  end
  local palettes = assert(view.textPalettes, "the compact wrapper borrows its staged text palettes")
  local colors = assert(palettes.party, "the compact wrapper borrows the staged party palette").colors --[[@as table[] ]]
  local function ink(slot)
    local color = assert(colors[bank * 16 + slot + 1], "party bar slots fall inside their palette bank")
    return { color.r / 255, color.g / 255, color.b / 255 }
  end
  local darkInk, lightInk = ink(dark), ink(light)
  graphics.setColor(lightInk[1], lightInk[2], lightInk[3], 1)
  graphics.rectangle("fill", box.x, box.y + 1, pixels, 1)
  graphics.setColor(darkInk[1], darkInk[2], darkInk[3], 1)
  graphics.rectangle("fill", box.x, box.y + 2, pixels, 2)
  graphics.setColor(lightInk[1], lightInk[2], lightInk[3], 1)
  graphics.rectangle("fill", box.x, box.y + 4, pixels, 1)
  graphics.setColor(1, 1, 1, 1)
end

-- Repaints one summary experience-bar track like DrawExpBar: the staged
-- per-level tile behind the filled pixels, over the 8-tile track.
-- Missing staged tiles draw nothing, leaving the empty track the page
-- raster carries.
---@param assets table<string, unknown> borrowed asset holder under drawing
---@param graphics table<string, unknown> borrowed host graphics under drawing
---@param entry table<string, unknown> projected experience-bar window under drawing
local function drawCompactExpTiles(assets, graphics, entry)
  local current = tonumber(entry.current) or 0
  local max = tonumber(entry.max) or 0
  local pixels = 0
  if max > 0 and current > 0 then
    pixels = math.floor(current * 64 / max)
    if pixels < 0 then
      pixels = 0
    elseif pixels > 64 then
      pixels = 64
    end
    if pixels == 0 then
      pixels = 1
    end
  end
  for column = 0, 7 do
    local level = pixels - column * 8
    if level < 0 then
      level = 0
    elseif level > 8 then
      level = 8
    end
    local art = assets:drawable("party:exp:" .. tostring(level))
    if art ~= nil then
      if type(art.draw) == "function" then
        art:draw(graphics, 80 + column * 8, 64)
      else
        graphics.draw(art, 80 + column * 8, 64)
      end
    end
  end
end

-- Draws one compact wrapper text role through its transcribed window:
-- single text at its origin, centered, or right-aligned; the HP/PP
-- splits print their positioned parts; embedded line breaks
-- (ability/move descriptions carry the ROM 0xE000 breaks as "\n")
-- flow to the next 16-pixel row like the retail printer. Missing
-- windows or text draw nothing.
---@param text table<string, unknown> borrowed text services
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param entry table<string, unknown> projected window content under drawing
---@param box table<string, number> window pixel origin, extent, and palette bank under drawing
---@param spec table<string, unknown> transcribed text layout behind the role
---@param graphics table<string, unknown> borrowed host graphics behind bar fills
local function drawCompactRole(text, view, entry, box, spec, graphics)
  if spec.bar == true then
    drawCompactBar(graphics, view, entry, box)
    return
  end
  if spec.parts == "hp" then
    local slash = tostring(entry.slash or "/")
    local slashWidth = compactMeasure(text, slash)
    local middle = math.floor((box.w - slashWidth) / 2)
    local current = tostring(entry.current or "")
    if current ~= "" then
      drawLabel(text, current, box.x + middle - compactMeasure(text, current), box.y)
    end
    drawLabel(text, slash, box.x + middle, box.y)
    local max = tostring(entry.max or "")
    if max ~= "" then
      drawLabel(text, max, box.x + middle + slashWidth, box.y)
    end
    return
  end
  if spec.parts == "move-pp" then
    local label = tostring(entry.label or "")
    if label ~= "" then
      drawLabel(text, label, box.x + 40, box.y + 24)
    end
    local slash = tostring(entry.slash or "/")
    local slashWidth = compactMeasure(text, slash)
    local current = tostring(entry.current or "")
    if current ~= "" then
      drawLabel(text, current, box.x + 80 - compactMeasure(text, current), box.y + 24)
    end
    drawLabel(text, slash, box.x + 80, box.y + 24)
    local max = tostring(entry.max or "")
    if max ~= "" then
      drawLabel(text, max, box.x + 80 + slashWidth, box.y + 24)
    end
    return
  end
  if spec.parts == "pp" then
    local slash = tostring(entry.slash or "/")
    local slashWidth = compactMeasure(text, slash)
    local middle = math.floor((box.w - slashWidth) / 2)
    local current = tostring(entry.current or "")
    if current ~= "" then
      drawLabel(text, current, box.x + middle - compactMeasure(text, current), box.y)
    end
    drawLabel(text, slash, box.x + middle, box.y)
    local max = tostring(entry.max or "")
    if max ~= "" then
      drawLabel(text, max, box.x + middle + slashWidth, box.y)
    end
    return
  end
  local content = tostring(entry.text or "")
  if content == "" then
    return
  end
  local baseY = box.y + (tonumber(spec.y) or 0)
  local row = 0
  for line in (content .. "\n"):gmatch("(.-)\n") do
    if line ~= "" then
      local x = box.x + (tonumber(spec.x) or 0)
      if spec.align == "center" then
        x = box.x + math.floor((box.w - compactMeasure(text, line)) / 2)
      elseif spec.align == "right" then
        x = box.x + box.w - compactMeasure(text, line)
      end
      drawLabel(text, line, x, baseY + row * 16)
    end
    row = row + 1
  end
end

-- Draws one battle summary, move-list, or move-detail wrapper page in
-- the compact modal: the staged ROM page background composites first,
-- pressed/disabled faces repaint over it, every window prints through
-- its transcribed template with the compact ink, and sprites and the
-- d-pad cursor ride their retail anchors. Missing staged art keeps
-- the fill under the existing pending path, never substitutes.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot carrying the staged text palettes
---@param childView table<string, unknown> detached wrapper child view under drawing
local function drawCompactWrapperPage(resources, view, childView)
  local graphics = assert(resources.graphics, "the compact render borrows its host graphics")
  local assets = assert(resources.assets, "the compact wrapper borrows its asset holder")
  local text = assert(resources.text, "the compact render borrows its text services")
  local page = childView.partyPage --[[@as string]]
  local artKey = BattlePartyPages.pageArtKey(page) or ("party:page/" .. page)
  local pageArt = assets:drawable(artKey)
  if pageArt ~= nil then
    if type(pageArt.draw) == "function" then
      pageArt:draw(graphics, 0, 0)
    else
      graphics.draw(pageArt, 0, 0)
    end
  end
  -- Disabled faces (single-mon prev/next, empty move slots) and the
  -- staged press dip repaint over the rest page raster.
  local function face(button, frame)
    local rects = childView.pageButtonRects --[[@as table<integer, table<string, number>>?]]
    local rect = type(rects) == "table" and rects[button] or nil
    if rect == nil then
      return
    end
    local art = assets:drawable("party:button:" .. tostring(button) .. ":" .. tostring(frame))
    if art == nil then
      return
    end
    if type(art.draw) == "function" then
      art:draw(graphics, rect.x * 8, rect.y * 8)
    else
      graphics.draw(art, rect.x * 8, rect.y * 8)
    end
  end
  if page == "mon_menu" then
    if childView.pageIsEgg == true then
      face(8, 3)
      face(10, 3)
    end
  elseif page == "summary" then
    if childView.pageMultiMon ~= true then
      face(12, 3)
      face(13, 3)
    end
  elseif page == "moves" then
    if childView.pageMultiMon ~= true then
      face(12, 3)
      face(13, 3)
    end
    local windows = childView.pageWindows --[[@as table<integer, table<string, unknown>>?]]
    local known = {}
    if type(windows) == "table" then
      for _, window in ipairs(windows) do
        local slot = type(window) == "table"
          and type(window.role) == "string"
          and tonumber(window.role:match("^move%-name:(%d+)$") or "")
        if slot ~= nil and tostring(window.text or "") ~= "" then
          known[slot] = true
        end
      end
    end
    for moveSlot = 0, 3 do
      if known[moveSlot] ~= true then
        face(14 + moveSlot, 3)
      end
    end
  elseif page == "move_detail" then
    local selected = tonumber(childView.pageMove) or 0
    face(30 + selected, 2)
  end
  local press = childView.pagePress --[[@as table<string, unknown>?]]
  if type(press) == "table" then
    local button = nil
    if page == "mon_menu" then
      button = ({ [0] = 7, [1] = 8, [2] = 10, [3] = 6 })[tonumber(press.button) or -1]
    elseif page == "summary" then
      button = ({ [0] = 12, [1] = 13, [2] = 11, [3] = 6 })[tonumber(press.button) or -1]
    elseif page == "moves" then
      button = ({ [0] = 14, [1] = 15, [2] = 16, [3] = 17, [4] = 12, [5] = 13, [6] = 9, [7] = 6 })[tonumber(press.button) or -1]
    elseif page == "move_detail" and tonumber(press.button) == 4 then
      button = 6
    elseif page == "learn_move" then
      button = ({ [0] = 23, [1] = 24, [2] = 25, [3] = 26, [4] = 27, [6] = 6 })[tonumber(press.button) or -1]
    elseif page == "forget_move" then
      button = ({ [0] = 28, [2] = 6 })[tonumber(press.button) or -1]
    end
    local frame = ({ [1] = 1, [2] = 2, [3] = 0 })[tonumber(press.phase) or 0]
    if button ~= nil and frame ~= nil then
      face(button, frame)
    end
  end
  -- Window text through the transcribed text layout with the compact
  -- ink; the sprite and cursor layers below keep their retail anchors.
  local layout = BattlePartyPages.textLayout(page)
  local windows = childView.pageWindows --[[@as table<integer, table<string, unknown>>?]]
  local byRole = {} ---@type table<string, table<string, unknown>>
  if type(windows) == "table" then
    for _, window in ipairs(windows) do
      if type(window) == "table" and type(window.role) == "string" then
        byRole[window.role] = window
      end
    end
  end
  -- The mon-menu name centers with its gender symbol like
  -- PrintMonNameCentered instead of pinning the symbol to the window
  -- edge.
  if page == "mon_menu" then
    local nameEntry = byRole["mon-name"]
    if nameEntry ~= nil then
      local box = compactWindowBox(childView, 0)
      if box ~= nil then
        local name = tostring(nameEntry.text or "")
        local genderEntry = byRole["mon-gender"]
        local symbol = type(genderEntry) == "table" and tostring(genderEntry.text or "") or ""
        local gap = symbol ~= "" and 8 or 0
        local nameWidth = compactMeasure(text, name)
        local symbolWidth = symbol ~= "" and compactMeasure(text, symbol) or 0
        local x = box.x + math.floor((box.w - nameWidth - symbolWidth - gap) / 2)
        drawLabel(text, name, x, box.y + 7)
        if symbol ~= "" then
          drawLabel(text, symbol, x + nameWidth + gap, box.y + 8)
        end
      end
    end
  end
  for role, spec in pairs(layout) do
    local entry = byRole[role]
    -- The mon-menu name block paints above as one centered unit, so
    -- the generic loop skips both halves of it.
    if entry ~= nil and not (page == "mon_menu" and (role == "mon-name" or role == "mon-gender")) then
      local box = compactWindowBox(childView, spec.window --[[@as integer]])
      if box ~= nil then
        if role == "mon-gender" then
          local symbol = tostring(entry.text or "")
          if symbol ~= "" then
            local x = box.x + box.w - compactMeasure(text, symbol)
            drawLabel(text, symbol, x, box.y)
          end
        else
          drawCompactRole(text, view, entry, box, spec, graphics)
        end
      end
    end
  end
  -- The experience bar repaints its staged tiles like DrawExpBar, and
  -- the refusal message prints over the mon menu through the message
  -- window.
  local expEntry = byRole["exp-bar"]
  if expEntry ~= nil then
    drawCompactExpTiles(assets, graphics, expEntry)
  end
  local messageEntry = byRole["message"]
  if messageEntry ~= nil then
    local message = tostring(messageEntry.text or "")
    if message ~= "" then
      local row = 0
      for line in message:gmatch("[^\n]+") do
        drawLabel(text, line, 16, 152 + row * 16)
        row = row + 1
      end
    end
  end
  -- Sprites ride their retail anchors through the established
  -- providers; corners frame the focused box while the cursor is
  -- active. Missing drawables draw nothing.
  local function drawAt(key, x, y)
    local art = assets:drawable(key)
    if art == nil then
      return
    end
    local drawX, drawY = nil, nil
    local offset = art.offset --[[@as table<string, number>?]]
    if type(offset) == "table" then
      drawX = x + (tonumber(offset.x) or 0)
      drawY = y + (tonumber(offset.y) or 0)
    else
      local width, height = 16, 16
      if type(art.getDimensions) == "function" then
        width, height = art:getDimensions()
      end
      drawX = x - math.floor(width / 2)
      drawY = y - math.floor(height / 2)
    end
    if type(art.draw) == "function" then
      art:draw(graphics, drawX, drawY)
    else
      graphics.draw(art, drawX, drawY)
    end
  end
  for _, sprite in ipairs(childView.pageSprites or {}) do
    if type(sprite) == "table" and type(sprite.kind) == "string" then
      local key = nil
      local skey = sprite.key --[[@as string?]]
      if sprite.kind == "icon" then
        key = "battle:icon:" .. tostring(sprite.key) .. ":frame:1"
      elseif sprite.kind == "mon-type" or sprite.kind == "move-type" then
        key = "battle:move-type-icon:" .. tostring(skey or ""):lower()
      elseif sprite.kind == "category" then
        key = "battle:move-category-icon:" .. tostring(skey or ""):lower()
      elseif sprite.kind == "status" then
        key = "battle:status-icon:" .. tostring(skey or ""):lower()
      elseif sprite.kind == "held-item" then
        local marker = sprite.marker == "mail" and "mail" or "item"
        key = "battle:party-held-marker:" .. marker
      elseif sprite.kind == "capsule" then
        key = "battle:party-held-marker:capsule"
      end
      if key ~= nil then
        drawAt(key, tonumber(sprite.x) or 0, tonumber(sprite.y) or 0)
      end
    end
  end
  if childView.cursorActive == true then
    local boxes = childView.pageCursorBoxes --[[@as table<integer, table<string, unknown>>?]]
    local cursor = tonumber(childView.pageCursor) or 0
    local box = type(boxes) == "table" and boxes[cursor + 1] or nil
    if type(box) == "table" then
      local cornerFrames = view.wrapperCursorFrames --[[@as table<string, table<string, unknown>>?]]
      if type(cornerFrames) ~= "table" then
        cornerFrames = view.bagCursorFrames --[[@as table<string, table<string, unknown>>?]]
      end
      local cornerTick = tonumber(view.wrapperCursorTick) or 0
      local function cornerOffset(corner)
        local staged = type(cornerFrames) == "table" and cornerFrames[corner] or nil
        local list = type(staged) == "table" and staged.frames or nil
        if type(list) ~= "table" then
          return 0, 0
        end
        local total = 0
        for _, frame in ipairs(list) do
          total = total + (tonumber(frame.duration) or 0)
        end
        if total <= 0 then
          return 0, 0
        end
        local at = cornerTick % total
        local elapsed = 0
        for _, frame in ipairs(list) do
          local duration = tonumber(frame.duration) or 0
          if duration > 0 and at < elapsed + duration then
            return tonumber(frame.x) or 0, tonumber(frame.y) or 0
          end
          elapsed = elapsed + duration
        end
        return 0, 0
      end
      local spots = {
        { key = "battle:cursor-tl", corner = "tl", x = box.left, y = box.top },
        { key = "battle:cursor-tr", corner = "tr", x = box.right, y = box.top },
        { key = "battle:cursor-bl", corner = "bl", x = box.left, y = box.bottom },
        { key = "battle:cursor-br", corner = "br", x = box.right, y = box.bottom },
      }
      for _, spot in ipairs(spots) do
        local dx, dy = cornerOffset(spot.corner)
        drawAt(spot.key, spot.x + dx, spot.y + dy)
      end
    end
  end
end

-- Draws the open child as a fullscreen 256x192 modal: the title,
-- every projected row with its focus and disabled marks, and the
-- permitted Back and pocket controls. The battlefield stays hidden
-- behind the modal while open.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content under drawing
---@param placement LayoutGeometry.Placement resolved placement of the compact pane
local function drawChildModal(resources, view, content, placement)
  local text = assert(resources.text, "the compact render borrows its text services")
  local windows = assert(resources.windows, "the compact render borrows its window services")
  local background = backgroundOf(resources)
  local childPlan = assert(content.child, "the child modal carries its plan")
  local childView = view.childView --[[@as table<string, unknown>?]]
  if type(childView) == "table" then
    if BattleRenderer.drawNativeChild(resources, childView, placement) then
      return
    end
    -- Wrapper pages paint through their retail page painter; the
    -- native roster stays hidden behind them.
    if childView.kind == "party" or childView.kind == "target" or childView.kind == "learn" then
      local page = childView.partyPage --[[@as string?]]
      if
        page == "mon_menu"
        or page == "summary"
        or page == "moves"
        or page == "move_detail"
        or page == "learn_move"
        or page == "forget_move"
      then
        drawCompactWrapperPage(resources, view, childView)
        return
      end
      return
    end
  end
  fillBox(resources.graphics, background, { x = 0, y = 0, width = 256, height = 192 })
  -- The open battle bag composites its staged retail page behind the
  -- compact rows: the SetPageBgOffset slice for the visible browser page
  -- covers the modal fill, then item icons ride their center-anchored
  -- spots through the shared atlas, then rows paint over in the compact
  -- tabular layout. Missing staged art keeps the fill under the existing
  -- pending path, never substitutes.
  if type(childView) == "table" and childView.kind == "bag" and childView.empty ~= true then
    local assets = assert(resources.assets, "the compact bag borrows its asset holder")
    local bagPage = type(childView.bagPage) == "string" and childView.bagPage or "item_list"
    local screenIndex = 2
    if bagPage == "pocket_menu" then
      screenIndex = 1
    elseif bagPage == "use_item" or bagPage == "message" then
      screenIndex = 3
    end
    local pageArt = assets:drawable("bag:screen:" .. screenIndex)
    if pageArt ~= nil then
      if type(pageArt.draw) == "function" then
        pageArt:draw(resources.graphics, 0, 0)
      else
        resources.graphics.draw(pageArt, 0, 0)
      end
    end
    for _, icon in ipairs(BattleBagPockets.iconDraws(childView.native)) do
      local iconArt = assets:drawable("battle:item-icon:" .. icon.key)
      if iconArt ~= nil then
        local width, height = 32, 32
        if type(iconArt.getDimensions) == "function" then
          width, height = iconArt:getDimensions()
        end
        local iconX = icon.x - math.floor(width / 2)
        local iconY = icon.y - math.floor(height / 2)
        if type(iconArt.draw) == "function" then
          iconArt:draw(resources.graphics, iconX, iconY)
        else
          resources.graphics.draw(iconArt, iconX, iconY)
        end
      end
    end
    -- The lesson finger and the d-pad cursor corners paint after the
    -- rows at the end of this function: both are OBJ sprites above the
    -- BG text, so painting them here would leave the row labels covering
    -- the indicator they highlight.
  end
  drawLabel(text, fitText(text, tostring(childPlan.title or ""), 200), 12, 10)
  if type(childView) == "table" then
    if childView.kind == "bag" and type(childView.stock) == "number" then
      drawLabel(text, "Stock: " .. tostring(childView.stock), 176, 10)
    end
  end
  local rows = childPlan.rows --[[@as table<integer, table<string, unknown>>?]]
  local focusId = type(childView) == "table" and childView.focusId or nil
  if type(rows) == "table" then
    local columns = childPlan.kind == "bag" and CHILD_BAG_ROW_COLUMNS or CHILD_ROW_COLUMNS
    for index, row in ipairs(rows) do
      drawTabularRow(text, row, index, focusId == row.id, columns)
    end
  end
  drawChildFooter(text, childPlan, childView)
  windows.drawApplicationFrame({ x = 8, y = 8, width = 240, height = 176 }, resources.frameKey)
  if type(childView) == "table" and childView.kind == "bag" and childView.empty ~= true then
    -- The lesson finger centers on its per-page spot while the tutorial
    -- auto-plays (battle_bag_menu.c UpdateTutorialFinger). It paints
    -- after every row label and the application frame like the retail
    -- OBJ sprite above the BG text, never under them. Missing staged
    -- art keeps the page under the existing pending path.
    local assets = assert(resources.assets, "the compact bag borrows its asset holder")
    local bagPage = type(childView.bagPage) == "string" and childView.bagPage or "item_list"
    local finger = BattleBagPockets.fingerDraw(childView.native)
    if finger ~= nil then
      local fingerArt = assets:drawable(finger.key)
      if fingerArt ~= nil then
        local width, height = 32, 32
        if type(fingerArt.getDimensions) == "function" then
          width, height = fingerArt:getDimensions()
        end
        local fingerX = finger.x - math.floor(width / 2)
        local fingerY = finger.y - math.floor(height / 2)
        if type(fingerArt.draw) == "function" then
          fingerArt:draw(resources.graphics, fingerX, fingerY)
        else
          resources.graphics.draw(fingerArt, fingerX, fingerY)
        end
      end
    end
    -- D-pad cursor corners frame the focused box while the cursor is
    -- active (BattleDpadCursor_SetRect over the page cursor boxes; set
    -- by keys, cleared by touch), exactly like the paired modal.
    -- Sprites center on the corners like the item spots. A missing
    -- staged corner draws nothing under the existing pending path,
    -- never a substitute or a text marker.
    local bagTick = view.bagCursorTick --[[@as integer?]] or 0
    for _, corner in
      ipairs(BattleBagPockets.cursorDraws(childView.native, bagPage, childView.focusId, bagTick, view.bagCursorFrames))
    do
      local cornerArt = assets:drawable(corner.key)
      if cornerArt ~= nil then
        local width, height = 32, 32
        if type(cornerArt.getDimensions) == "function" then
          width, height = cornerArt:getDimensions()
        end
        local cornerX = corner.x - math.floor(width / 2)
        local cornerY = corner.y - math.floor(height / 2)
        if type(cornerArt.draw) == "function" then
          cornerArt:draw(resources.graphics, cornerX, cornerY)
        else
          resources.graphics.draw(cornerArt, cornerX, cornerY)
        end
      end
    end
  end
end

-- The compact frame under rendering: the dock and HUD paint callbacks
-- below read it instead of closing over each frame's collaborators. The
-- render thread paints one compact frame at a time.
local renderFrame = { resources = nil, view = nil, content = nil, placement = nil }

local function drawNamingDock()
  BattleRenderer.drawNamingLane(renderFrame.resources, renderFrame.view.childView --[[@as table<string, unknown>]])
end

local function drawChildModalDock()
  drawChildModal(renderFrame.resources, renderFrame.view, renderFrame.content, renderFrame.placement)
end

local function drawCompactHudContent()
  drawCompactHud(renderFrame.resources, renderFrame.view, renderFrame.content)
end

local function drawCommandSubDock()
  drawCommandDock(renderFrame.resources, renderFrame.view, renderFrame.content)
end

local function drawMoveSubDock()
  drawMoveDock(renderFrame.resources, renderFrame.view, renderFrame.content)
end

local function drawTargetSubDock()
  drawTargetDock(renderFrame.resources, renderFrame.view, renderFrame.content)
end

local function drawTwoOptionSubDock()
  drawTwoOptionDock(renderFrame.resources, renderFrame.view, renderFrame.content)
end

local function drawNarrationWindow()
  drawNarrationDock(renderFrame.resources, renderFrame.view, renderFrame.content)
end

local FULLSCREEN_DOCK_RECT = { x = 0, y = 0, width = 256, height = 192 }
local NAMING_DOCK = { draw = drawNamingDock, rect = FULLSCREEN_DOCK_RECT }
local CHILD_MODAL_DOCK = { draw = drawChildModalDock, rect = FULLSCREEN_DOCK_RECT }
local COMMAND_SUB_DOCK = { draw = drawCommandSubDock, rect = { x = 0, y = 136, width = 256, height = 56 } }
local MOVE_SUB_DOCK = { draw = drawMoveSubDock, rect = { x = 0, y = 120, width = 256, height = 72 } }
-- The target and two-option docks take their rectangles from the frame's
-- plan content, rewritten per frame.
local TARGET_SUB_DOCK = { draw = drawTargetSubDock, rect = FULLSCREEN_DOCK_RECT }
local TWO_OPTION_SUB_DOCK = { draw = drawTwoOptionSubDock, rect = FULLSCREEN_DOCK_RECT }
local HUD_ONLY_UI = { hud = drawCompactHudContent }
local NARRATION_UI = { hud = drawCompactHudContent, window = drawNarrationWindow }

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param content table<string, unknown> canonical compact plan content
---@param placement table<string, unknown> resolved compact placement
local function renderPane(resources, view, content, placement)
  -- The capture nickname lane takes the compact pane fullscreen with
  -- the real naming screen when the snapshot and renderer travel;
  -- headless and pre-chrome paths keep the legacy naming dock instead
  -- of falling through to narration.
  local naming = view.namingScreen --[[@as table<string, unknown>?]]
  local namingRenderer = resources.namingRenderer --[[@as table<string, unknown>?]]
  if
    view.mode == "outcome"
    and type(view.childView) == "table"
    and view.childView.kind == "naming"
    and view.completionQuestion ~= true
  then
    if
      type(naming) == "table"
      and type(naming.snapshot) == "table"
      and type(naming.layout) == "table"
      and type(namingRenderer) == "table"
      and type(namingRenderer.draw) == "function"
    then
      local ok, err = pcall(namingRenderer.draw, namingRenderer, naming.snapshot, naming.layout)
      if not ok then
        error("capture naming draw failed: " .. tostring(err), 0)
      end
    else
      BattleRenderer.drawCompactDock(resources, view, NAMING_DOCK)
    end
    return
  end
  if view.mode == "child" and type(content.child) == "table" and type(view.childView) == "table" then
    -- Child modals compose through the sub engine fullscreen: the
    -- modal content owns every role it paints, never a post-composed
    -- overlay.
    BattleRenderer.drawCompactDock(resources, view, CHILD_MODAL_DOCK)
    return
  end
  -- HUD, narration and docks enter the composition as content
  -- callbacks at their planned target coordinates; nothing draws
  -- past the pass. Interactive docks compose through the sub engine
  -- inside their dock rectangle; narration rides the main window.
  local mode = view.mode
  local compactUI = HUD_ONLY_UI
  local subDock = nil
  if mode == "command" then
    subDock = COMMAND_SUB_DOCK
  elseif mode == "moves" then
    subDock = MOVE_SUB_DOCK
  elseif mode == "target" then
    subDock = TARGET_SUB_DOCK
    subDock.rect = content.dock
  elseif
    mode == "shift"
    or mode == "use-next"
    or mode == "confirm"
    or (mode == "outcome" and type(view) == "table" and view.completionQuestion == true)
  then
    subDock = TWO_OPTION_SUB_DOCK
    subDock.rect = content.twoOption.outer
  else
    compactUI = NARRATION_UI
  end
  BattleRenderer.drawPane(resources, view, BattleCompactInterface.NATIVE.id, content, placement, compactUI)
  if subDock ~= nil then
    BattleRenderer.drawCompactDock(resources, view, subDock)
  end
end

-- Draws the resolved compact plan inside its placement: the source scene
-- and battler images clipped to the scene viewport through the shared
-- battle renderer, the combatant HUDs at the plan bounds, then the mode
-- dock with background fills, text and the shared application borders.
-- Read-only like every plan render.
---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot under drawing
---@param plan table<string, unknown> resolved plan carrying the canonical content
function BattleCompactInterface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "the compact render borrows its host graphics")
  local content = assert(plan.content, "the compact plan carries its content")
  local pane = assert(plan.panes[1], "the compact plan carries its one pane")
  local placement = assert(pane.placement, "the compact pane carries its placement")
  LogicalSurface.push(graphics, placement)
  renderFrame.resources, renderFrame.view, renderFrame.content, renderFrame.placement =
    resources, view, content, placement
  renderPane(resources, view, content, placement)
  renderFrame.resources, renderFrame.view, renderFrame.content, renderFrame.placement = nil, nil, nil, nil
  graphics.pop()
end

---@param mode string controller mode under resolution
---@param requestId integer? open request identity under resolution
---@param selection string? highlighted semantic identity under resolution
---@param signature string? measurement signature under resolution
---@param view table<string, unknown>? internal semantic snapshot under resolution
---@return string stable input-geometry identity for the semantic state
local function inputKey(mode, requestId, selection, signature, view)
  local parts = { INPUT_KEY, mode, tostring(selection), tostring(requestId or 0), tostring(signature or "-") }
  if type(view) == "table" and type(view.childView) == "table" then
    local child = view.childView --[[@as table<string, unknown>]]
    parts[#parts + 1] = tostring(child.kind or "-") .. ":" .. tostring(child.focusId or "-")
    local confirmation = child.confirmation
    if type(confirmation) == "table" then
      parts[#parts + 1] = tostring(confirmation.kind or "-")
    end
  end
  return table.concat(parts, ":")
end

-- The previous compact plan and the facts behind it: a resolution under
-- the same display signature, geometry, content, and input facts shares
-- the previous read-only plan.
local planMemo = {}

---@param view table<string, unknown> internal semantic snapshot under resolution
---@return unknown, unknown, unknown child input facts behind the input key
local function childInputFacts(view)
  if type(view) ~= "table" or type(view.childView) ~= "table" then
    return nil, nil, nil
  end
  local child = view.childView --[[@as table<string, unknown>]]
  local confirmation = child.confirmation
  return child.kind, child.focusId, type(confirmation) == "table" and confirmation.kind or nil
end

---@param placement table<string, unknown> resolved compact placement
---@param frames table[] resolved outer frames
---@param view table<string, unknown> internal semantic snapshot under resolution
---@param signature string? measurement signature under resolution
---@return table<string, unknown> complete compact plan, shared and read-only
local function compactPlan(placement, frames, view, signature)
  local content = BattleCompactInterface.contentFor(view)
  local mode = type(view.mode) == "string" and view.mode or "command"
  local requestId = view.requestId --[[@as integer?]]
  local selection = type(view.selection) == "string" and view.selection or nil
  local childKind, childFocus, confirmationKind = childInputFacts(view)
  local plan = planMemo.plan
  if
    plan ~= nil
    and planMemo.placement == placement
    and planMemo.frames == frames
    and plan.content == content
    and planMemo.signature == signature
    and planMemo.mode == mode
    and planMemo.requestId == requestId
    and planMemo.selection == selection
    and planMemo.childKind == childKind
    and planMemo.childFocus == childFocus
    and planMemo.confirmationKind == confirmationKind
  then
    return plan
  end
  plan = {
    panes = { { id = BattleCompactInterface.NATIVE.id, placement = placement, interactive = true } },
    frames = frames,
    content = content,
    inputKey = inputKey(mode, requestId, selection, signature, view),
    render = BattleCompactInterface.render,
    mapInput = BattleCompactInterface.mapInput,
  }
  planMemo.plan, planMemo.placement, planMemo.frames, planMemo.signature = plan, placement, frames, signature
  planMemo.mode, planMemo.requestId, planMemo.selection = mode, requestId, selection
  planMemo.childKind, planMemo.childFocus, planMemo.confirmationKind = childKind, childFocus, confirmationKind
  return plan
end

-- The compact geometry resolved under one display signature: the fit
-- depends only on the measured display, so equal signatures share it.
local geometryMemo = {}
local NO_FRAMES = {}

-- Single-surface compact resolution: one fitted 256x192 pane through the
-- shared cover-or-frame helper. When the chosen compact composition has
-- no usable integer placement, an uncropped fractional body keeps the
-- compact family operable instead of a clipped hardcoded origin pane.
---@param context table<string, unknown> layout context carrying the measurement
---@param view table<string, unknown> internal semantic snapshot under resolution
---@return table<string, unknown> complete compact plan
function BattleCompactInterface.nativeLike(context, view)
  local measurement = context.measurement --[[@as table<string, unknown>]]
  local signature = measurement.signature
  local geometry = geometryMemo.geometry
  if geometry == nil or signature == nil or geometryMemo.signature ~= signature then
    geometry =
      ApplicationLayout.coverOrFrame(context --[[@as ApplicationLayout.Context]], BattleCompactInterface.NATIVE, {
        maxOverdraw = ZERO_CROP,
      })
    geometryMemo.geometry, geometryMemo.signature = geometry, signature
  end
  local placement = geometry.placements[BattleCompactInterface.NATIVE.id]
  if placement ~= nil then
    return compactPlan(placement, geometry.frames or NO_FRAMES, view, measurement.signature --[[@as string?]])
  end
  local emergency =
    ApplicationLayout.emergencyBody(context --[[@as ApplicationLayout.Context]], BattleCompactInterface.NATIVE)
  local fallback = emergency.placements[BattleCompactInterface.NATIVE.id]
  if fallback ~= nil then
    return compactPlan(fallback, NO_FRAMES, view, measurement.signature --[[@as string?]])
  end
  return {
    panes = {},
    frames = {},
    content = { kind = "battle", tooSmall = true },
    inputKey = INPUT_KEY .. "-inactive",
    render = BattleCompactInterface.render,
    mapInput = BattleCompactInterface.mapInput,
  }
end

-- Pair-too-small compact fallback: when a paired composition cannot fit,
-- the same compact pane resolves instead of a clipped battle.
BattleCompactInterface.fallback = BattleCompactInterface.nativeLike

return BattleCompactInterface
