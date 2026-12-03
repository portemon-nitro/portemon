-- Paired battle plans over the shared application layout. DualDisplay
-- puts the battlefield detail pane on the world surface and interaction
-- on auxiliary; wide pairs them side by side and tall stacks them
-- through the existing helpers at one common integer scale with no
-- synthetic gap. A pair that cannot fit at 1x takes the compact
-- single-pane plan instead of a squeezed battle, and near-square single
-- surfaces resolve the compact pane directly. Battles are never
-- outside-dismissible: presses outside every control map to nothing.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local NamingScreenLayout = require("libs.hgss.src.ui.NamingScreenLayout")
local BattleBagPockets = require("game.hgss.src.battle.BattleBagPockets")
local BattleMenuRegions = require("game.hgss.src.battle.BattleMenuRegions")

-- The capture-nickname naming lane stays on the outcome mode while the
-- centered specimen owns the detail pane: the child view names the
-- naming keyboard while the question predicate is already false. Input
-- and paint own that lane ahead of the shared dialogue fallback so a
-- Yes answer actually opens an operable keyboard instead of an empty
-- modal behind dialogue taps.
---@param view table<string, unknown> internal semantic snapshot under testing
---@return boolean naming true while the outcome naming lane owns input and paint
local function isNamingLane(view)
  return type(view) == "table"
    and view.mode == "outcome"
    and type(view.childView) == "table"
    and view.childView.kind == "naming"
    and view.completionQuestion ~= true
end

-- Maps one naming-lane pointer to the native controller edges through
-- the published canonical naming layout when the snapshot carries one,
-- falling back to the freshly computed canonical layout on
-- headless/pre-chrome paths: activation stays on downs, cancellation
-- stays mute, and taps outside every cell map to nothing instead of
-- acknowledging battle dialogue.
---@param view table<string, unknown> internal semantic snapshot carrying the naming snapshot
---@param event table<string, unknown> session-inverted logical input under mapping
---@return table<string, unknown>? semantic naming input, nil when naming ignores it
local function mapNamingPointer(view, event)
  local eventType = event.type
  if eventType == "pointer_cancel" then
    return { type = "pointer_cancel", pointerId = event.pointerId }
  end
  if eventType ~= "pointer_down" or event.outside == true then
    return nil
  end
  local x, y = event.x, event.y
  if type(x) ~= "number" or type(y) ~= "number" then
    return nil
  end
  local naming = type(view) == "table" and view.namingScreen or nil
  local layout = type(naming) == "table" and naming.layout or nil
  if type(layout) ~= "table" then
    layout = NamingScreenLayout.compute({ x = 0, y = 0, width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT })
  end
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
  return nil
end

---@class BattleScreenInterface
local BattleScreenInterface = {}

