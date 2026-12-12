-- The lazy field-owned Safari area customizer preparation leaf: one
-- finite image demand set (the overlay-108 closure plus the compact
-- prompt buttons) and the renderer over borrowed owners. At most one
-- active per-open lease exists; preparation advances the shared
-- semantic demand and one scoped pooled image candidate without
-- blocking, and release returns every borrowed image exactly once.
-- Borrowed fonts, window renderer, image pool, filesystem, and
-- derived request service are never released here. The renderer port
-- lives beside the lease because it is built over the candidate's
-- prepared visuals, exactly like the word editor's.

local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")

-- Retail picture-cell centers shared with the interface geometry.
local SLOT_CENTERS = {
  { 56, 56 },
  { 128, 56 },
  { 200, 56 },
  { 56, 128 },
  { 128, 128 },
  { 200, 128 },
}
local AREA_CENTERS = {
  { 48, 56 },
  { 128, 56 },
  { 208, 56 },
  { 48, 128 },
  { 128, 128 },
  { 208, 128 },
}
local MENU_ITEM_MESSAGES = { 7, 8, 6 }

---@param record table<string, unknown>
---@return integer width
---@return integer height
local function recordDims(record)
  local width = assert(record.width, "manifest images carry their width")
  local height = assert(record.height, "manifest images carry their height")
  return width, --[[@as integer]]
    height --[[@as integer]]
end

---@class SafariAreaCustomizerRenderer
---@field _manifest table<string, unknown> borrowed semantic manifest
---@field _prepared table<string, table<string, unknown>> path-keyed prepared visuals
---@field _pageStrip table<string, unknown>? prepared page-strip region visual
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _prompt table<string, unknown>? borrowed prompt renderer
---@field _released boolean
local Renderer = {}
Renderer.__index = Renderer

---@param graphics love.graphics
---@param prepared table<string, unknown>
---@param x number
---@param y number
local function drawAt(graphics, prepared, x, y)
  if prepared ~= nil then
    PreparedMenuVisual.drawPrepared(graphics, prepared, { x = x, y = y })
  end
end

---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param path string
---@param x number
---@param y number
function Renderer:_drawImage(graphics, path, x, y)
  drawAt(graphics, self._prepared[path], x, y)
end

---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
---@param stage string
function Renderer:_drawPictures(graphics, view, stage)
  local areas = assert(view.areas, "customizer views carry their draft areas")
  if stage == "selectArea" or stage == "confirmArea" then
    local page = assert(view.page, "area stages carry their page")
    for cursor = 0, 5 do
      local areaType = page * 6 + cursor
      local record = assert(self._manifest.areas[areaType + 1], "area pictures publish by type")
      local center = AREA_CENTERS[cursor + 1]
      self:_drawImage(graphics, record.image, center[1], center[2])
    end
  else
    for slot = 0, 5 do
      local record = assert(areas[slot + 1], "slot records resolve")
      local picture = assert(self._manifest.areas[record.areaType + 1], "area pictures publish by type")
      local center = SLOT_CENTERS[slot + 1]
      self:_drawImage(graphics, picture.image, center[1], center[2])
    end
  end
end

---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
function Renderer:_drawCursor(graphics, view)
  local stage = view.stage
  local center = nil
  if stage == "selectSlot" or stage == "slotMenu" then
    center = SLOT_CENTERS[view.selectedSlot + 1]
  elseif stage == "moveArea" then
    center = SLOT_CENTERS[view.cursorPos + 1]
  elseif stage == "selectArea" then
    center = AREA_CENTERS[view.cursorPos + 1]
  end
  if center == nil then
    return
  end
  local sequence = self._manifest.cursors[(stage == "moveArea" and 3 or 0) + 1]
  if sequence == nil then
    return
  end
  local frame = assert(sequence.frames[1], "cursor sequences carry a first frame")
  self:_drawImage(graphics, frame.image, center[1], center[2])
end

---@param self SafariAreaCustomizerRenderer
---@param tokens table<string, unknown>?
---@param x number
---@param y number
function Renderer:_drawTokens(tokens, x, y)
  if tokens == nil then
    return
  end
  self._text0:drawLine(tokens, x, y)
end

---@param self SafariAreaCustomizerRenderer
---@param messageId integer
---@param x number
---@param y number
function Renderer:_drawMessage(messageId, x, y)
  self:_drawTokens(self._manifest.messages[messageId], x, y)
end

