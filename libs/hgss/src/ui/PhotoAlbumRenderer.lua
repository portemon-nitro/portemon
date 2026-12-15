-- Draws source Photo Album art, state controls, and ready private scenes.
-- Construction borrows no images; the per-open MenuImageScope prepares the
-- compiled album visuals through advance() and draw only paints admitted
-- leases on the upper and lower logical surfaces.

local ImageSampling = require("libs.nds.src.love.ImageSampling")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local PhotoSceneRenderer = require("libs.hgss.src.presentation.PhotoSceneRenderer")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

---@class PhotoAlbumRenderer
---@field graphics table<string, unknown>
---@field manifest table<string, unknown>
---@field leases table<string, unknown> installed shared-image borrows by path; draws resolve through the lease sampler surface, never a bare image table
---@field _scope table<string, unknown> per-open image scope over the borrowed shared owner
---@field _prepared boolean
---@field released boolean
local PhotoAlbumRenderer = {}
PhotoAlbumRenderer.__index = PhotoAlbumRenderer

local SOURCE_SPRITES = {
  -- The five native templates are from the retail ROM;
  -- viewer arrows and exit are separate.
  { x = 28, y = 8, animation = 6 },
  { x = 28, y = 8, animation = 7 },
  { x = 16, y = 64, animation = 0 },
  { x = 240, y = 64, animation = 3 },
  { x = 224, y = 176, animation = 8 },
}

-- Grid art cells: 40x40 at x 32/80/136/184, y 8/48/88 (touch rects sit 4px
-- lower). Ordinal within a page maps to a cell in paired columns.
local ART_X = { 32, 80, 136, 184 }
local ART_Y = { 8, 48, 88 }
local POSITION_BY_ORDINAL =
  { [0] = 0, [1] = 1, [2] = 4, [3] = 5, [4] = 8, [5] = 9, [6] = 2, [7] = 3, [8] = 6, [9] = 7, [10] = 10, [11] = 11 }

---@param options table<string, unknown>
---@return PhotoAlbumRenderer
function PhotoAlbumRenderer.new(options)
  assert(type(options) == "table", "Photo Album renderer requires options")
  local manifest = assert(options.manifest, "Photo Album renderer requires C02 assets")
  local graphics = options.graphics or (love and love.graphics)
  assert(graphics and graphics.newImage and graphics.newQuad, "Photo Album renderer requires LÖVE graphics")
  local pool = assert(options.imagePool, "Photo Album renderer borrows its shared image owner")
  return setmetatable({
    graphics = graphics,
    manifest = manifest,
    leases = {},
    _scope = MenuImageScope.new(pool),
    _prepared = false,
    released = false,
  }, PhotoAlbumRenderer)
end

