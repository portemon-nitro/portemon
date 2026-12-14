-- The lazy field-owned Unown Report preparation leaf: one finite
-- image demand set (both panes and overlays, the book and arrow
-- clips, every form icon) plus the book renderer over borrowed
-- owners. At most one active per-open lease exists; preparation
-- advances the shared semantic demand and one scoped pooled image
-- candidate without blocking, and release returns every borrowed
-- image exactly once. Borrowed fonts, image pool, filesystem, and
-- derived request service are never released here.

local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")
local UnownReportCache = require("libs.assets.src.UnownReportCache")
local UnownReportSurface = require("game.hgss.src.alph.UnownReportSurface")

---@class UnownReportPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text3 table<string, unknown> borrowed Font3 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local UnownReportPresentationResources = {}
UnownReportPresentationResources.__index = UnownReportPresentationResources

---@class UnownReportPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field text0 table<string, unknown> borrowed Font0 renderer
---@field text3 table<string, unknown> borrowed Font3 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer

---@param opts UnownReportPresentationResources.Options
---@return UnownReportPresentationResources
function UnownReportPresentationResources.new(opts)
  assert(type(opts) == "table", "report preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "report preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "report preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "report preparation borrows the semantic cache host")
  assert(type(opts.text0) == "table", "report preparation borrows the Font0 renderer")
  assert(type(opts.text3) == "table", "report preparation borrows the Font3 renderer")
  assert(type(opts.text4) == "table", "report preparation borrows the Font4 renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _text0 = opts.text0,
    _text3 = opts.text3,
    _text4 = opts.text4,
    _lease = nil,
    _released = false,
  }, UnownReportPresentationResources)
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function releaseLeaseInterests(lease)
  local firstFailure = nil
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    local ok, failure = pcall(renderer.release, renderer)
    if not ok then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  local scope = lease._scope
  lease._scope = nil
  if scope ~= nil then
    local ok, failure = pcall(scope.release, scope)
    if not ok and firstFailure == nil then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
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