-- Centers one message in a pixel span when its line width resolves.
---@param self SafariAreaCustomizerRenderer
---@param messageId integer
---@param spanX integer
---@param spanWidth integer
---@param y number
function Renderer:_drawMessageCentered(messageId, spanX, spanWidth, y)
  local tokens = self._manifest.messages[messageId]
  if tokens == nil then
    return
  end
  local width = self._text0:lineWidth(tokens)
  local x = spanX + math.max(0, math.floor((spanWidth - width) / 2))
  self._text0:drawLine(tokens, x, y)
end

---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
function Renderer:_drawSubTexts(graphics, view)
  local areas = assert(view.areas, "customizer views carry their draft areas")
  local selected = assert(areas[view.selectedSlot + 1], "the selected slot resolves")
  local windowMessage = (view.stage == "selectArea" or view.stage == "confirmArea") and 1
    or view.stage == "moveArea" and 2
    or 0
  self:_drawMessage(windowMessage, 8, 4)
  self:_drawMessageCentered(16 + selected.areaType, 0, 128, 170)
  if view.stage == "selectArea" or view.stage == "confirmArea" then
    local candidate = view.page * 6 + view.cursorPos
    self:_drawMessageCentered(16 + candidate, 144, 104, 170)
    self._text0:drawText(tostring(view.page + 1), 120, 176)
  end
  if view.counts ~= nil then
    for category = 0, 4 do
      local y = 8 + category * 32
      self:_drawMessage(10 + category, 8, y)
      self._text0:drawText(tostring(view.counts[category + 1]), 208, y)
    end
  end
  if view.stage == "slotMenu" then
    for index = 0, 2 do
      local y = 36 + index * 32
      if index == view.menuIndex then
        graphics.setColor(1, 1, 1, 0.25)
        graphics.rectangle("fill", 48, y, 160, 28)
        graphics.setColor(1, 1, 1, 1)
      end
      self:_drawMessage(MENU_ITEM_MESSAGES[index + 1], 56, y + 8)
    end
  end
end

---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function Renderer:drawPair(graphics, view, plan)
  assert(not self._released, "a released customizer renderer draws nothing")
  local controllerView = assert(view.view, "customizer rendering reads the controller view")
  local stage = controllerView.stage
  local screens = self._manifest.screens
  for _, pane in ipairs(plan.panes or {}) do
    if pane.id == "main" then
      local mainRecord = assert(screens.main, "the manifest carries the main screen")
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawImage(graphics, mainRecord.image, 0, 0)
        if self._pageStrip ~= nil then
          drawAt(graphics, self._pageStrip, 0, 168)
        end
        self:_drawPictures(graphics, controllerView, stage)
        self:_drawCursor(graphics, controllerView)
      end)
    elseif pane.id == "sub" then
      local subRecord = controllerView.objectsUnlocked and screens.unlocked or screens.locked
      subRecord = assert(subRecord, "the manifest carries the sub screen variant")
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawImage(graphics, subRecord.image, 0, 0)
        self:_drawPictures(graphics, controllerView, stage)
        self:_drawSubTexts(graphics, controllerView)
        local surface = type(plan.content) == "table" and plan.content.menuSurface or nil
        if surface ~= nil and MenuSurface.isPlan(surface) then
          MenuSurface.draw(surface, MenuPainter.new(graphics, {}))
        end
        if view.prompt ~= nil and self._prompt ~= nil then
          self._prompt:draw(view.prompt)
        end
      end)
    end
  end
end

function Renderer:release()
  self._released = true
end

---@param opts table<string, unknown>
---@return SafariAreaCustomizerRenderer
local function newRenderer(opts)
  return setmetatable({
    _manifest = assert(opts.manifest, "the renderer borrows its manifest"),
    _prepared = assert(opts.prepared, "the renderer borrows its prepared visuals"),
    _pageStrip = opts.pageStrip,
    _text0 = assert(opts.text0, "the renderer borrows its Font0 renderer"),
    _prompt = opts.prompt,
    _released = false,
  }, Renderer)
end

---@class SafariAreaCustomizerPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _uiManifest table<string, unknown> borrowed field UI manifest
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local SafariAreaCustomizerPresentationResources = {}
SafariAreaCustomizerPresentationResources.__index = SafariAreaCustomizerPresentationResources

---@param opts table<string, unknown>
---@return SafariAreaCustomizerPresentationResources
function SafariAreaCustomizerPresentationResources.new(opts)
  assert(type(opts) == "table", "customizer preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "customizer preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "customizer preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "customizer preparation borrows the semantic cache host")
  assert(type(opts.uiManifest) == "table", "customizer preparation borrows the field UI manifest")
  assert(type(opts.text0) == "table", "customizer preparation borrows the Font0 renderer")
  assert(type(opts.text1) == "table", "customizer preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "customizer preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "customizer preparation borrows the window renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _uiManifest = opts.uiManifest,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _lease = nil,
    _released = false,
  }, SafariAreaCustomizerPresentationResources)
