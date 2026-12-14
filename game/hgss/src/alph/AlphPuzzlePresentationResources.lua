-- The lazy field-owned Alph picture-puzzle preparation leaf: one
-- finite image demand set (both panes, the hover patches, every
-- board's tile art, the cursor frames) plus the puzzle renderer
-- over borrowed owners. At most one active per-open lease exists;
-- preparation advances the shared semantic demand and one scoped
-- pooled image candidate without blocking, and release returns
-- every borrowed image exactly once. Borrowed fonts, prompt
-- renderer companions, image pool, filesystem, and derived request
-- service are never released here.

local AlphPuzzleCache = require("libs.assets.src.AlphPuzzleCache")
local AlphPuzzleSurface = require("game.hgss.src.alph.AlphPuzzleSurface")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")
local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")

---@class AlphPuzzlePresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _uiManifest table<string, unknown> borrowed field-UI manifest behind the prompt
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local AlphPuzzlePresentationResources = {}
AlphPuzzlePresentationResources.__index = AlphPuzzlePresentationResources

---@class AlphPuzzlePresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field uiManifest table<string, unknown> borrowed field-UI manifest
---@field text1 table<string, unknown> borrowed Font1 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer
---@field window table<string, unknown> borrowed window renderer

---@param opts AlphPuzzlePresentationResources.Options
---@return AlphPuzzlePresentationResources
function AlphPuzzlePresentationResources.new(opts)
  assert(type(opts) == "table", "puzzle preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "puzzle preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "puzzle preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "puzzle preparation borrows the semantic cache host")
  assert(type(opts.uiManifest) == "table", "puzzle preparation borrows the field UI manifest")
  assert(type(opts.text1) == "table", "puzzle preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "puzzle preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "puzzle preparation borrows the window renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _uiManifest = opts.uiManifest,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _lease = nil,
    _released = false,
  }, AlphPuzzlePresentationResources)
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function releaseHoverQuads(lease)
  local quads = lease._hoverQuads
  lease._hoverQuads = nil
  if quads == nil then
    return nil
  end
  local firstFailure = nil
  for _, quad in ipairs(quads) do
    -- Real LÖVE Quads are userdata: release every owned quad
    -- through the same protected drain, table double or not.
    local ok, failure = pcall(quad.release, quad)
    if not ok and firstFailure == nil then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  return firstFailure
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function releaseLeaseInterests(lease)
  local firstFailure = nil
  local function drain(release)
    local ok, failure = pcall(release)
    if not ok then
      firstFailure = firstFailure or tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    drain(function()
      return renderer:release()
    end)
  end
  drain(function()
    return releaseHoverQuads(lease)
  end)
  local prompt = lease._prompt
  lease._prompt = nil
  if prompt ~= nil then
    drain(function()
      return prompt:release()
    end)
  end
  local scope = lease._scope
  lease._scope = nil
  if scope ~= nil then
    drain(function()
      return scope:release()
    end)
  end
  lease._manifest = nil
  lease._committed = nil
  return firstFailure
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function discardLeaseInterests(lease)
  local firstFailure = nil
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    local ok, failure = pcall(renderer.release, renderer)
    if not ok then
      firstFailure = tostring(failure)
    end
  end
  local quadFailure = releaseHoverQuads(lease)
  if quadFailure ~= nil and firstFailure == nil then
    firstFailure = quadFailure
  end
  local prompt = lease._prompt
  lease._prompt = nil
  if prompt ~= nil then
    local ok, failure = pcall(prompt.release, prompt)
    if not ok and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  local scope = lease._scope
  if scope ~= nil then
    local ok, failure = pcall(scope.discard, scope)
    if not ok then
      firstFailure = firstFailure or tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  return firstFailure
end

---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failCleanup(lease, primary)
  local cleanup = discardLeaseInterests(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; release: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

-- Resolves the finite prompt image set once: the compact Yes/No
-- button visuals named by the field UI manifest.
---@param self AlphPuzzlePresentationResources
---@return string[] promptPaths
---@return string? failure
function AlphPuzzlePresentationResources:_promptPathsFor()
  local section = type(self._uiManifest) == "table" and self._uiManifest.yesNoPrompt or nil
  local shapes = type(section) == "table" and section.shapes or nil
  local compact = type(shapes) == "table" and shapes.compact or nil
  if type(compact) ~= "table" then
    return {}, "puzzle prompt section is missing from the field UI manifest"
  end
  local seen, promptPaths = {}, {}
  local assets = type(self._uiManifest.assets) == "table" and self._uiManifest.assets or {}
  for _, row in ipairs({ "yes", "no" }) do
    local states = compact[row]
    if type(states) ~= "table" then
      return {}, "puzzle prompt section carries no " .. row .. " row"
    end
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = states[state]
      local assetId = type(visual) == "table" and visual.asset or nil
      local entry = type(assetId) == "string" and assets[assetId] or nil
      local path = type(entry) == "table" and entry.image or nil
      if type(path) ~= "string" or path == "" then
        return {}, "puzzle prompt visual carries no image: " .. row .. "." .. state
      end
      if seen[path] == nil then
        seen[path] = true
        promptPaths[#promptPaths + 1] = path
      end
    end
  end
  return promptPaths, nil
end

---@param owner AlphPuzzlePresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed, adopt = lease._adopt }
  end
  local derived = owner._derivedAssets
  local request = assert(derived.requestAlphPuzzle, "puzzle preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._promptPaths == nil then
    local promptPaths, promptFailure = owner:_promptPathsFor()
    if promptFailure ~= nil then
      return failCleanup(lease, promptFailure)
    end
    lease._promptPaths = promptPaths
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(AlphPuzzleCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(lease, "alph puzzle manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths
  if lease._puzzleId ~= nil then
    -- One open draws one board: prepare its sixteen tiles plus the
    -- common panes and cursor clips, never every board's art.
    local puzzles = assert(manifest.puzzles, "the puzzle manifest carries its boards")
    local board = assert(puzzles[lease._puzzleId], "the lease names an authored board")
    paths = AlphPuzzleCache.referencedPaths({
      backgrounds = manifest.backgrounds,
      clips = manifest.clips,
      tiles = board.tiles,
    })
  else
    paths = AlphPuzzleCache.referencedPaths(manifest)
  end
  do
    local seen = {}
    for _, path in ipairs(paths) do
      seen[path] = true
    end
    for _, path in ipairs(lease._promptPaths or {}) do
      if not seen[path] then
        seen[path] = true
        paths[#paths + 1] = path
      end
    end
  end
  local scope = assert(lease._scope, "a live puzzle lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  -- The acquired leases are the only image authority: prepared
  -- visuals validate against them, and the raw tile/pulse draws
  -- borrow them directly after the dimension check below. No
  -- manifest-derived dimension map parallels the leases.
  local images = rawImages
  local function checkLeaseDimensions(record, what)
    local leaseImage = assert(images[record.image], what .. " leases resolve their acquired image: " .. record.image)
    assert(
      leaseImage.width == record.width and leaseImage.height == record.height,
      what .. " dimensions match its acquired lease: " .. record.image
    )
  end
  local puzzles = assert(manifest.puzzles, "the puzzle manifest carries its boards")
  local function checkBoardTiles(board)
    for _, tile in ipairs(assert(board.tiles, "puzzle boards carry their tiles")) do
      checkLeaseDimensions(tile, "puzzle tile")
      if tile.pulse ~= nil then
        checkLeaseDimensions(tile.pulse, "puzzle clear-pulse mask")
      end
    end
  end
  if lease._puzzleId ~= nil then
    checkBoardTiles(assert(puzzles[lease._puzzleId], "the lease names an authored board"))
  else
    for puzzleId = 0, 3 do
      checkBoardTiles(assert(puzzles[puzzleId], "puzzle boards publish: " .. puzzleId))
    end
  end

  local graphics = assert(owner._graphics, "puzzle preparation requires its host graphics namespace")
  local prepared = {}
  local function prepareRecord(record)
    if prepared[record.image] ~= nil then
      return
    end
    local visual = MenuVisual.visual({
      image = record.image,
      width = assert(record.width, "puzzle visuals carry their width"),
      height = assert(record.height, "puzzle visuals carry their height"),
      offsetX = 0,
      offsetY = 0,
    })
    prepared[record.image] = PreparedMenuVisual.prepare(rawImages, visual)
  end
  local backgrounds = assert(manifest.backgrounds, "the puzzle manifest carries its panes")
  prepareRecord(assert(backgrounds.main, "the main pane publishes"))
  prepareRecord(assert(backgrounds.sub, "the sub pane publishes"))
  prepareRecord(assert(backgrounds.subOverlay, "the sub overlay pane publishes"))
  prepareRecord(assert(backgrounds.hoverScreen, "the hover screen publishes"))
  local clips = assert(manifest.clips, "the puzzle manifest carries its clips")
  for _, clip in pairs(assert(clips.cursor, "cursor clips publish")) do
    for _, frame in ipairs(assert(clip.frames, "cursor clips carry their frames")) do
      prepareRecord(frame)
    end
  end

  local patches = {}
  for role, patch in ipairs(assert(backgrounds.hoverPatches, "hover patches publish")) do
    local region = assert(patch.region, "hover patches carry their source region")
    local visual = MenuVisual.visual({
      image = patch.image,
      width = assert(patch.width, "hover patches carry their width"),
      height = assert(patch.height, "hover patches carry their height"),
      offsetX = 0,
      offsetY = 0,
      region = { x = region.x, y = region.y, width = region.width, height = region.height },
    })
    local imageLease = assert(rawImages[patch.image], "hover patches resolve their acquired lease")
    local textureWidth = assert(imageLease.width, "hover patch leases carry their width")
    local textureHeight = assert(imageLease.height, "hover patch leases carry their height")
    local quad = graphics.newQuad(region.x, region.y, region.width, region.height, textureWidth, textureHeight)
    -- Track the derivative the moment it exists, including partial
    -- construction: every failure path drains it exactly once.
    local quads = assert(lease._hoverQuads, "puzzle leases track their hover quads")
    quads[#quads + 1] = quad
    patches[role] = PreparedMenuVisual.prepare(rawImages, visual, quad)
  end

  local okPrompt, prompt = pcall(YesNoPromptRenderer.newPrepared, {
    manifest = owner._uiManifest,
    graphics = graphics,
    images = rawImages,
  })
  if not okPrompt then
    return failCleanup(lease, "puzzle prompt failed: " .. tostring(prompt))
  end
  lease._prompt = prompt

  -- Prepared window-local positioned lines: the flavor-window
  -- hints (three authored lines each), the centered Quit label in
  -- its native window, and the confirmation message for the
  -- selected-frame window. Layout resolves once at admission;
  -- paint only reveals the confirmation glyph by glyph.
  local manifestTexts = assert(manifest.texts, "the puzzle manifest carries its texts")
  local fontDef1 = assert(owner._text1.fontDef, "puzzle confirmation text borrows the Font1 definition")
  local fontDef4 = assert(owner._text4.fontDef, "puzzle label text borrows the Font4 definition")
  local function layout(tokens, fontDef, width, x, y)
    return WindowTextLayout.layout(tokens, fontDef, { width = width, x = x, y = y })
  end
  local quitTokens = assert(manifestTexts.quit, "the Quit label publishes")
  local texts = {
    hints = {},
    quit = layout(quitTokens, fontDef4, 48, math.floor((48 - owner._text4:lineWidth(quitTokens)) / 2), 4),
    confirmQuit = layout(assert(manifestTexts.confirmQuit, "the quit confirmation publishes"), fontDef1, 216, 0, 0),
  }
  for puzzleId = 0, 3 do
    texts.hints[puzzleId] =
      layout(assert(manifestTexts.hints[puzzleId], "hints publish per board"), fontDef4, 192, 0, 0)
  end
  local function prepareLines(lines, font)
    for _, line in ipairs(lines) do
      font:prepareLineQuads(line.tokens)
    end
  end
  prepareLines(texts.quit, owner._text4)
  for puzzleId = 0, 3 do
    prepareLines(texts.hints[puzzleId], owner._text4)
  end
  prepareLines(texts.confirmQuit, owner._text1)

  -- Prepared cursor clips carry the manifest playback policy into
  -- the shared MenuVisual sampler; the screen owns each sequence's
  -- elapsed clock and resets it on selection.
  local preparedClips = {}
  for sequence, clip in pairs(assert(clips.cursor, "cursor clips publish")) do
    local frames = {}
    for _, frame in ipairs(assert(clip.frames, "cursor clips carry their frames")) do
      frames[#frames + 1] = {
        visual = MenuVisual.visual({
          image = frame.image,
          width = frame.width,
          height = frame.height,
          offsetX = frame.offsetX,
          offsetY = frame.offsetY,
        }),
        durationTicks = frame.ticks,
      }
    end
    preparedClips[sequence] = MenuVisual.prepareClip({
      frames = frames,
      direction = "forward",
      playback = clip.playback == "loop" and "loop" or "once",
      loopFrom = clip.loopFrom,
    })
  end

  -- The clear-pulse masks ride the same scoped leases as the tiles
  -- (the manifest names one pulse record per tile), so the renderer
  -- borrows them from the same lease map and releases nothing itself.
  local okRenderer, renderer = pcall(AlphPuzzleSurface.newRenderer, {
    manifest = manifest,
    prepared = prepared,
    texts = texts,
    clips = preparedClips,
    patches = patches,
    leases = images,
    pulseLeases = images,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    prompt = prompt,
  })
  if not okRenderer then
    return failCleanup(lease, "alph puzzle renderer failed: " .. tostring(renderer))
  end
  lease._renderer = renderer
  local committed = {
    manifest = manifest,
    images = images,
    text1 = owner._text1,
    text4 = owner._text4,
    prompt = prompt,
    renderer = renderer,
  }
  lease._committed = committed
  -- The candidate stays unadopted until the screen publishes its
  -- validated plan whole; adoption and old-generation retirement
  -- then happen together, exactly once. A lease released before
  -- adoption discards the candidate through the scope instead.
  local adopted = false
  ---@return string? first retirement cleanup failure
  local function adopt()
    if adopted then
      return nil
    end
    adopted = true
    local retire = scope:adopt(candidate)
    return retire()
  end
  lease._adopt = adopt
  return { kind = "ready", assets = committed, adopt = adopt }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the requested board's tiles plus the
-- common puzzle art through one scope, builds the prompt and
-- renderer over those borrows, and commits one whole asset bundle.
-- A second concurrent acquire is a composition error.
---@param puzzleId integer? authored board the lease will draw
---@return table<string, unknown> lease with prepare/release
function AlphPuzzlePresentationResources:acquire(puzzleId)
  assert(not self._released, "puzzle preparation is released")
  assert(self._lease == nil, "one puzzle lease owns the presented lifetime")
  assert(
    puzzleId == nil or (type(puzzleId) == "number" and puzzleId % 1 == 0 and puzzleId >= 0 and puzzleId <= 3),
    "puzzle leases name an authored board"
  )
  local owner = self
  local lease = {
    _owner = owner,
    _puzzleId = puzzleId,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _renderer = nil,
    _prompt = nil,
    _promptPaths = nil,
    _committed = nil,
    _adopt = nil,
    _hoverQuads = {},
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "puzzle lease is released" }
    end
    local ok, outcome = pcall(prepareLease, owner, self)
    if not ok then
      local cleanup = releaseLeaseInterests(self)
      if cleanup ~= nil then
        return { kind = "failed", error = tostring(outcome) .. "; release: " .. tostring(cleanup) }
      end
      return { kind = "failed", error = tostring(outcome) }
    end
    return outcome
  end
  --- Releases the per-open lease, returning every acquired image
  -- lease exactly once after the owned renderer and prompt
  -- release. Returns the first cleanup failure, if any.
  ---@return string? first cleanup failure
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    local failure = nil
    if not owner._released then
      failure = releaseLeaseInterests(self)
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
-- lease and returns every acquired image lease exactly once,
-- releasing only the owned renderer and prompt. Borrowed fonts,
-- image pool, filesystem, and derived request service stay alive.
---@return string? first cleanup failure
function AlphPuzzlePresentationResources:release()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    lease._released = true
    return releaseLeaseInterests(lease)
  end
  return nil
end

return AlphPuzzlePresentationResources