local DETAIL_NATIVE = { id = "detail", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local CONTENT_NATIVE = { id = "interaction", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local INPUT_KEY = "battle"

---@param regions table<string, unknown>[] half-open logical hit regions
---@param x number logical horizontal position under test
---@param y number logical vertical position under test
---@return table<string, unknown>? hit region, nil outside every region
local function hitRegion(regions, x, y)
  for _, region in ipairs(regions) do
    local box = region --[[@as table<string, unknown>]]
    local rx = box.x --[[@as number]]
    local ry = box.y --[[@as number]]
    local rw = box.w --[[@as number]]
    local rh = box.h --[[@as number]]
    if x >= rx and x < rx + rw and y >= ry and y < ry + rh then
      return box
    end
  end
  return nil
end

-- Retail bag hit regions behind the current browser page resolve
-- through the shared transcribed hitbox order (BattleBagPockets); unknown
-- pages fall back to no regions rather than inventing geometry.
---@param child table<string, unknown> detached bag child view under mapping
---@return table<integer, table<string, unknown>>? child hit regions, nil while the page is unknown
local function retailBagHitRegions(child)
  local page = type(child.bagPage) == "string" and child.bagPage or "item_list"
  return BattleBagPockets.hitRegions(page)
end

-- Battle child hit regions inside one 256x192 interaction surface.
-- Bag regions follow the retail hitbox order above so paint and taps
-- agree with the decomp geometry; party rows keep the paired modal
-- paint geometry (bag pocket stepping is retired: pockets change through
-- the pocket menu). Footer controls expose Back.
---@param child table<string, unknown>? detached child view under mapping
---@return table<integer, table<string, unknown>>? child hit regions, nil while the child is not interactive
local function childRegions(child)
  if type(child) ~= "table" or child.interactive ~= true then
    return nil
  end
  -- The evolution learn menu tests its source rectangles against the
  -- full lower-screen touch point itself.
  if child.kind == "evolution" then
    local presentation = child.presentation --[[@as table<string, unknown>?]]
    if type(presentation) == "table" and type(presentation.learnMenu) == "table" then
      return { { id = "native", x = 0, y = 0, w = 256, h = 192 } }
    end
    return nil
  end
  local native = child.native --[[@as table<string, unknown>?]]
  -- The native roster resolves through the full-surface native tap:
  -- wrapper pages own their transcribed hitbox regions instead, since
  -- the child answers wrapper taps by stable identity, not coordinates.
  local wrapperPage = type(child.partyPage) == "string" and child.partyPage or nil
  local isWrapper = wrapperPage == "mon_menu"
    or wrapperPage == "summary"
    or wrapperPage == "moves"
    or wrapperPage == "move_detail"
    or wrapperPage == "learn_move"
    or wrapperPage == "forget_move"
  if
    not isWrapper
    and (child.kind == "bag" or child.kind == "party" or child.kind == "target")
    and type(native) == "table"
    and type(native.layout) == "table"
  then
    return { { id = "native", x = 0, y = 0, w = 256, h = 192 } }
  end
  if child.kind == "bag" and child.empty ~= true then
    return retailBagHitRegions(child)
  end
  -- Wrapper pages resolve through their transcribed hitbox regions
  -- with the shared cancel rect; without resolved regions taps name
  -- nothing instead of inventing modal rows.
  if isWrapper then
    local regions = child.pageRegions --[[@as table<integer, table<string, unknown>>?]]
    if type(regions) ~= "table" then
      return nil
    end
    return regions
  end
  -- The native renderer paints the roster through the staged layout,
  -- so list taps ride the native hit path alone: without it taps name
  -- nothing instead of inventing modal rows.
  if child.kind == "party" or child.kind == "target" then
    return nil
  end
  local regions = {}
  local rows = child.rows --[[@as table<integer, table<string, unknown>>?]]
  if type(rows) == "table" then
    for index, row in ipairs(rows) do
      if index <= 6 then
        local box = row --[[@as table<string, unknown>]]
        if box.empty ~= true and type(box.id) == "string" then
          regions[#regions + 1] = { id = box.id, x = 8, y = 32 + (index - 1) * 20, w = 240, h = 20 }
        end
      end
    end
  end
  if child.cancellable == true then
    regions[#regions + 1] = { id = "back", x = 8, y = 152, w = 80, h = 40 }
  end
  return regions
end

-- Narration and outcome share one full-surface dialogue tap region:
-- any tap on the interactive surface carries confirm semantics,
-- while outside presses still map to nothing and never dismiss.
local DIALOGUE_REGION = { id = "dialogue", x = 0, y = 0, w = 256, h = 192 }

---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> internal semantic snapshot carrying the mode scope
---@return table<string, unknown>? semantic battle input, nil when the battle ignores it
local function mapDialogue(event, view)
  local eventType = event.type
  local mode = view.mode --[[@as string]]
  if eventType == "pointer_down" and event.outside == true then
    return nil
  end
  if eventType == "pointer_down" and type(event.x) == "number" and type(event.y) == "number" then
    local hit = hitRegion({ DIALOGUE_REGION }, event.x --[[@as number]], event.y --[[@as number]])
    if hit == nil then
      return nil
    end
    return { type = "battle_press", control = { scope = mode, id = "dialogue" }, pointerId = event.pointerId }
  end
  if eventType == "pointer_move" and type(event.x) == "number" and type(event.y) == "number" then
    local hit = hitRegion({ DIALOGUE_REGION }, event.x --[[@as number]], event.y --[[@as number]])
    local control = nil
    if hit ~= nil then
      control = { scope = mode, id = "dialogue" }
    end
    return { type = "battle_slide", control = control, pointerId = event.pointerId }
  end
  if eventType == "pointer_up" and type(event.x) == "number" and type(event.y) == "number" then
    local hit = hitRegion({ DIALOGUE_REGION }, event.x --[[@as number]], event.y --[[@as number]])
    local control = nil
    if hit ~= nil then
      control = { scope = mode, id = "dialogue" }
    end
    return { type = "battle_activate", control = control, pointerId = event.pointerId }
  end
  if eventType == "pointer_cancel" then
    return { type = "pointer_cancel", pointerId = event.pointerId }
  end
  if eventType == "confirm" or eventType == "cancel" then
    return { type = eventType, source = event.source }
  end
  if eventType == "navigate" then
    return { type = "navigate", direction = event.direction, pointerId = event.pointerId }
  end
  return nil
end

-- Narration owns input exactly when the timeline shows it: the
-- menu-owned narration and outcome modes always do, while the
-- resolution and intro modes do only while a message or stat window
-- is up, so settled surfaces claim no tap.
---@param view table<string, unknown> internal semantic snapshot under mapping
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

---@param event table<string, unknown> session-inverted logical input
---@param regions table<string, unknown>[] active child hit regions
---@return table<string, unknown>? semantic battle input, nil when the battle ignores it
local function mapChildPointer(event, regions)
  local eventType = event.type
  if eventType == "pointer_down" and event.outside == true then
    return nil
  end
  if eventType == "pointer_down" and type(event.x) == "number" and type(event.y) == "number" then
    local region = hitRegion(regions, event.x --[[@as number]], event.y --[[@as number]])
    if region == nil then
      return nil
    end
    return {
      type = "child_press",
      control = { scope = "child", id = region.id },
      pointerId = event.pointerId,
      x = event.x,
      y = event.y,
    }
  end
  if eventType == "pointer_move" and type(event.x) == "number" and type(event.y) == "number" then
    local region = hitRegion(regions, event.x --[[@as number]], event.y --[[@as number]])
    local control = nil
    if region ~= nil then
      control = { scope = "child", id = region.id }
    end
    return { type = "child_slide", control = control, pointerId = event.pointerId }
  end
  if eventType == "pointer_up" and type(event.x) == "number" and type(event.y) == "number" then
    local region = hitRegion(regions, event.x --[[@as number]], event.y --[[@as number]])
    local control = nil
    if region ~= nil then
      control = { scope = "child", id = region.id }
    end
    return { type = "child_activate", control = control, pointerId = event.pointerId, x = event.x, y = event.y }
  end
  if eventType == "pointer_cancel" then
    return { type = "child_cancel", pointerId = event.pointerId }
  end
  if eventType == "confirm" or eventType == "cancel" then
    return { type = eventType }
  end
  if eventType == "navigate" then
    return { type = "navigate", direction = event.direction, pointerId = event.pointerId }
  end
  return nil
end

---@param view table<string, unknown> internal semantic snapshot under mapping
---@return table<string, unknown>[] hit regions for the projected targets with the cancel strip
local function targetRegions(view)
  local candidates = view.targetCandidates --[[@as table<integer, table<string, unknown>>?]]
  local sourceRegions = assert(BattleMenuRegions.forLayout("target"), "the native target layout has source regions")
  if type(candidates) ~= "table" then
    return sourceRegions
  end
  local enabled = {}
  for _, candidate in ipairs(candidates) do
    if type(candidate) == "table" and candidate.enabled == true and type(candidate.id) == "string" then
      enabled[candidate.id] = true
    end
  end
  local regions = {}
  for _, region in ipairs(sourceRegions) do
    if region.id == "cancel" or enabled[region.id] == true then
      regions[#regions + 1] = region
    end
  end
  return regions
end

---@param view table<string, unknown> internal semantic snapshot under mapping
---@return table<integer, table<string, unknown>>? active hit regions, nil while no layout owns input
local function regionsFor(view)
  local mode = view.mode
  if mode == "command" then
    return BattleMenuRegions.forLayout("command")
  elseif mode == "moves" then
    return BattleMenuRegions.forLayout("moves")
  elseif mode == "target" then
    return targetRegions(view)
  elseif mode == "child" then
    return childRegions(view.childView --[[@as table<string, unknown>?]])
  elseif mode == "shift" or mode == "use-next" or mode == "confirm" then
    -- The held Shift offer, the wild replacement offer, and the learn
    -- asking questions answer through the source Yes/No planes behind
    -- their staged questions.
    return BattleMenuRegions.forLayout("two-option")
  elseif mode == "outcome" and view.completionQuestion == true then
    -- The capture-nickname Yes/No question answers through the source
    -- two-option planes while the outcome narration holds its prompt.
    return BattleMenuRegions.forLayout("two-option")
  end
  return nil
end

---@param view table<string, unknown>
---@return string layout scope behind the current mode
local function scopeFor(view)
  local mode = view.mode
  if mode == "moves" then
    return "moves"
  elseif mode == "target" then
    return "target"
  elseif mode == "shift" or mode == "use-next" or mode == "confirm" then
    return "two-option"
  elseif mode == "outcome" and view.completionQuestion == true then
    return "two-option"
  end
  return "command"
end

-- Prompt answers keep their own input scope while drawing the shared
-- source two-option planes: each offer settles through its own mode.
---@param view table<string, unknown>
---@return string input scope behind the current mode
local function inputScopeFor(view)
  local mode = view.mode
  if mode == "outcome" and view.completionQuestion == true then
    return "two-option"
  end
  if mode == "shift" or mode == "use-next" or mode == "confirm" then
    return mode --[[@as string]]
  end
  return scopeFor(view)
end

---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> internal semantic snapshot carrying the mode scope
---@param regions table<string, unknown>[] active hit regions
---@return table<string, unknown>? semantic battle input, nil when the battle ignores it
local function mapPointer(event, view, regions)
  local eventType = event.type
  if eventType == "pointer_down" and event.outside == true then
    return nil
  end
  if eventType == "pointer_down" and type(event.x) == "number" and type(event.y) == "number" then
    local region = hitRegion(regions, event.x --[[@as number]], event.y --[[@as number]])
    if region == nil then
      return nil
    end
    return {
      type = "battle_press",
      control = { scope = inputScopeFor(view), id = region.id },
      pointerId = event.pointerId,
    }
  end
  if eventType == "pointer_move" and type(event.x) == "number" and type(event.y) == "number" then
    local region = hitRegion(regions, event.x --[[@as number]], event.y --[[@as number]])
    local control = nil
    if region ~= nil then
      control = { scope = inputScopeFor(view), id = region.id }
    end
    return { type = "battle_slide", control = control, pointerId = event.pointerId }
  end
  if eventType == "pointer_up" and type(event.x) == "number" and type(event.y) == "number" then
    local region = hitRegion(regions, event.x --[[@as number]], event.y --[[@as number]])
    local control = nil
    if region ~= nil then
      control = { scope = inputScopeFor(view), id = region.id }
    end
    return { type = "battle_activate", control = control, pointerId = event.pointerId }
  end
  if eventType == "pointer_cancel" then
    return { type = "pointer_cancel", pointerId = event.pointerId }
  end
  if eventType == "confirm" or eventType == "cancel" then
    return { type = eventType }
  end
  if eventType == "navigate" then
    return { type = "navigate", direction = event.direction, pointerId = event.pointerId }
  end
  return nil
end

---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> internal semantic snapshot
---@param plan ApplicationPlan resolved plan carrying the canonical content
---@return table<string, unknown>? semantic battle input, nil when the battle ignores it
local function mapBattleInput(event, view, plan)
  local content = plan.content --[[@as table<string, unknown>]]
  if content.tooSmall == true or content.pendingAdapter == true then
    return nil
  end
  if content.compact == true then
    local BattleCompactInterface = require("game.hgss.src.battle.BattleCompactInterface")
    return BattleCompactInterface.mapInput(event, view, plan)
  end
  local regions = regionsFor(view)
  if view.mode == "child" then
    if regions == nil then
      if event.type == "pointer_cancel" then
        return { type = "child_cancel", pointerId = event.pointerId }
      end
      return nil
    end
    return mapChildPointer(event, regions)
  end
  if view.mode == "narration" or view.mode == "outcome" then
    if view.mode == "outcome" and view.completionQuestion == true and regions ~= nil then
      -- Pointer taps answer the nickname Yes/No directly through the
      -- two-option regions; keys keep the shared toggle-plus-confirm
      -- edges below. Dialogue taps would only acknowledge settled text.
      return mapPointer(event, view, regions)
    end
    -- The open naming lane owns its semantic edges ahead of the battle
    -- handlers: text, keyboard cells/controls, and the shared keys
    -- travel to the native controller instead of the dialogue tap.
    if isNamingLane(view) then
      local naming = mapNamingPointer(view, event)
      if naming ~= nil then
        return naming
      end
      if
        event.type == "confirm"
        or event.type == "cancel"
        or event.type == "navigate"
        or event.type == "text"
        or event.type == "name_cell"
        or event.type == "name_control"
        or event.type == "pointer_cancel"
      then
        return {
          type = event.type,
          text = event.text,
          row = event.row,
          column = event.column,
          id = event.id,
          direction = event.direction,
          pointerId = event.pointerId,
        }
      end
      return nil
    end
    return mapDialogue(event, view)
  end
  if (view.mode == "awaiting_resolution" or view.mode == "intro") and hasDialogue(view) then
    -- Resolution and intro narration own the same full-surface dialogue
    -- tap as the menu-owned narration modes, so a tap acknowledges the
    -- shown message or stat window while the timeline plays.
    return mapDialogue(event, view)
  end
  if regions == nil then
    if event.type == "pointer_cancel" then
      return { type = "pointer_cancel", pointerId = event.pointerId }
    end
    return nil
  end
  return mapPointer(event, view, regions)
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> internal semantic snapshot
---@param plan ApplicationPlan
local function renderBattle(resources, view, plan)
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local graphics = assert(resources.graphics, "the battle render borrows its host graphics")
  local panes = assert(plan.panes, "the battle plan carries its panes")
  for _, pane in ipairs(panes) do
    local placement = assert(pane.placement, "battle panes carry placements")
    LogicalSurface.draw(graphics, placement, function()
      BattleRenderer.drawPane(resources, view, pane.id --[[@as string]], plan.content, placement)
    end)
  end
end

---@return nil
local function noopRender(_, _, _) end

---@return nil
local function noopMap(_, _, _)
  return nil
end

---@param kind table<string, unknown> canonical content marking the inactive reason
---@return ApplicationPlan valid inactive plan: no panes, no targets, cancellation still deliverable
local function inactivePlan(kind)
  return {
    panes = {},
    frames = {},
    content = kind,
    inputKey = INPUT_KEY .. "-inactive",
    render = noopRender,
    mapInput = noopMap,
  }
end

---@param mode string controller mode under resolution
---@param requestId integer? open request identity under resolution
---@param signature string? measurement signature under resolution
---@param view table<string, unknown>? internal semantic snapshot under resolution
---@return string stable input-geometry identity for the semantic state
local function inputKey(mode, requestId, signature, view)
  local parts = { INPUT_KEY, mode, tostring(requestId or 0), tostring(signature or "-") }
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

-- Binds no manifest: battle regions are fixed source geometry and the
-- per-case override replaces whole render/input pairs through the
-- session. Returns the default resolver set.
---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>
function BattleScreenInterface.defaults()
  ---@param panes table[] resolved panes
  ---@param frames table[] resolved outer frames
  ---@param view table<string, unknown> internal semantic snapshot
  ---@param signature string? measurement signature
  ---@return ApplicationPlan
  local function battlePlan(panes, frames, view, signature)
    return {
      panes = panes,
      frames = frames,
      content = { kind = "battle", layout = scopeFor(view), armed = view.armed },
      inputKey = inputKey(view.mode --[[@as string]], view.requestId --[[@as integer]], signature, view),
      render = renderBattle,
      mapInput = mapBattleInput,
    }
  end

  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@param horizontal boolean true for side-by-side pairs, false for stacked pairs
  ---@return ApplicationPlan
  local function paired(context, view, horizontal)
    local geometry
    if horizontal then
      geometry = ApplicationLayout.sideBySide(context, DETAIL_NATIVE, CONTENT_NATIVE)
    else
      geometry = ApplicationLayout.stacked(context, DETAIL_NATIVE, CONTENT_NATIVE)
    end
    -- A pair that cannot fit at 1x takes the compact pane instead of a
    -- squeezed battle; the compact fallback owns the tiny host.
    local BattleCompactInterface = require("game.hgss.src.battle.BattleCompactInterface")
    if geometry == nil then
      return BattleCompactInterface.fallback(context, view)
    end
    local detail = geometry.placements[DETAIL_NATIVE.id]
    local interaction = geometry.placements[CONTENT_NATIVE.id]
    if detail == nil or interaction == nil then
      return BattleCompactInterface.fallback(context, view)
    end
    return battlePlan({
      { id = DETAIL_NATIVE.id, placement = detail, interactive = false },
      { id = CONTENT_NATIVE.id, placement = interaction, interactive = true },
    }, geometry.frames or {}, view, context.measurement.signature)
  end

  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function dualDisplay(context, view)
    local geometry = ApplicationLayout.nativeDual(context, DETAIL_NATIVE, CONTENT_NATIVE, {})
    local detail = geometry.placements[DETAIL_NATIVE.id]
    local interaction = geometry.placements[CONTENT_NATIVE.id]
    if detail == nil or interaction == nil then
      return inactivePlan({ kind = "battle", tooSmall = true })
    end
    return battlePlan({
      { id = DETAIL_NATIVE.id, placement = detail, interactive = false },
      { id = CONTENT_NATIVE.id, placement = interaction, interactive = true },
    }, geometry.frames or {}, view, context.measurement.signature)
  end

  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function nativeLike(context, view)
    -- Single-surface native-like resolves the compact single pane.
    local BattleCompactInterface = require("game.hgss.src.battle.BattleCompactInterface")
    return BattleCompactInterface.nativeLike(context, view)
  end

  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function wideCase(context, view)
    return paired(context, view, true)
  end

  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function tallCase(context, view)
    return paired(context, view, false)
  end

  return {
    dualDisplay = dualDisplay,
    nativeLike = nativeLike,
    wide = wideCase,
    tall = tallCase,
  }
end

return BattleScreenInterface