local function requiredPaths(self)
  local ui = self.manifest.photoAlbum.ui
  local paths, seen = {}, {}
  local function collect(visual)
    if visual == nil then
      return
    end
    local path = assert(visual.image, "Photo Album visual carries its compiled image path")
    if not seen[path] then
      seen[path] = true
      paths[#paths + 1] = path
    end
  end
  for _, visual in pairs(ui.backgrounds or {}) do
    collect(visual)
  end
  for _, animation in pairs(ui.animations or {}) do
    for _, frame in ipairs(animation.frames or {}) do
      collect(frame)
    end
  end
  for _, visual in pairs(ui.locationIcons or {}) do
    collect(visual)
  end
  collect(ui.blankIcon)
  for _, visual in pairs(ui.pageArt or {}) do
    collect(visual)
  end
  collect(ui.viewerBackground)
  table.sort(paths)
  return paths
end

-- Prepares the compiled album chrome through the per-open scope in one
-- bounded step per preparation poll: admitted leases serve every later
-- draw until release, and a pending outcome simply reports not-ready so
-- the host polls again on its next tick instead of this thread spinning.
---@return boolean ready
---@return unknown? failure
function PhotoAlbumRenderer:advance(_, _)
  assert(not self.released, "released Photo Album renderer cannot prepare")
  if self._prepared then
    return true
  end
  local paths = requiredPaths(self)
  local outcome = self._scope:prepare(paths, { remaining = 256 })
  if outcome.kind == "failed" then
    return false, outcome.error
  end
  if outcome.kind == "pending" then
    return false
  end
  local retire = self._scope:adopt(outcome.candidate)
  self.leases = outcome.candidate.images
  self._prepared = true
  local retirementFailure = retire()
  if retirementFailure ~= nil then
    return true, retirementFailure
  end
  return true
end

local function animationFrame(self, animationId, tick)
  local ui = self.manifest.photoAlbum.ui
  local animation = assert(ui.animations[animationId], "source sprite animation is compiled")
  local timeline = assert(self.manifest.sequences["photoAlbum.animation." .. animationId])
  local elapsed = tick
  local total = 0
  for _, frame in ipairs(animation.frames) do
    total = total + frame.duration
  end
  if timeline.loop and total > 0 then
    elapsed = elapsed % total
  else
    elapsed = math.min(elapsed, math.max(0, total - 1))
  end
  for index, frame in ipairs(animation.frames) do
    if elapsed < frame.duration then
      return frame, index
    end
    elapsed = elapsed - frame.duration
  end
  return animation.frames[#animation.frames], #animation.frames
end

local function drawVisual(self, visual, x, y)
  local lease = assert(self.leases[visual.image], "Photo Album chrome borrows its visual through the prepared scope")
  self.graphics.setColor(1, 1, 1, 1)
  ImageSampling.draw(self.graphics, lease, nil, x + (visual.anchorX or 0), y + (visual.anchorY or 0))
end

local function drawSprite(self, animationId, x, y, tick)
  local frame = animationFrame(self, animationId, tick)
  drawVisual(self, frame, x, y)
end

local function drawSourceSprites(self, view)
  local sprites = assert(self.manifest.photoAlbum.ui.sprites)
  for index, source in ipairs(SOURCE_SPRITES) do
    local state = assert(sprites[index], "C02 retains every source sprite role")
    if state.initiallyVisible then
      drawSprite(self, source.animation, source.x, source.y, state.initiallyAnimating and view.animationTick or 0)
    end
  end
end

local function sourceMessage(self, messageId)
  local bank = assert(self.manifest.text.banks[0], "compiled HGSS Photo Album message bank zero is required")
  return assert(bank[messageId], "the Photo Album source message is compiled")
end

-- The source singular/plural test (view_photo.c Photo_CountValidMons and
-- photo_album_app.c Photo_CountPartyMons): the count of non-hole party
-- entries (eggs are holes in a saved record), never sourcePartyCount.
local function validMonCount(photo)
  local count = 0
  for _, mon in ipairs(photo.party) do
    if mon ~= false then
      count = count + 1
    end
  end
  return count
end

local function flavorText(self, textRenderer, messageId, photo, landmarkText, playerName)
  local template = sourceMessage(self, messageId)
  local values = {
    [0] = playerName,
    [1] = landmarkText,
    [2] = photo.leadNickname,
    [3] = string.format("%04d", photo.date.year),
    [4] = string.format("%02d", photo.date.month),
    [5] = string.format("%02d", photo.date.day),
  }
  local result = {}
  for _, token in ipairs(template) do
    if token.kind == "substitution" then
      local selector = assert(token.args)[1]
      local value = assert(values[selector], "source photo template selector is supported")
      local parsed = assert(FieldMessageText.parse(value, textRenderer.fontDef, { eos = false }))
      for _, glyph in ipairs(parsed) do
        if glyph.kind ~= "eos" then
          result[#result + 1] = glyph
        end
      end
    else
      result[#result + 1] = token
    end
  end
  return result
end

local function drawSourceMessage(self, textRenderer, messageId, x, y)
  textRenderer:drawLine(sourceMessage(self, messageId), x, y)
end

local function drawControl(self, control, textRenderer, messageId)
  local graphics = self.graphics
  local rect = control.rect
  if control.target == "photo" then
    if control.selected then
      graphics.setColor(1, 0.9, 0.3, 0.95)
      graphics.rectangle("line", rect.x, rect.y, rect.width, rect.height)
    end
    return
  end
  graphics.setColor(
    control.selected and 0.24 or 0.08,
    control.selected and 0.34 or 0.1,
    control.selected and 0.52 or 0.16,
    0.95
  )
  graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
  graphics.setColor(
    control.selected and 1 or 0.85,
    control.selected and 0.92 or 0.85,
    control.selected and 0.4 or 0.85,
    1
  )
  graphics.rectangle("line", rect.x, rect.y, rect.width, rect.height)
  if messageId then
    drawSourceMessage(self, textRenderer, messageId, rect.x + 6, rect.y + 6)
  elseif control.label and control.target ~= "delete-choice" then
    textRenderer:drawText(control.label, rect.x + 6, rect.y + 6)
  end
end

local function actionMessageId(action)
  if action == "view" then
    return 1
  elseif action == "delete" then
    return 2
  elseif action == "move" then
    return 3
  elseif action == "cancel" then
    return 4
  end
  error("unknown Photo Album action: " .. tostring(action), 0)
end

local function locationIconVisual(self, photo)
  local icons = assert(self.manifest.photoAlbum.ui.locationIcons, "compiled location icons are required")
  return assert(icons[photo.icon], "saved photo icon " .. tostring(photo.icon) .. " is compiled from the source sheet")
end

local function drawGridIcons(self, view, controlBySlot)
  local ui = self.manifest.photoAlbum.ui
  local blank = assert(ui.blankIcon, "compiled blank icon is required")
  local page = type(view.page) == "number" and view.page or 0
  local occupied = {}
  for _, entry in ipairs(view.visiblePhotos or {}) do
    local ordinal = entry.ordinal
    if ordinal == nil then
      ordinal = entry.slot
    end
    occupied[ordinal] = entry
  end
  for position = 0, 11 do
    local ordinal = page * 12 + ({ 0, 1, 6, 7, 2, 3, 8, 9, 4, 5, 10, 11 })[position + 1]
    if occupied[ordinal] == nil then
      local column = position % 4
      local row = math.floor(position / 4)
      drawVisual(self, blank, ART_X[column + 1], ART_Y[row + 1])
    end
  end
  for _, entry in ipairs(view.visiblePhotos or {}) do
    local ordinal = entry.ordinal
    if ordinal == nil then
      ordinal = entry.slot
    end
    local control = controlBySlot[ordinal]
    local x, y
    if control ~= nil then
      x, y = control.rect.x, control.rect.y - 4
    else
      local position = POSITION_BY_ORDINAL[ordinal % 12]
      x, y = ART_X[position % 4 + 1], ART_Y[math.floor(position / 4) + 1]
    end
    drawVisual(self, locationIconVisual(self, entry.photo), x, y)
  end
end

local function drawControls(self, plan, textRenderer)
  for _, control in ipairs(plan.controls) do
    if control.target ~= "photo" then
      drawControl(
        self,
        control,
        textRenderer,
        control.target == "action" and actionMessageId(control.action)
          or control.target == "viewer" and control.action == "back" and 0
      )
    end
  end
end

local function drawFade(self, viewer)
  local alpha = viewer and viewer.fadeAlpha
  if alpha == nil then
    return
  end
  self.graphics.setColor(0, 0, 0, alpha)
  self.graphics.rectangle("fill", 0, 0, 256, 192)
  self.graphics.setColor(1, 1, 1, 1)
end

local function paneById(plan, id)
  for _, pane in ipairs(plan.panes) do
    if pane.id == id then
      return pane
    end
  end
end

local function drawDetails(self, view, textRenderer)
  local photo = view.selectedPhoto
  if photo == nil then
    return
  end
  drawVisual(self, locationIconVisual(self, photo), 104, 64)
  if view.selectedLandmark ~= nil then
    local messageId = validMonCount(photo) > 1 and 11 or 10
    local playerName = assert(view.currentPlayerName, "photo flavor names the current profile, never the saved name")
    textRenderer:drawLine(flavorText(self, textRenderer, messageId, photo, view.selectedLandmark, playerName), 8, 124)
  end
end

---@param view table<string, unknown> screen status snapshot
---@param plan table<string, unknown> resolved screen layout
---@param resources table<string, unknown> borrowed renderer and icon collaborators
function PhotoAlbumRenderer:draw(view, plan, resources)
  assert(not self.released, "released Photo Album renderer cannot draw")
  local upper = paneById(plan, "upper")
  local lower = paneById(plan, "lower")
  if upper == nil or lower == nil then
    -- A single-surface plan draws the lower-screen content on its only pane.
    local only = plan.panes[1]
    if only == nil then
      return
    end
    upper, lower = only, only
  end
  local textRenderer = assert(resources.textRenderer, "Photo Album borrows the shared field text renderer")
  local controlBySlot = {}
  for _, control in ipairs(plan.controls) do
    if control.target == "photo" then
      controlBySlot[control.slot] = control
    end
  end
  local ui = self.manifest.photoAlbum.ui
  if view.phase == "viewer" then
    local viewer = view.viewer
    LogicalSurface.draw(self.graphics, upper.placement, function()
      self.graphics.setColor(1, 1, 1, 1)
      if viewer and viewer.phase == "ready" and viewer.view then
        PhotoSceneRenderer.draw(viewer.view, plan, resources)
      end
      drawFade(self, viewer)
    end)
    LogicalSurface.draw(self.graphics, lower.placement, function()
      self.graphics.setColor(1, 1, 1, 1)
      drawVisual(self, assert(ui.viewerBackground, "compiled viewer sub-screen art is required"), 0, 0)
      local photo = view.selectedPhoto
      if photo ~= nil then
        drawVisual(self, locationIconVisual(self, photo), 104, 16)
      end
      if viewer and viewer.phase == "ready" and viewer.view then
        local selected = assert(photo)
        local flavorMessage = validMonCount(selected) > 1 and 11 or 10
        local mapSectionNativeId = assert(viewer.view.mapSectionNativeId)
        local landmark = assert(
          self.manifest.text.banks[279][mapSectionNativeId],
          "compiled map-section message is required for the saved photo"
        )
        local playerName =
          assert(view.currentPlayerName, "photo flavor names the current profile, never the saved name")
        textRenderer:drawLine(
          flavorText(self, textRenderer, flavorMessage, selected, FieldMessageText.tokensToText(landmark), playerName),
          8,
          64
        )
      end
      drawControls(self, plan, textRenderer)
      for _, control in ipairs(plan.controls) do
        if control.sprite == "previous" then
          drawSprite(self, view.selectedIndex == 1 and 2 or 0, 88, 40, view.animationTick)
        elseif control.sprite == "next" then
          drawSprite(self, view.selectedIndex == #view.occupiedSlots and 5 or 3, 168, 40, view.animationTick)
        elseif control.sprite == "back" then
          drawSprite(self, 8, 224, 176, view.animationTick)
        end
      end
      local messageBank = self.manifest.text.banks[0]
      textRenderer:drawLine(assert(messageBank[0]), 192, 168)
      drawFade(self, viewer)
    end)
    return
  end

  LogicalSurface.draw(self.graphics, upper.placement, function()
    self.graphics.setColor(1, 1, 1, 1)
    local canvas = ui.backgrounds and ui.backgrounds.albumCanvas
    if canvas then
      drawVisual(self, canvas, 0, 0)
    end
    drawDetails(self, view, textRenderer)
  end)
  LogicalSurface.draw(self.graphics, lower.placement, function()
    self.graphics.setColor(1, 1, 1, 1)
    local page = type(view.page) == "number" and view.page or 0
    local pageVisual = ui.pageArt and ui.pageArt[page]
    if pageVisual ~= nil and (view.phase == "list" or view.phase == "move_target") then
      drawVisual(self, pageVisual, 0, 0)
    else
      for _, name in ipairs({ "albumControls" }) do
        local visual = ui.backgrounds and ui.backgrounds[name]
        if visual then
          drawVisual(self, visual, 0, 0)
        end
      end
    end
    drawSourceSprites(self, view)
    if view.phase == "actions" then
      drawSourceMessage(self, textRenderer, 6, 52, 70)
    elseif view.phase == "delete_confirm" then
      drawSourceMessage(self, textRenderer, 9, 52, 96)
    elseif view.phase == "move_target" then
      drawSourceMessage(self, textRenderer, 7, 8, 4)
      drawGridIcons(self, view, controlBySlot)
    elseif view.phase == "move_done" then
      drawSourceMessage(self, textRenderer, 8, 8, 4)
      drawGridIcons(self, view, controlBySlot)
    else
      if view.sourceMessageId then
        drawSourceMessage(self, textRenderer, view.sourceMessageId, 8, 4)
      end
      drawGridIcons(self, view, controlBySlot)
    end
    drawControls(self, plan, textRenderer)
  end)
end

function PhotoAlbumRenderer:release()
  if self.released then
    return
  end
  self.released = true
  self._scope:release()
  self.leases = {}
end

return PhotoAlbumRenderer
