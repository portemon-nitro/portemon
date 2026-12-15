-- Pairs Photo Album art and hit regions in its native upper/lower logical
-- surfaces: the detail screen above and the touch grid or photo viewer
-- below, in every host layout.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")

local PhotoAlbumInterface = {}
local UPPER = { id = "upper", width = 256, height = 192 }
local LOWER = { id = "lower", width = 256, height = 192 }
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }
local VIEWPORT = { x = 4, y = 3, width = 249, height = 186 }
-- Source grid geometry (photo_album_app.c): slot ordinals sit in paired
-- columns, grid slot order by cursor position is
-- {0,1,6,7,2,3,8,9,4,5,10,11}, and touch rects are 40x32 at x
-- 32/80/136/184 with rows at y 12/52/92.
local GRID_X = { 32, 80, 136, 184 }
local GRID_Y = { 12, 52, 92 }
local POSITION_BY_ORDINAL =
  { [0] = 0, [1] = 1, [2] = 4, [3] = 5, [4] = 8, [5] = 9, [6] = 2, [7] = 3, [8] = 6, [9] = 7, [10] = 10, [11] = 11 }

local function pageOf(view)
  return type(view.page) == "number" and view.page or 0
end

local function pageCountOf(view)
  if type(view.pageCount) == "number" and view.pageCount > 0 then
    return view.pageCount
  end
  local count = type(view.draftCount) == "number" and view.draftCount or #(view.visiblePhotos or {})
  return math.max(1, math.ceil(count / 12))
end

local function gridControls(view, controls)
  local page = pageOf(view)
  local pageCount = pageCountOf(view)
  for _, entry in ipairs(view.visiblePhotos or {}) do
    local ordinal = entry.ordinal
    if ordinal == nil then
      ordinal = entry.slot
    end
    local position = POSITION_BY_ORDINAL[ordinal % 12]
    local column = position % 4
    local row = math.floor(position / 4)
    controls[#controls + 1] = {
      target = "photo",
      slot = ordinal,
      rect = { x = GRID_X[column + 1], y = GRID_Y[row + 1], width = 40, height = 32 },
      selected = ordinal == view.selectedOrdinal or entry.slot == view.selectedSlot,
    }
  end
  controls[#controls + 1] = {
    target = "page",
    action = "previous",
    enabled = page > 0,
    rect = { x = 8, y = 48, width = 16, height = 32 },
  }
  controls[#controls + 1] = {
    target = "page",
    action = "next",
    enabled = page < pageCount - 1,
    rect = { x = 232, y = 48, width = 16, height = 32 },
  }
  controls[#controls + 1] = {
    target = "exit",
    rect = { x = 194, y = 162, width = 60, height = 26 },
  }
end

local function controlsFor(view)
  local controls = {}
  if view.phase == "list" or view.phase == "move_target" then
    gridControls(view, controls)
  elseif view.phase == "actions" then
    for index, action in ipairs({ "view", "delete", "move", "cancel" }) do
      controls[#controls + 1] = {
        target = "action",
        action = action,
        label = string.upper(action),
        rect = { x = 52, y = 88 + (index - 1) * 28, width = 152, height = 24 },
        selected = action == view.selectedAction,
      }
    end
  elseif view.phase == "delete_confirm" then
    for index, choice in ipairs({ "yes", "no" }) do
      controls[#controls + 1] = {
        target = "delete-choice",
        choice = choice,
        label = string.upper(choice),
        rect = { x = 200, y = 128 + (index - 1) * 32, width = 48, height = 32 },
        selected = choice == view.deleteChoice,
      }
    end
  elseif view.phase == "viewer" then
    local index
    local count = #(view.occupiedSlots or {})
    if type(view.selectedIndex) == "number" and view.selectedIndex > 0 then
      index = view.selectedIndex
    else
      for slotIndex, slot in ipairs(view.occupiedSlots or {}) do
        if slot == view.selectedSlot then
          index = slotIndex
          break
        end
      end
    end
    controls[#controls + 1] = {
      target = "viewer",
      action = "previous",
      sprite = "previous",
      enabled = index ~= nil and index > 1,
      rect = { x = 80, y = 24, width = 16, height = 32 },
    }
    controls[#controls + 1] = {
      target = "viewer",
      action = "next",
      sprite = "next",
      enabled = index ~= nil and index < count,
      rect = { x = 160, y = 24, width = 16, height = 32 },
    }
    controls[#controls + 1] = {
      target = "viewer",
      action = "back",
      label = "EXIT",
      sprite = "back",
      rect = { x = 194, y = 162, width = 60, height = 26 },
    }
  end
  return controls