---@param owner UnownReportPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed, adopt = lease._adopt }
  end
  local derived = owner._derivedAssets
  local request = assert(derived.requestUnownReport, "report preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(UnownReportCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(lease, "unown report manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths = UnownReportCache.referencedPaths(manifest)
  local scope = assert(lease._scope, "a live report lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  -- The committed bundle keeps the lease handles themselves: the
  -- visual preparer validates requested geometry against each
  -- lease's actual dimensions, so no manifest-derived dimensions
  -- are ever substituted for the acquired reality.
  local images = rawImages

  local prepared = {}
  local function prepareRecord(record)
    if prepared[record.image] ~= nil then
      return
    end
    local visual = MenuVisual.visual({
      image = record.image,
      width = assert(record.width, "report visuals carry their width"),
      height = assert(record.height, "report visuals carry their height"),
      offsetX = 0,
      offsetY = 0,
    })
    prepared[record.image] = PreparedMenuVisual.prepare(rawImages, visual)
  end
  local backgrounds = assert(manifest.backgrounds, "the report manifest carries its panes")
  for _, role in ipairs({ "main", "mainCover", "mainForms", "mainInfo", "sub", "subCover", "subForms", "subInfo" }) do
    prepareRecord(assert(backgrounds[role], "report panes publish: " .. role))
  end
  local clips = assert(manifest.clips, "the report manifest carries its clips")
  for _, group in ipairs({ clips.book, clips.previous, clips.next }) do
    for _, clip in pairs(assert(group, "report clip groups publish")) do
      for _, frame in ipairs(assert(clip.frames, "report clips carry their frames")) do
        prepareRecord(frame)
      end
    end
  end
  for form = 0, 27 do
    prepareRecord(assert(manifest.icons[form], "report icons publish every form"))
  end

  -- Prepared window-local positioned lines: every bank-1 message
  -- the book prints lays out here, at admission, through its source
  -- window width and native print origin, so authored breaks,
  -- CURSOR_Y pins, and ALN_CENTER alignment are resolved once from
  -- the formatted tokens and paint never reconstructs them. The
  -- level-7 inscription (message 15) prints in font 3 at its own
  -- CURSOR_Y pin alongside its font-0 neighbours.
  local messages = assert(manifest.messages, "the report manifest carries its messages")
  local projection = assert(lease._projection, "report leases snapshot their projection")
  local fontDef0 = assert(owner._text0.fontDef, "report body text borrows the Font0 definition")
  local fontDef3 = assert(owner._text3.fontDef, "report inscription text borrows the Font3 definition")
  local fontDef4 = assert(owner._text4.fontDef, "report title text borrows the Font4 definition")
  local function layout(tokens, fontDef, width, x, y)
    return WindowTextLayout.layout(tokens, fontDef, { width = width, x = x, y = y })
  end
  local nameTokens = UnownReportSurface.glyphTokens(projection.playerName, fontDef0)
  local titleTokens = assert(messages[0], "the title publishes")
  local texts = {
    title = layout(titleTokens, fontDef4, 48, math.floor((48 - owner._text4:lineWidth(titleTokens)) / 2), 0),
    coverGreeting = layout(assert(messages[1], "cover greeting publishes"), fontDef0, 192, 0, 56),
    coverName = layout(nameTokens, fontDef0, 192, 176 - owner._text0:lineWidth(nameTokens), 72),
    coverCountLabel = layout(assert(messages[3], "cover count label publishes"), fontDef0, 192, 4, 60),
    coverCount = layout(
      UnownReportSurface.formatTemplate(
        assert(messages[4], "the cover count template publishes"),
        { string.format("%2d", projection.count) },
        fontDef0
      ),
      fontDef0,
      192,
      4,
      76
    ),
    footerByPage = {},
    formNames = {},
    info = {},
  }
  for page = 0, projection.total - 1 do
    texts.footerByPage[page] = layout(
      UnownReportSurface.formatTemplate(
        assert(messages[5], "the page footer publishes"),
        { tostring(page + 1), tostring(projection.total) },
        fontDef0
      ),
      fontDef0,
      24,
      0,
      0
    )
  end
  for messageId = 20, 47 do
    texts.formNames[messageId] = layout(assert(messages[messageId], "form names publish"), fontDef0, 192, 48, 0)
  end
  for messageId = 6, 19 do
    local inscription = messageId == 15
    texts.info[messageId] = {
      font3 = inscription,
      lines = layout(
        assert(messages[messageId], "research text publishes"),
        inscription and fontDef3 or fontDef0,
        192,
        4,
        inscription and 0 or 24
      ),
    }
  end
  -- The finite book lines materialize their glyph quads here, at
  -- admission, so no paint ever allocates glyph geometry.
  local function prepareLines(lines, font)
    for _, line in ipairs(lines) do
      font:prepareLineQuads(line.tokens)
    end
  end
  prepareLines(texts.title, owner._text4)
  prepareLines(texts.coverGreeting, owner._text0)
  prepareLines(texts.coverName, owner._text0)
  prepareLines(texts.coverCountLabel, owner._text0)
  prepareLines(texts.coverCount, owner._text0)
  for _, lines in pairs(texts.footerByPage) do
    prepareLines(lines, owner._text0)
  end
  for _, lines in pairs(texts.formNames) do
    prepareLines(lines, owner._text0)
  end
  for _, entry in pairs(texts.info) do
    prepareLines(entry.lines, entry.font3 and owner._text3 or owner._text0)
  end

  -- Prepared clips carry the manifest's playback policy and loop
  -- start into the shared MenuVisual sampler; the screen owns each
  -- clip's elapsed clock and resets it on sequence selection.
  local function prepareClip(clip)
    local frames = {}
    for _, frame in ipairs(assert(clip.frames, "report clips carry their frames")) do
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
    return MenuVisual.prepareClip({
      frames = frames,
      direction = "forward",
      playback = clip.playback == "loop" and "loop" or "once",
      loopFrom = clip.loopFrom,
    })
  end
  local preparedClips = { book = {}, previous = {}, next = {} }
  for _, groupName in ipairs({ "book", "previous", "next" }) do
    for sequence, clip in pairs(assert(clips[groupName], "report clip groups publish")) do
      preparedClips[groupName][sequence] = prepareClip(clip)
    end
  end

  local okRenderer, renderer = pcall(UnownReportSurface.newRenderer, {
    manifest = manifest,
    prepared = prepared,
    texts = texts,
    clips = preparedClips,
    text0 = owner._text0,
    text3 = owner._text3,
    text4 = owner._text4,
  })
  if not okRenderer then
    return failCleanup(lease, "unown report renderer failed: " .. tostring(renderer))
  end
  lease._renderer = renderer
  local committed = {
    manifest = manifest,
    images = images,
    text0 = owner._text0,
    text3 = owner._text3,
    text4 = owner._text4,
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
-- semantic demand, admits the finite book art through one scope,
-- builds the renderer over those borrows, and commits one whole
-- asset bundle. A second concurrent acquire is a composition
-- error.
---@param projection table<string, unknown> detached snapshot the lease will draw
---@return table<string, unknown> lease with prepare/release
function UnownReportPresentationResources:acquire(projection)
  assert(not self._released, "report preparation is released")
  assert(self._lease == nil, "one report lease owns the presented lifetime")
  assert(type(projection) == "table", "report leases snapshot their projection")
  local owner = self
  local lease = {
    _owner = owner,
    _projection = projection,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _renderer = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "report lease is released" }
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
  -- lease exactly once after the owned renderer releases. Returns
  -- the first cleanup failure, if any.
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
-- releasing only the owned renderer. Borrowed fonts, image pool,
-- filesystem, and derived request service stay alive.
---@return string? first cleanup failure
function UnownReportPresentationResources:release()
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

return UnownReportPresentationResources