end

---@param lease table<string, unknown>
---@param field string owned renderer field to release and clear
---@return string? first cleanup failure
local function releaseOwned(lease, field)
  local owned = lease[field]
  if owned == nil then
    return nil
  end
  lease[field] = nil
  local ok, err = pcall(function()
    owned:release()
  end)
  if not ok then
    return tostring(err)
  end
  return nil
end

---@param self SafariAreaCustomizerPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariAreaCustomizerPresentationResources:_releaseLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
  track(releaseOwned(lease, "_prompt"))
  local scope = lease._scope
  lease._scope = nil
  if scope ~= nil then
    local ok, failure = pcall(scope.release, scope)
    if not ok then
      track(tostring(failure))
    elseif failure ~= nil then
      track(tostring(failure))
    end
  end
  lease._manifest = nil
  lease._committed = nil
  lease._promptPaths = nil
  return firstFailure
end

---@param self SafariAreaCustomizerPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariAreaCustomizerPresentationResources:_discardLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
  track(releaseOwned(lease, "_prompt"))
  local scope = lease._scope
  if scope ~= nil then
    local ok, failure = pcall(scope.discard, scope)
    if not ok then
      track(tostring(failure))
    elseif failure ~= nil then
      track(tostring(failure))
    end
  end
  return firstFailure
end