end

local function render(resources, view, plan)
  local renderer = assert(resources.photoAlbumRenderer, "Photo Album presentation borrows its renderer")
  renderer:draw(view, plan, resources)
end

local function mapInput(event, _, plan)
  if event.type ~= "pointer_down" or event.outside == true then
    return event
  end
  for _, control in ipairs(plan.controls) do
    if control.enabled ~= false and LayoutGeometry.containsPoint(control.rect, event.x, event.y) then
      if control.target == "photo" then
        return { type = "activate", target = "photo", slot = control.slot }
      end
      if control.target == "page" then
        return { type = "activate", target = "page", action = control.action }
      end
      if control.target == "exit" then
        return { type = "activate", target = "exit" }
      end
      if control.target == "action" then
        return { type = "activate", target = "action", action = control.action }
      end
      if control.target == "delete-choice" then
        return { type = "activate", target = "delete-choice", choice = control.choice }
      end
      return { type = "activate", target = "viewer", action = control.action }
    end
  end
  return nil
end

local function viewportOf(view)
  local viewer = view.viewer
  local ready = viewer and viewer.view
  local viewport = ready and ready.viewport
  if type(viewport) == "table" then
    return { x = viewport.x, y = viewport.y, width = viewport.width, height = viewport.height }
  end
  return { x = VIEWPORT.x, y = VIEWPORT.y, width = VIEWPORT.width, height = VIEWPORT.height }
end

local function plan(manifest, geometry, view)
  local upper = geometry.placements[UPPER.id]
  local lower = geometry.placements[LOWER.id]
  local panes = {}
  if upper ~= nil then
    panes[#panes + 1] = { id = "upper", placement = upper, interactive = false }
  end
  if lower ~= nil then
    panes[#panes + 1] = { id = "lower", placement = lower, interactive = true }
  end
  return {
    panes = panes,
    frames = geometry.frames or {},
    content = manifest.photoAlbum,
    photoViewport = viewportOf(view),
    controls = controlsFor(view),
    inputKey = "photo-album",
    render = render,
    mapInput = mapInput,
  }
end

function PhotoAlbumInterface.defaults(manifest)
  assert(type(manifest) == "table" and type(manifest.photoAlbum) == "table", "Photo Album assets are required")
  local interfaces = {}
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function dualDisplay(context, view)
    local geometry = ApplicationLayout.nativeDual(context, UPPER, LOWER, { lower = { maxOverdraw = ZERO_CROP } })
    return plan(manifest, geometry, view)
  end
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function nativeLike(context, view)
    local geometry = ApplicationLayout.stacked(context, UPPER, LOWER)
    if geometry == nil then
      geometry = ApplicationLayout.coverOrFrame(context, LOWER, { maxOverdraw = ZERO_CROP })
    end
    return plan(manifest, geometry, view)
  end
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function wide(context, view)
    local geometry = ApplicationLayout.sideBySide(context, UPPER, LOWER)
    if geometry == nil then
      return nativeLike(context, view)
    end
    return plan(manifest, geometry, view)
  end
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function tall(context, view)
    local geometry = ApplicationLayout.stacked(context, UPPER, LOWER)
    if geometry == nil then
      return nativeLike(context, view)
    end
    return plan(manifest, geometry, view)
  end
  interfaces.dualDisplay = dualDisplay
  interfaces.nativeLike = nativeLike
  interfaces.wide = wide
  interfaces.tall = tall
  return interfaces
end

return PhotoAlbumInterface
