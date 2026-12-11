-- Paired source-plan geometry for the four PC Storage modes.
--
-- The ordinary lower workspace is admitted once through the resting
-- menu plan the view carries (`content.menuPlan`): this interface maps
-- host coordinates once and forwards pane-local pointer edges tagged
-- with that exact token, never hit-testing ordinary controls itself.
-- Only the genuinely specialized modal choices keep raw routing here:
-- the wallpaper editor choices and the Yes/No prompt rects. The
-- marking editor's toggles and OK/Cancel plates are admitted
-- controls in the resting plan itself, so their presses forward as
-- ordinary workspace presses over that token.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")

local StorageInterface = {}
local UPPER = { id = "upper", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local LOWER = { id = "lower", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }

-- The specialized modal hit records that stay outside the ordinary
-- admitted workspace: editor choices first, then the Yes/No pair.
local function specialRegions(view)
  local editorChoices = {}
  local editor = view.editor
  if editor ~= nil and editor.kind == "wallpaper" then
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
  local promptChoices = {}
  if view.message ~= nil and view.message.yesNo then
    promptChoices[#promptChoices + 1] = { rect = PcStorageGeometry.YES_RECT, target = { type = "confirm" } }
    promptChoices[#promptChoices + 1] = { rect = PcStorageGeometry.NO_RECT, target = { type = "cancel" } }
  end
  return {
    editorChoices = editorChoices,
    promptChoices = promptChoices,
  }
end

local function noRender() end

local function noMap() end

local function within(rect, x, y)
  return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
end

local function mapInput(event, _, plan)
  if event.type == "pointer_move" or event.type == "pointer_up" then
    -- Terminal edges always forward, under an editor too: the
    -- session delivers them only to the pane whose content press it
    -- captured, in pane-local coordinates. Editors stay tap-only
    -- semantically -- marking controls complete on the down edge
    -- holding no capture, so a forwarded release commits nothing
    -- there -- while the workspace screen routes the edge through
    -- the shared interaction once and resolves drops from the
    -- last held point. Host pointer cancellation reaches the screen
    -- separately and retires any held capture.
    return {
      type = event.type == "pointer_move" and "storage_pointer_move" or "storage_pointer_up",
      pointerId = event.pointerId,
      x = event.x,
      y = event.y,
      menuPlan = plan.content.menuPlan,
    }
  end
  if event.type == "pointer_scroll" then
    return nil
  end
  if event.type ~= "pointer_down" then
    return event
  end
  if event.outside == true then
    return { type = "cancel", menuPlan = plan.content.menuPlan }
  end
  local menuPlan = plan.content.menuPlan
  for _, hit in ipairs(plan.content.hitRegions.editorChoices) do
    if within(hit.rect, event.x, event.y) then
      local target = {}
      for key, value in pairs(hit.target) do
        target[key] = value
      end
      target.menuPlan = menuPlan
      return target
    end
  end
  for _, hit in ipairs(plan.content.hitRegions.promptChoices) do
    if within(hit.rect, event.x, event.y) then
      local target = {}
      for key, value in pairs(hit.target) do
        target[key] = value
      end
      target.menuPlan = menuPlan
      return target
    end
  end
  if plan.content.editor ~= nil then
    if plan.content.editor.kind == "markings" and menuPlan ~= nil then
      -- The marking editor owns an admitted scope in the resting
      -- plan: forward the press raw over that exact token (the
      -- workspace beneath grants no activation while it is open).
      return {
        type = "storage_pointer_down",
        pointerId = event.pointerId,
        x = event.x,
        y = event.y,
        menuPlan = menuPlan,
      }
    end
    -- Editors are tap-only on their own choices: a press anywhere
    -- else is consumed, never forwarded to the workspace beneath.
    return nil
  end
  if menuPlan == nil then
    return nil
  end
  -- Ordinary workspace admission happens once, in the screen's shared
  -- interaction over this exact token: forward the pane-local press
  -- raw. The host session performed the single coordinate inversion.
  return {
    type = "storage_pointer_down",
    pointerId = event.pointerId,
    x = event.x,
    y = event.y,
    menuPlan = menuPlan,
  }
end

local function renderPlan(resources, snapshot, resolved)
  local renderer = assert(resources.storageRenderer, "Storage rendering borrows its renderer")
  local animated = renderer:stepAnimation(snapshot)
  if animated.transferComplete and type(snapshot.onTransferComplete) == "function" then
    snapshot.onTransferComplete()
  end
  for _, pane in ipairs(resolved.panes) do
    renderer:drawPane(snapshot, resources, pane.id, pane.placement, animated, resolved.content.menuPlan)
  end
end

local function plan(manifest, panes, frames, view)
  return {
    panes = panes,
    frames = frames or {},
    content = {
      mode = view.mode,
      wallpaperMap = manifest.storage.geometry.wallpaperMap,
      modeGeometry = {
        mode = view.mode,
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
        carry = view.mode == 2,
        item = view.mode == 3,
      },
      hitRegions = specialRegions(view),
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
