-- Paired source-plan geometry for the four PC Storage modes.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local MenuSurface = require("libs.ui.src.MenuSurface")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageGrid = require("libs.hgss.src.ui.PcStorageGrid")

local StorageInterface = {}
local UPPER = { id = "upper", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local LOWER = { id = "lower", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }

local function geometry(view)
  local mode = assert(view.mode, "Storage plans carry the retail mode")
  assert(mode >= 0 and mode <= 3, "Storage plans use one of four retail modes")
  local modeGeometry = {
    mode = mode,
    party = view.tray ~= "closed" and {
      x = PcStorageGeometry.PARTY_TRAY_ORIGINS[view.tray].x,
      y = PcStorageGeometry.PARTY_TRAY_ORIGINS[view.tray].y,
      columns = 2,
      rows = 3,
    } or nil,
    box = {
      x = PcStorageGeometry.boxSlotRect(0).x,
      y = PcStorageGeometry.boxSlotRect(0).y,
      columns = PcStorageGeometry.BOX_COLUMNS,
      rows = PcStorageGeometry.BOX_ROWS,
    },
    carry = mode == 2,
    item = mode == 3,
  }
  local slots = {}
  local visibleParty = {}
  local layout = view.boxTray ~= nil and view.boxTray.mode == "box" and "tray"
    or view.boxTray ~= nil and view.boxTray.mode == "deposit" and "depositBox"
    or PcStorageGrid.browseLayout(view.mode, view.tray ~= "closed")
  for _, node in ipairs(PcStorageGrid.layout(layout)) do
    if node.kind == "box" then
      local mon = view.boxSlots and view.boxSlots[node.index + 1]
      slots[#slots + 1] = {
        rect = assert(node.hit),
        target = { kind = "box", slot = node.index },
        occupied = type(mon) == "table",
      }
    end
  end
  local partyLayout
  if view.boxTray == nil or view.boxTray.mode ~= "deposit" then
    if view.tray == "left" then
      partyLayout = view.mode == 0 and "deposit" or view.mode == 3 and "itemParty" or "moveParty"
    elseif view.tray == "right" then
      partyLayout = "tray"
    end
  end
  if partyLayout ~= nil then
    for _, node in ipairs(PcStorageGrid.layout(partyLayout)) do
      if node.kind == "party" then
        local mon = view.party and view.party[node.index + 1]
        visibleParty[#visibleParty + 1] = {
          rect = assert(node.hit),
          target = { kind = "party", slot = node.index },
          occupied = type(mon) == "table",
        }
      end
    end
  end
  local editorChoices = {}
  local editor = view.editor
  if editor ~= nil and editor.kind == "markings" then
    for bit = 0, 5 do
      editorChoices[#editorChoices + 1] = {
        rect = PcStorageGeometry.markingRect(bit),
        target = { type = "marking_choice", id = bit },
      }
    end
  elseif editor ~= nil and editor.kind == "wallpaper" then
    local pageStart = editor.selected - editor.selected % PcStorageGeometry.WALLPAPER_PAGE_SIZE
    for slot = 0, PcStorageGeometry.WALLPAPER_PAGE_SIZE - 1 do
      editorChoices[#editorChoices + 1] = {
        rect = PcStorageGeometry.wallpaperSlotRect(slot),
        target = { type = "wallpaper_choice", id = pageStart + slot },
      }
    end
    editorChoices[#editorChoices + 1] =
      { rect = PcStorageGeometry.WALLPAPER_ARROW_RECTS.left, target = { type = "wallpaper_page", delta = -1 } }
    editorChoices[#editorChoices + 1] =
      { rect = PcStorageGeometry.WALLPAPER_ARROW_RECTS.right, target = { type = "wallpaper_page", delta = 1 } }
    editorChoices[#editorChoices + 1] =
      { rect = PcStorageGeometry.WALLPAPER_CONFIRM_RECT, target = { type = "submit" } }
    editorChoices[#editorChoices + 1] = { rect = PcStorageGeometry.WALLPAPER_CANCEL_RECT, target = { type = "cancel" } }
  end
  -- Deposit mode only hit-tests the party tray until a deposit asks where;
  -- the open deposit selector replaces the box grid with its thumbnail row.
  -- The Move/Item box tray keeps the grid live behind its strip so a stylus
  -- can drag a mon out of a box and onto a thumbnail.
  local boxTouchable = editor == nil
    and (view.boxTray == nil or view.boxTray.mode == "box")
    and (view.mode ~= 0 or view.carry ~= nil)
  local menuButtons, controls = {}, {}
  if editor == nil and view.menu ~= nil then
    local count = #view.menu.actions
    for index, action in ipairs(view.menu.actions) do
      menuButtons[#menuButtons + 1] = {
        rect = PcStorageGeometry.actionButtonRect(count, index - 1),
        target = { type = "action", action = action },
      }
    end
  end
  if view.message ~= nil and view.message.yesNo then
    controls[#controls + 1] = { rect = PcStorageGeometry.YES_RECT, target = { type = "confirm" } }
    controls[#controls + 1] = { rect = PcStorageGeometry.NO_RECT, target = { type = "cancel" } }
  end
  for _, button in ipairs(PcStorageGeometry.bottomButtons(view)) do
    controls[#controls + 1] = { rect = button.rect, target = button.target }
  end
  local panelLabel = PcStorageGeometry.partyPanelLabel(view)
  if panelLabel ~= nil then
    controls[#controls + 1] = { rect = panelLabel.hit, target = panelLabel.target }
  end
  if view.boxTray ~= nil then
    local deposit = view.boxTray.mode == "deposit"
    for column = 0, PcStorageGeometry.TRAY_PAGE_SIZE - 1 do
      controls[#controls + 1] = {
        rect = PcStorageGeometry.trayDropRect(column, deposit),
        target = { type = "box_tray_select", column = column },
      }
    end
    local trayLayout = deposit and "depositBox" or "tray"
    local prevNode = deposit and 6 or 43
    local nextNode = deposit and 7 or 44
    local holding = view.carry ~= nil and view.carry.holding == true
    if not holding or deposit then
      controls[#controls + 1] = {
        rect = assert(PcStorageGrid.node(trayLayout, prevNode).hit),
        target = { type = "box_tray_page", delta = -1 },
      }
      controls[#controls + 1] = {
        rect = assert(PcStorageGrid.node(trayLayout, nextNode).hit),
        target = { type = "box_tray_page", delta = 1 },
      }
    end
    if deposit then
      controls[#controls + 1] = {
        rect = PcStorageGeometry.DEPOSIT_CONFIRM_RECT,
        target = { type = "confirm" },
      }
    elseif view.boxTray.changeBox then
      controls[#controls + 1] = {
        rect = PcStorageGeometry.TRAY_CHANGE_BOX_RECT,
        target = { type = "box_tray_change" },
      }
    end
    controls[#controls + 1] = {
      rect = { x = 192, y = 168, width = 64, height = 24 },
      target = { type = "box_tray_cancel" },
    }
  end
  if editor == nil then
    local browseControlsVisible = view.carry == nil
      and view.menu == nil
      and view.boxTray == nil
      and view.tray == "closed"
      and view.transferSide == nil
    if browseControlsVisible then
      controls[#controls + 1] = { rect = PcStorageGeometry.BOX_TITLE_RECT, target = { type = "box_title" } }
    end
    -- The box menu's CHANGE BOX title answers touch while the Wallpaper /
    -- Name pair is open: the strip shares window 0x29 with the box-menu
    -- title plate.
    if view.menu ~= nil and view.menu.address == nil and view.boxTray ~= nil and view.boxTray.mode == "box" then
      controls[#controls + 1] = { rect = PcStorageGeometry.BOX_MENU_TITLE_RECT, target = { type = "box_menu_title" } }
    end
    if browseControlsVisible and view.message == nil then
      controls[#controls + 1] = { rect = PcStorageGeometry.BOX_ARROW_RECTS.left, target = { type = "box_prev" } }
      controls[#controls + 1] = { rect = PcStorageGeometry.BOX_ARROW_RECTS.right, target = { type = "box_next" } }
    end
  end
  return modeGeometry,
    {
      boxSlots = boxTouchable and slots or {},
      partySlots = editor == nil and visibleParty or {},
      editorChoices = editorChoices,
      menuButtons = menuButtons,
      controls = controls,
    }
end

local function noRender() end

local function noMap() end

local function within(rect, x, y)
  return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
end

local function mapInput(event, _, plan)
  if event.type == "pointer_move" or event.type == "pointer_up" then
    if plan.content.editor ~= nil then
      -- Editors are tap-only; a captured drag never becomes one of their
      -- inputs.
      return nil
    end
    -- The session delivers these only to the pane whose content press it
    -- captured, in pane-local coordinates; the screen owns the drag state and
    -- resolves the drop from the last held point.
    return {
      type = event.type == "pointer_move" and "storage_drag_move" or "storage_drag_release",
      pointerId = event.pointerId,
      x = event.x,
      y = event.y,
    }
  end
  if event.type == "pointer_scroll" then
    return nil
  end
  if event.type ~= "pointer_down" then
    return event
  end
  for _, hit in ipairs(plan.content.hitRegions.editorChoices) do
    local rect = hit.rect
    if event.x >= rect.x and event.x < rect.x + rect.width and event.y >= rect.y and event.y < rect.y + rect.height then
      return hit.target
    end
  end
  for _, hit in ipairs(plan.content.hitRegions.menuButtons) do
    local rect = hit.rect
    if event.x >= rect.x and event.x < rect.x + rect.width and event.y >= rect.y and event.y < rect.y + rect.height then
      return hit.target
    end
  end
  for _, hit in ipairs(plan.content.hitRegions.controls) do
    local rect = hit.rect
    if event.x >= rect.x and event.x < rect.x + rect.width and event.y >= rect.y and event.y < rect.y + rect.height then
      return hit.target
    end
  end
  -- The visible party panel owns overlapping hit space above the box
  -- grid. In the Move slice that precedence is the admitted plan's
  -- scoped input order (party group above box group), decided once at
  -- build; hit admission reads the same snapshot paint does.
  local menuPlan = plan.content.menuPlan
  if menuPlan ~= nil then
    local hit = MenuSurface.hitTest(menuPlan --[[@as MenuSurface.Plan]], event.x, event.y)
    if hit ~= nil then
      local action = hit.action
      local target = { kind = action.domain, slot = action.slot }
      if action.occupied == true or plan.content.modeGeometry.carry then
        return {
          type = "storage_touch",
          target = target,
          pointerId = event.pointerId,
          x = event.x,
          y = event.y,
        }
      end
      return { type = "storage_target", target = target }
    end
  else
    for _, hitRegion in ipairs(plan.content.hitRegions.partySlots) do
      if within(hitRegion.rect, event.x, event.y) then
        if hitRegion.occupied or plan.content.modeGeometry.carry then
          return {
            type = "storage_touch",
            target = hitRegion.target,
            pointerId = event.pointerId,
            x = event.x,
            y = event.y,
          }
        end
        return { type = "storage_target", target = hitRegion.target }
      end
    end
    for _, hitRegion in ipairs(plan.content.hitRegions.boxSlots) do
      if within(hitRegion.rect, event.x, event.y) then
        if plan.content.modeGeometry.carry then
          return {
            type = "storage_touch",
            target = hitRegion.target,
            pointerId = event.pointerId,
            x = event.x,
            y = event.y,
          }
        end
        -- An occupied custody cell starts the source drag on touch-down; an
        -- empty cell only places the cursor.
        if hitRegion.occupied then
          return {
            type = "storage_touch",
            target = hitRegion.target,
            pointerId = event.pointerId,
            x = event.x,
            y = event.y,
          }
        end
        return { type = "storage_target", target = hitRegion.target }
      end
    end
  end
  if event.outside == true then
    return { type = "cancel" }
  end
  return nil
end

local function renderPlan(resources, snapshot, resolved)
  local renderer = assert(resources.storageRenderer, "Storage rendering borrows its renderer")
  local animated = renderer:stepAnimation(snapshot)
  if animated.transferComplete and type(snapshot.onTransferComplete) == "function" then
    snapshot.onTransferComplete()
  end
  for _, pane in ipairs(resolved.panes) do
    renderer:drawPane(snapshot, resources, pane.id, pane.placement, animated)
  end
end

local function plan(manifest, panes, frames, view)
  local modeGeometry, hitRegions = geometry(view)
  return {
    panes = panes,
    frames = frames or {},
    content = {
      mode = view.mode,
      wallpaperMap = manifest.storage.geometry.wallpaperMap,
      modeGeometry = modeGeometry,
      hitRegions = hitRegions,
      editor = view.editor,
      menuPlan = view.menuPlan,
    },
    inputKey = "pc-storage",
    render = renderPlan,
    mapInput = mapInput,
  }
end

function StorageInterface.defaults(manifest)
  assert(type(manifest) == "table" and type(manifest.storage) == "table", "Storage interface needs its manifest")
  local storage = manifest.storage
  assert(
    type(storage.geometry) == "table" and type(storage.geometry.wallpaperMap) == "table",
    "Storage source geometry is present"
  )
  local interfaces = {}
  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function dualDisplay(context, view)
    local layout = ApplicationLayout.nativeDual(context, UPPER, LOWER, { lower = { maxOverdraw = ZERO_CROP } })
    local upper, lower = layout.placements.upper, layout.placements.lower
    if upper == nil or lower == nil then
      return {
        panes = {},
        frames = {},
        content = {},
        render = noRender,
        mapInput = noMap,
        inputKey = "pc-storage-inactive",
      }
    end
    return plan(manifest, {
      { id = "upper", placement = upper, interactive = false },
      { id = "lower", placement = lower, interactive = true },
    }, layout.frames, view)
  end
  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function nativeLike(context, view)
    local resolved = ApplicationLayout.coverOrFrame(context, LOWER, { maxOverdraw = ZERO_CROP })
    local lower = resolved.placements.lower
    if lower == nil then
      return {
        panes = {},
        frames = {},
        content = {},
        render = noRender,
        mapInput = noMap,
        inputKey = "pc-storage-inactive",
      }
    end
    return plan(manifest, { { id = "lower", placement = lower, interactive = true } }, resolved.frames, view)
  end
  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function wide(context, view)
    local resolved = ApplicationLayout.sideBySide(context, UPPER, LOWER, { lower = { maxOverdraw = ZERO_CROP } })
    if resolved == nil then
      return nativeLike(context, view)
    end
    local upper, lower = resolved.placements.upper, resolved.placements.lower
    if upper == nil or lower == nil then
      return nativeLike(context, view)
    end
    return plan(manifest, {
      { id = "upper", placement = upper, interactive = false },
      { id = "lower", placement = lower, interactive = true },
    }, resolved.frames, view)
  end
  ---@param context ApplicationLayout.Context
  ---@param view table<string, unknown>
  ---@return ApplicationPlan
  local function tall(context, view)
    local resolved = ApplicationLayout.stacked(context, UPPER, LOWER, { lower = { maxOverdraw = ZERO_CROP } })
    if resolved == nil then
      return nativeLike(context, view)
    end
    local upper, lower = resolved.placements.upper, resolved.placements.lower
    if upper == nil or lower == nil then
      return nativeLike(context, view)
    end
    return plan(manifest, {
      { id = "upper", placement = upper, interactive = false },
      { id = "lower", placement = lower, interactive = true },
    }, resolved.frames, view)
  end
  interfaces.dualDisplay = dualDisplay
  interfaces.nativeLike = nativeLike
  interfaces.wide = wide
  interfaces.tall = tall
  return interfaces
end

return StorageInterface