-- Resolves the finite prompt image set once: the compact Yes/No button
-- visuals named by the field UI manifest.
---@param self SafariAreaCustomizerPresentationResources
---@return string[] promptPaths
---@return string? failure
function SafariAreaCustomizerPresentationResources:_promptPathsFor()
  local section = type(self._uiManifest) == "table" and self._uiManifest.yesNoPrompt or nil
  local shapes = type(section) == "table" and section.shapes or nil
  local compact = type(shapes) == "table" and shapes.compact or nil
  if type(compact) ~= "table" then
    return {}, "customizer prompt section is missing from the field UI manifest"
  end
  local seen, promptPaths = {}, {}
  local assets = type(self._uiManifest.assets) == "table" and self._uiManifest.assets or {}
  for _, row in ipairs({ "yes", "no" }) do
    local states = compact[row]
    if type(states) ~= "table" then
      return {}, "customizer prompt section carries no " .. row .. " row"
    end
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = states[state]
      local assetId = type(visual) == "table" and visual.asset or nil
      local entry = type(assetId) == "string" and assets[assetId] or nil
      local path = type(entry) == "table" and entry.image or nil
      if type(path) ~= "string" or path == "" then
        return {}, "customizer prompt visual carries no image: " .. row .. "." .. state
      end
      if seen[path] == nil then
        seen[path] = true
        promptPaths[#promptPaths + 1] = path
      end
    end
  end
  return promptPaths, nil
end

---@param owner SafariAreaCustomizerPresentationResources
---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failCleanup(owner, lease, primary)
  local cleanup = owner:_discardLeaseInterests(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; release: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

-- Maps every manifest image record by path, cursor frames included.
---@param manifest table<string, unknown>
---@return table<string, table<string, unknown>>
local function imageRecordsByPath(manifest)
  local byPath = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" and value.width ~= nil then
      byPath[value.image] = value
      return
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  return byPath
end

---@param owner SafariAreaCustomizerPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  local derived = owner._derivedAssets
  local request =
    assert(derived.requestSafariAreaCustomizer, "customizer preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(owner, lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._promptPaths == nil then
    local promptPaths, promptFailure = owner:_promptPathsFor()
    if promptFailure ~= nil then
      return failCleanup(owner, lease, promptFailure)
    end
    lease._promptPaths = promptPaths
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(SafariAreaCustomizerCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(owner, lease, "safari area customizer manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths, seen = {}, {}
  for _, path in ipairs(SafariAreaCustomizerCache.referencedPaths(manifest)) do
    paths[#paths + 1] = path
    seen[path] = true
  end
  for _, path in ipairs(lease._promptPaths or {}) do
    if not seen[path] then
      seen[path] = true
      paths[#paths + 1] = path
    end
  end
  local scope = assert(lease._scope, "a live customizer lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  -- Normalized lease records: the manifest (and the field-UI asset
  -- map for prompt paths) owns dimensions, so prepared visuals bind
  -- against either a pool lease or a bare host image.
  local records = imageRecordsByPath(manifest)
  local uiAssets = type(owner._uiManifest.assets) == "table" and owner._uiManifest.assets or {}
  local images = {}
  for path, leaseImage in pairs(rawImages) do
    local record = records[path]
    local image = type(leaseImage) == "table" and leaseImage.image or leaseImage
    local width = record ~= nil and record.width or (type(leaseImage) == "table" and leaseImage.width or nil)
    local height = record ~= nil and record.height or (type(leaseImage) == "table" and leaseImage.height or nil)
    if width == nil or height == nil then
      for _, entry in pairs(uiAssets) do
        if type(entry) == "table" and entry.image == path then
          width = width or entry.width
          height = height or entry.height
          break
        end
      end
    end
    if (width == nil or height == nil) and type(image) == "userdata" then
      local imageSource = image --[[@as table<string, unknown>]]
      local getWidth = imageSource.getWidth --[[@as (fun(self: table<string, unknown>): number)?]]
      local getHeight = imageSource.getHeight --[[@as (fun(self: table<string, unknown>): number)?]]
      if type(getWidth) == "function" and type(getHeight) == "function" then
        width = width or getWidth(imageSource)
        height = height or getHeight(imageSource)
      end
    end
    assert(
      type(width) == "number" and type(height) == "number",
      "prepared customizer images carry dimensions at " .. path
    )
    images[path] = { image = image, width = width, height = height }
  end

  local prepared = {}
  for path, record in pairs(records) do
    local width, height = recordDims(record)
    local visual = MenuVisual.visual({
      image = path,
      width = width,
      height = height,
      offsetX = record.offsetX or 0,
      offsetY = record.offsetY or 0,
    })
    prepared[path] = PreparedMenuVisual.prepare(images, visual)
  end

  -- The page strip is the top tile rows of the page screen, drawn at
  -- the foot of the main pane like the retail layer copy.
  local pageStrip = nil
  local pageRecord = manifest.screens.page
  if pageRecord ~= nil and owner._graphics ~= nil then
    local pageVisual = MenuVisual.visual({
      image = pageRecord.image,
      width = 256,
      height = 24,
      offsetX = 0,
      offsetY = 0,
      region = { x = 0, y = 0, width = 256, height = 24 },
    })
    local pageLease = assert(images[pageRecord.image], "the page screen borrows its lease")
    local quad = owner._graphics.newQuad(0, 0, 256, 24, pageLease.width, pageLease.height)
    pageStrip = PreparedMenuVisual.prepare(images, pageVisual, quad)
  end

  local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")
  local okPrompt, prompt = pcall(YesNoPromptRenderer.newPrepared, {
    manifest = owner._uiManifest,
    graphics = owner._graphics,
    images = images,
  })
  if not okPrompt then
    return failCleanup(owner, lease, "customizer prompt failed: " .. tostring(prompt))
  end
  lease._prompt = prompt

  lease._renderer = newRenderer({
    manifest = manifest,
    prepared = prepared,
    pageStrip = pageStrip,
    text0 = owner._text0,
    prompt = prompt,
  })
  local committed = {
    manifest = manifest,
    images = images,
    text0 = owner._text0,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    prompt = prompt,
    renderer = lease._renderer,
  }
  local retire = scope:adopt(candidate)
  lease._committed = committed
  local retirementFailure = retire()
  if retirementFailure ~= nil then
    return { kind = "ready", assets = committed, retirementError = retirementFailure }
  end
  return { kind = "ready", assets = committed }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the finite customizer-plus-prompt image
-- union through one scope, builds the prompt and renderer over those
-- borrows, and commits one whole asset bundle.
---@return table<string, unknown> lease with prepare/release
function SafariAreaCustomizerPresentationResources:acquire()
  assert(not self._released, "customizer preparation is released")
  assert(self._lease == nil, "one customizer lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _promptPaths = nil,
    _prompt = nil,
    _renderer = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "customizer lease is released" }
    end
    local ok, outcome = pcall(prepareLease, owner, self)
    if not ok then
      local cleanup = owner:_releaseLeaseInterests(self)
      if cleanup ~= nil then
        return { kind = "failed", error = tostring(outcome) .. "; release: " .. tostring(cleanup) }
      end
      return { kind = "failed", error = tostring(outcome) }
    end
    return outcome
  end
  ---@return string? first cleanup failure
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    local failure = nil
    if not owner._released then
      failure = owner:_releaseLeaseInterests(self)
    end
    if owner._lease == self then
      owner._lease = nil
    end
    return failure
  end
  self._lease = lease
  return lease
end

-- Idempotent release of the field lifetime: invalidates the active
-- lease and returns every acquired image lease exactly once. Returns
-- the first cleanup failure, if any.
---@return string? first cleanup failure
function SafariAreaCustomizerPresentationResources:release()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    lease._released = true
    return self:_releaseLeaseInterests(lease)
  end
  return nil
end

return SafariAreaCustomizerPresentationResources
