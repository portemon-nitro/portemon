-- Composable prepared menu visuals: one declared selection tree derives
-- bounded image and quad demand through the existing image scope and a
-- matching prepared tree, with owned derivative lifetime. Declarations
-- and prepared leaves are opaque tokens; their canonical facts live in
-- private side tables, so caller mutation of inputs or result groups
-- cannot rewrite an admitted selection and no raw lease or quad is ever
-- handed out. A candidate is drawn only after adoption publishes its
-- generation; superseded, discarded, and released handles fail loudly.
-- The bundle borrows its pool and graphics explicitly and performs no
-- acquisition or allocation at paint time.

local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")

---@class MenuVisualDeclaration
---@class MenuClipDeclaration
---@class PreparedBundleVisual
---@class PreparedBundleClip
---@class MenuVisualBundleCandidate

---@class MenuVisualBundleScope
---@field _graphics table<string, unknown>
---@field _inner MenuImageScope
---@field _closed boolean
---@field _busy boolean
---@field _retirementOutstanding boolean
---@field _committed table<string, unknown>?
---@field _stage table<string, unknown>?
---@field _retiring table<string, unknown>?

local MenuVisualBundle = {}

---@type table<table, table<string, unknown>>
local declarationByToken = setmetatable({}, { __mode = "k" })
---@type table<table, table<string, unknown>>
local preparedByToken = setmetatable({}, { __mode = "k" })
---@type table<table, table<string, unknown>>
local candidateByToken = setmetatable({}, { __mode = "k" })

local PreparedImage = {}
PreparedImage.__index = PreparedImage
local PreparedClip = {}
PreparedClip.__index = PreparedClip
local Scope = {}
Scope.__index = Scope

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param visual MenuVisualRecord
---@return MenuVisualRecord
local function copyVisual(visual)
  local copy = {
    image = visual.image,
    width = visual.width,
    height = visual.height,
    offsetX = visual.offsetX,
    offsetY = visual.offsetY,
  }
  if visual.region ~= nil then
    copy.region = {
      x = visual.region.x,
      y = visual.region.y,
      width = visual.region.width,
      height = visual.region.height,
    }
  end
  return copy
end

---@param clip MenuVisualPreparedClip
---@return MenuVisualPreparedClip
local function copyClip(clip)
  local frames = {}
  for index, frame in ipairs(clip.frames) do
    frames[index] = { visual = copyVisual(frame.visual), durationTicks = frame.durationTicks }
  end
  return {
    frames = frames,
    direction = clip.direction,
    playback = clip.playback,
    loopFrom = clip.loopFrom,
    totalTicks = clip.totalTicks,
    suffixTicks = clip.suffixTicks,
  }
end

---@param left MenuVisualRecord
---@param right MenuVisualRecord
---@return boolean
local function visualsEqual(left, right)
  if
    left.image ~= right.image
    or left.width ~= right.width
    or left.height ~= right.height
    or left.offsetX ~= right.offsetX
    or left.offsetY ~= right.offsetY
  then
    return false
  end
  local leftRegion = left.region
  local rightRegion = right.region
  if leftRegion == nil or rightRegion == nil then
    return leftRegion == nil and rightRegion == nil
  end
  return leftRegion.x == rightRegion.x
    and leftRegion.y == rightRegion.y
    and leftRegion.width == rightRegion.width
    and leftRegion.height == rightRegion.height
end

---@param left MenuVisualPreparedClip
---@param right MenuVisualPreparedClip
---@return boolean
local function clipsEqual(left, right)
  if
    left.direction ~= right.direction
    or left.playback ~= right.playback
    or left.loopFrom ~= right.loopFrom
    or #left.frames ~= #right.frames
  then
    return false
  end
  for index, frame in ipairs(left.frames) do
    local other = right.frames[index]
    if frame.durationTicks ~= other.durationTicks or not visualsEqual(frame.visual, other.visual) then
      return false
    end
  end
  return true
end

---@param left table<string, unknown>
---@param right table<string, unknown>
---@return boolean
local function snapshotsEqual(left, right)
  local leftType = left.type
  if leftType ~= right.type then
    return false
  end
  if leftType == "false" then
    return true
  end
  if leftType == "image" then
    return visualsEqual(left.visual --[[@as MenuVisualRecord]], right.visual --[[@as MenuVisualRecord]])
  end
  if leftType == "clip" then
    return clipsEqual(left.clip --[[@as MenuVisualPreparedClip]], right.clip --[[@as MenuVisualPreparedClip]])
  end
  local leftEntries = left.entries --[[@as table[] ]]
  local rightEntries = right.entries --[[@as table[] ]]
  if #leftEntries ~= #rightEntries then
    return false
  end
  if #leftEntries > 0 and left.isArray ~= right.isArray then
    return false
  end
  for index, entry in ipairs(leftEntries) do
    local other = rightEntries[index]
    if entry.key ~= other.key or not snapshotsEqual(entry.node, other.node) then
      return false
    end
  end
  return true
end

-- Admits one selection subtree into a detached canonical snapshot.
-- Groups are plain tables; leaves are authenticated declarations or
-- explicit false. Shared acyclic subgroups are admitted again after
-- the active stack unwinds; a group already on the stack is a cycle.
---@param value unknown
---@param breadcrumb string
---@param active table<table, boolean>
---@return table<string, unknown>
local function admitNode(value, breadcrumb, active)
  if value == false then
    return { type = "false" }
  end
  assert(type(value) == "table", "menu visual selection at " .. breadcrumb .. " must be a group, declaration, or false")
  local declaration = declarationByToken[
    value --[[@as table]]
  ]
  if declaration ~= nil then
    if declaration.kind == "clip" then
      return {
        type = "clip",
        clip = copyClip(declaration.clip --[[@as MenuVisualPreparedClip]]),
      }
    end
    return {
      type = "image",
      visual = copyVisual(declaration.visual --[[@as MenuVisualRecord]]),
    }
  end
  assert(preparedByToken[
    value --[[@as table]]
  ] == nil, "menu visual selection at " .. breadcrumb .. " cannot reuse a prepared visual")
  assert(getmetatable(value) == nil, "menu visual selection at " .. breadcrumb .. " must be a plain group")
  assert(active[
    value --[[@as table]]
  ] ~= true, "menu visual selection at " .. breadcrumb .. " is cyclic")

  local group = value --[[@as table<string|integer, unknown>]]
  local keys = {}
  local hasString = false
  local hasArray = false
  local count = 0
  for key in pairs(group) do
    count = count + 1
    if type(key) == "string" then
      assert(key ~= "", "menu visual selection at " .. breadcrumb .. " has an empty field name")
      hasString = true
    else
      assert(
        isInteger(key) and key --[[@as integer]] >= 1,
        "menu visual selection at " .. breadcrumb .. " has an invalid field name " .. tostring(key)
      )
      hasArray = true
    end
    keys[#keys + 1] = key
  end
  assert(not (hasString and hasArray), "menu visual selection at " .. breadcrumb .. " mixes named and array fields")
  active[group] = true
  local entries = {}
  if hasArray then
    assert(count == #group, "menu visual selection at " .. breadcrumb .. " array fields are dense")
    for index = 1, count do
      local childBreadcrumb = breadcrumb .. "[" .. index .. "]"
      entries[index] = { key = index, node = admitNode(group[index], childBreadcrumb, active) }
    end
  else
    table.sort(keys)
    for _, key in ipairs(keys) do
      local name = key --[[@as string]]
      entries[#entries + 1] = { key = name, node = admitNode(group[name], breadcrumb .. "." .. name, active) }
    end
  end
  active[group] = nil
  return { type = "group", isArray = hasArray, entries = entries }
end

---@param selection unknown
---@return table<string, unknown>
local function admitSelection(selection)
  assert(type(selection) == "table", "a menu visual selection is a root group")
  assert(declarationByToken[
    selection --[[@as table]]
  ] == nil and preparedByToken[
    selection --[[@as table]]
  ] == nil, "a bare visual declaration cannot be the root group")
  local snapshot = admitNode(selection, "selection", {})
  assert(snapshot.type == "group", "a menu visual selection is a root group")
  return snapshot
end

---@param allowance unknown
---@return { remaining: integer }
local function admitAllowance(allowance)
  assert(
    type(allowance) == "table" and isInteger(allowance.remaining) and allowance.remaining --[[@as integer]] >= 0,
    "menu visual preparation allowance carries a nonnegative integer budget"
  )
  return allowance --[[@as { remaining: integer } ]]
end

-- Flattens a snapshot into deterministic work (ascending array index,
-- sorted map keys) and assigns one occurrence id per image or clip
-- leaf in the same order the prepared tree is built.
---@param snapshot table<string, unknown>
---@return table[] works
---@return string[] paths sorted unique logical paths
local function flattenWorks(snapshot)
  local works = {}
  local pathSet = {}
  local occurrence = 0
  local function addVisualPath(visual)
    pathSet[visual.image] = true
  end
  local function visit(node, breadcrumb)
    if node.type == "false" then
      return
    end
    if node.type == "image" then
      occurrence = occurrence + 1
      local visual = node.visual --[[@as MenuVisualRecord]]
      addVisualPath(visual)
      works[#works + 1] = { kind = "image", occurrence = occurrence, visual = visual, role = breadcrumb }
      return
    end
    if node.type == "clip" then
      occurrence = occurrence + 1
      local clip = node.clip --[[@as MenuVisualPreparedClip]]
      for frameIndex, frame in ipairs(clip.frames) do
        addVisualPath(frame.visual)
        works[#works + 1] = {
          kind = "frame",
          occurrence = occurrence,
          frameIndex = frameIndex,
          visual = frame.visual,
          role = breadcrumb .. ".frame[" .. frameIndex .. "]",
        }
      end
      works[#works + 1] = { kind = "clip", occurrence = occurrence, clip = clip, role = breadcrumb }
      return
    end
    local entries = node.entries --[[@as table[] ]]
    for _, entry in ipairs(entries) do
      local childBreadcrumb = node.isArray and (breadcrumb .. "[" .. tostring(entry.key) .. "]")
        or (breadcrumb .. "." .. tostring(entry.key))
      -- The root breadcrumb is "selection"; role text stays readable.
      if breadcrumb == "selection" then
        childBreadcrumb = node.isArray and ("[" .. tostring(entry.key) .. "]") or tostring(entry.key)
      end
      visit(entry.node, childBreadcrumb)
    end
  end
  visit(snapshot, "selection")
  local paths = {}
  for path in pairs(pathSet) do
    paths[#paths + 1] = path
  end
  table.sort(paths)
  return works, paths
end

---@param snapshot table<string, unknown>
---@param tokenByOccurrence table<integer, unknown>
---@return unknown
local function buildAssets(snapshot, tokenByOccurrence)
  local occurrence = 0
  local function build(node)
    if node.type == "false" then
      return false
    end
    if node.type == "image" or node.type == "clip" then
      occurrence = occurrence + 1
      return tokenByOccurrence[occurrence]
    end
    local out = {}
    local entries = node.entries --[[@as table[] ]]
    for _, entry in ipairs(entries) do
      out[entry.key] = build(entry.node)
    end
    return out
  end
  return build(snapshot)
end

---@param quad unknown
---@return string? first release failure
local function releaseQuad(quad)
  if quad == nil then
    return nil
  end
  local release = (quad --[[@as table<string, unknown>]]).release
  if type(release) ~= "function" then
    return nil
  end
  local ok, failure = pcall(release, quad)
  if not ok then
    return tostring(failure)
  end
  return nil
end

---@param quads unknown[]
---@return string? first cleanup failure
local function releaseQuads(quads)
  local firstFailure = nil
  for _, quad in ipairs(quads) do
    local failure = releaseQuad(quad)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  return firstFailure
end

---@param tokens unknown[]
local function invalidateTokens(tokens)
  for _, token in ipairs(tokens) do
    local record = preparedByToken[
      token --[[@as table]]
    ]
    if record ~= nil then
      record.state = "invalid"
      record.prepared = nil
      record.quad = nil
      record.clip = nil
      record.frameTokens = nil
    end
  end
end

---@param scope MenuVisualBundleScope
---@return string? first cleanup failure from the lower scope discard
local function discardLower(scope)
  local ok, result = pcall(function()
    return scope._inner:discard()
  end)
  if not ok then
    return tostring(result)
  end
  if type(result) == "string" then
    return result
  end
  return nil
end

---@param scope MenuVisualBundleScope
---@param stage table<string, unknown>
---@return string? first cleanup failure
local function dropStage(scope, stage)
  invalidateTokens(stage.tokens --[[@as table[] ]])
  local candidateToken = stage.candidateToken --[[@as table?]]
  if candidateToken ~= nil then
    local candidate = candidateByToken[candidateToken]
    if candidate ~= nil then
      candidate.valid = false
      candidate.stage = nil
    end
  end
  if scope._stage == stage then
    scope._stage = nil
  end
  if stage.noop == true then
    return nil
  end
  local firstFailure = releaseQuads(stage.newQuads --[[@as table[] ]])
  local lowerFailure = discardLower(scope)
  if firstFailure == nil then
    firstFailure = lowerFailure
  end
  return firstFailure
end

---@param graphics unknown
---@param visual unknown
---@param x unknown
---@param y unknown
local function drawLeaf(graphics, visual, x, y)
  local record = type(visual) == "table" and preparedByToken[
    visual --[[@as table]]
  ] or nil
  assert(record ~= nil and record.kind == "image", "only an authentic prepared visual can draw")
  assert(record.state == "committed", "a prepared visual draws only after its generation is adopted")
  local scope = record.scope --[[@as MenuVisualBundleScope]]
  assert(graphics == scope._graphics, "a prepared visual draws only through its injected graphics host")
  assert(isInteger(x) and isInteger(y), "a prepared visual anchor must be finite integers")
  PreparedMenuVisual.drawPrepared(
    graphics --[[@as love.graphics]],
    record.prepared --[[@as PreparedMenuVisualRecord]],
    {
      x = x --[[@as integer]],
      y = y --[[@as integer]],
    }
  )
end

---@param graphics love.graphics
---@param x number validated as a finite integer by drawLeaf
---@param y number validated as a finite integer by drawLeaf
function PreparedImage:draw(graphics, x, y)
  drawLeaf(graphics, self, x, y)
end

---@param token PreparedBundleClip
---@return table<string, unknown>
local function clipRecordOf(token)
  local record = preparedByToken[
    token --[[@as table]]
  ]
  assert(record ~= nil and record.kind == "clip", "an authentic prepared clip is required")
  assert(record.state == "staged" or record.state == "committed", "a prepared clip is no longer live")
  return record
end

---@param tick integer
---@return PreparedBundleVisual
function PreparedClip:sample(tick)
  local record = clipRecordOf(self)
  local _, index = MenuVisual.sample(record.clip --[[@as MenuVisualPreparedClip]], tick --[[@as integer]])
  local frames = record.frameTokens --[[@as table[] ]]
  return frames[index] --[[@as PreparedBundleVisual]]
end

---@param index integer
---@return PreparedBundleVisual
function PreparedClip:frame(index)
  local record = clipRecordOf(self)
  assert(isInteger(index), "a clip frame index must be an integer")
  local frames = record.frameTokens --[[@as table[] ]]
  assert(index >= 1 and index <= #frames, "a clip frame index addresses a prepared frame")
  return frames[index] --[[@as PreparedBundleVisual]]
end

---@param record MenuVisualRecord
---@return MenuVisualDeclaration
function MenuVisualBundle.image(record)
  local visual = MenuVisual.visual(record)
  local token = {} --[[@as MenuVisualDeclaration]]
  declarationByToken[token] = { kind = "image", visual = visual }
  return token
end

---@param spec { frames: { visual: MenuVisualRecord, durationTicks: integer }[], direction: string, playback: string, loopFrom: integer }
---@return MenuClipDeclaration
function MenuVisualBundle.clip(spec)
  local clip = MenuVisual.prepareClip(spec)
  local token = {} --[[@as MenuClipDeclaration]]
  declarationByToken[token] = { kind = "clip", clip = clip }
  return token
end

---@param graphics love.graphics
---@param visual PreparedBundleVisual
---@param x number validated as a finite integer by drawLeaf
---@param y number validated as a finite integer by drawLeaf
function MenuVisualBundle.drawPrepared(graphics, visual, x, y)
  drawLeaf(graphics, visual, x, y)
end

---@param pool table<string, unknown>
---@param graphics love.graphics
---@return MenuVisualBundleScope
function MenuVisualBundle.new(pool, graphics)
  assert(
    type(graphics) == "table" and type(graphics.newQuad) == "function",
    "a menu visual bundle requires its graphics host"
  )
  local scope = setmetatable({
    _graphics = graphics, --[[@as table<string, unknown>]]
    _inner = MenuImageScope.new(pool --[[@as MenuImageScopePool]]),
    _closed = false,
    _busy = false,
    _retirementOutstanding = false,
    _committed = nil,
    _stage = nil,
    _retiring = nil,
  }, Scope) --[[@as MenuVisualBundleScope]]
  return scope
end

---@param self MenuVisualBundleScope
---@param stage table<string, unknown>
---@param primary string
---@return table<string, unknown> failed outcome
local function failStage(self, stage, primary)
  local cleanup = dropStage(self, stage)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; " .. cleanup }
  end
  return { kind = "failed", error = primary }
end

---@param quadByLease table<table, table<string, unknown>>
---@param lease table<string, unknown>
---@param key string
---@return unknown quad
local function lookupQuadIn(quadByLease, lease, key)
  local byKey = quadByLease[lease]
  if byKey == nil then
    return nil
  end
  return byKey[key]
end

---@param self MenuVisualBundleScope
---@param stage table<string, unknown>
---@param allowance { remaining: integer }
---@return table<string, unknown> pending or ready outcome
local function processWork(self, stage, allowance)
  local works = stage.works --[[@as table[] ]]
  local images = stage.images --[[@as table<string, table<string, unknown>> ]]
  local committed = self._committed
  while
    stage.nextWork --[[@as integer]]
    <= #works
  do
    local item = works[
      stage.nextWork --[[@as integer]]
    ]
    if item.kind == "clip" then
      local frames = stage
        .clipFrames --[[@as table<integer, table[]>]]
        [
          item.occurrence --[[@as integer]]
        ] or {}
      local token = setmetatable({}, PreparedClip) --[[@as PreparedBundleClip]]
      preparedByToken[token] = {
        scope = self,
        kind = "clip",
        state = "staged",
        clip = item.clip,
        frameTokens = frames,
      }
      local tokens = stage.tokens --[[@as table[] ]]
      tokens[#tokens + 1] = token
      local byOccurrence = stage.tokenByOccurrence --[[@as table<integer, unknown> ]]
      byOccurrence[
        item.occurrence --[[@as integer]]
      ] = token
      stage.nextWork = stage.nextWork --[[@as integer]] + 1
    else
      local visual = item.visual --[[@as MenuVisualRecord]]
      local quad = nil
      if visual.region ~= nil then
        local region = visual.region --[[@as { x: integer, y: integer, width: integer, height: integer }]]
        local lease = images[visual.image]
        assert(lease ~= nil, "menu visual preparation requires a lease for " .. visual.image)
        local key = table.concat({
          tostring(region.x),
          ",",
          tostring(region.y),
          ",",
          tostring(region.width),
          ",",
          tostring(region.height),
          ",",
          tostring(lease.width),
          ",",
          tostring(lease.height),
        }, "")
        local stageByLease = stage.quadByLease --[[@as table<table, table<string, unknown>> ]]
        quad = lookupQuadIn(stageByLease, lease, key)
        if quad == nil and committed ~= nil then
          quad = lookupQuadIn(committed.quadByLease --[[@as table<table, table<string, unknown>> ]], lease, key)
        end
        if quad == nil then
          if allowance.remaining <= 0 then
            return { kind = "pending" }
          end
          allowance.remaining = allowance.remaining - 1
          local newQuad = self._graphics.newQuad --[[@as function]]
          local ok, created = pcall(newQuad, region.x, region.y, region.width, region.height, lease.width, lease.height)
          if not ok then
            return failStage(
              self,
              stage,
              "menu visual preparation failed at "
                .. visual.image
                .. " ("
                .. tostring(item.role)
                .. "): "
                .. tostring(created)
            )
          end
          quad = created
          local newQuads = stage.newQuads --[[@as table[] ]]
          newQuads[#newQuads + 1] = quad
        end
        local byLease = stageByLease[lease]
        if byLease == nil then
          byLease = {}
          stageByLease[lease] = byLease
        end
        byLease[key] = quad
        local effectiveSet = stage.effectiveSet --[[@as table<table, boolean> ]]
        if
          effectiveSet[
            quad --[[@as table]]
          ] ~= true
        then
          effectiveSet[
            quad --[[@as table]]
          ] = true
          local effective = stage.effectiveQuads --[[@as table[] ]]
          effective[#effective + 1] = quad
        end
      end
      local ok, prepared = pcall(PreparedMenuVisual.prepare, images, visual, quad)
      if not ok then
        return failStage(
          self,
          stage,
          "menu visual preparation failed at "
            .. visual.image
            .. " ("
            .. tostring(item.role)
            .. "): "
            .. tostring(prepared)
        )
      end
      local token = setmetatable({}, PreparedImage) --[[@as PreparedBundleVisual]]
      preparedByToken[token] = {
        scope = self,
        kind = "image",
        state = "staged",
        prepared = prepared,
        visual = visual,
        quad = quad,
      }
      local tokens = stage.tokens --[[@as table[] ]]
      tokens[#tokens + 1] = token
      if item.kind == "frame" then
        local clipFrames = stage.clipFrames --[[@as table<integer, table[]>]]
        local occurrence = item.occurrence --[[@as integer]]
        local frames = clipFrames[occurrence]
        if frames == nil then
          frames = {}
          clipFrames[occurrence] = frames
        end
        frames[
          item.frameIndex --[[@as integer]]
        ] = token
      else
        local byOccurrence = stage.tokenByOccurrence --[[@as table<integer, unknown> ]]
        byOccurrence[
          item.occurrence --[[@as integer]]
        ] = token
      end
      stage.nextWork = stage.nextWork --[[@as integer]] + 1
    end
  end
  stage.assets = buildAssets(
    stage.snapshot --[[@as table<string, unknown>]],
    stage.tokenByOccurrence --[[@as table<integer, unknown> ]]
  )
  stage.ready = true
  local candidateToken = {} --[[@as MenuVisualBundleCandidate]]
  stage.candidateToken = candidateToken
  candidateByToken[candidateToken] = {
    scope = self,
    stage = stage,
    noop = false,
    consumed = false,
    valid = true,
  }
  return {
    kind = "ready",
    candidate = candidateToken,
    assets = stage.assets,
  }
end

---@param self MenuVisualBundleScope
---@param snapshot table<string, unknown>
---@param allowance { remaining: integer }
---@return table<string, unknown>
local function prepareInternal(self, snapshot, allowance)
  local stage = self._stage
  if
    stage ~= nil and snapshotsEqual(stage.snapshot --[[@as table<string, unknown>]], snapshot)
  then
    if stage.ready == true then
      return {
        kind = "ready",
        candidate = stage.candidateToken,
        assets = stage.assets,
      }
    end
  else
    if stage ~= nil then
      local cleanup = dropStage(self, stage)
      if cleanup ~= nil then
        return { kind = "failed", error = cleanup }
      end
      stage = nil
    end
    local committed = self._committed
    if
      committed ~= nil and snapshotsEqual(committed.snapshot --[[@as table<string, unknown>]], snapshot)
    then
      local candidateToken = {} --[[@as MenuVisualBundleCandidate]]
      local noopStage = {
        snapshot = snapshot,
        noop = true,
        ready = true,
        assets = committed.assets,
        candidateToken = candidateToken,
        tokens = {},
        works = {},
        paths = {},
        newQuads = {},
        effectiveQuads = {},
        effectiveSet = {},
        quadByLease = {},
        tokenByOccurrence = {},
        clipFrames = {},
        nextWork = 1,
      }
      candidateByToken[candidateToken] = {
        scope = self,
        stage = noopStage,
        noop = true,
        consumed = false,
        valid = true,
      }
      self._stage = noopStage
      return {
        kind = "ready",
        candidate = candidateToken,
        assets = committed.assets,
      }
    end
    local works, paths = flattenWorks(snapshot)
    stage = {
      snapshot = snapshot,
      noop = false,
      ready = false,
      assets = nil,
      candidateToken = nil,
      tokens = {},
      works = works,
      paths = paths,
      newQuads = {},
      effectiveQuads = {},
      effectiveSet = {},
      quadByLease = {},
      tokenByOccurrence = {},
      clipFrames = {},
      nextWork = 1,
      lowerCandidate = nil,
      images = nil,
    }
    self._stage = stage
  end

  local activeStage = stage --[[@as table<string, unknown> ]]
  local lower = self._inner:prepare(activeStage.paths --[[@as string[] ]], allowance)
  if lower.kind == "pending" then
    return { kind = "pending" }
  end
  if lower.kind == "failed" then
    local primary = lower.error
    if type(primary) ~= "string" or primary == "" then
      primary = "menu visual image preparation failed"
    end
    return failStage(self, activeStage, primary)
  end
  local lowerCandidate = lower.candidate --[[@as MenuImageScopeCandidate]]
  activeStage.lowerCandidate = lowerCandidate
  activeStage.images = lowerCandidate.images
  return processWork(self, activeStage, allowance)
end

---@param selection unknown
---@param allowance unknown
---@return table<string, unknown>
function Scope:prepare(selection, allowance)
  assert(not self._busy, "menu visual preparation is not reentrant")
  assert(not self._closed, "preparing menu visuals on a released scope is forbidden")
  assert(
    not self._retirementOutstanding,
    "preparing menu visuals before the outstanding retirement drains is forbidden"
  )
  local admittedAllowance = admitAllowance(allowance)
  local snapshot = admitSelection(selection)
  self._busy = true
  local ok, result = pcall(prepareInternal, self, snapshot, admittedAllowance)
  self._busy = false
  if not ok then
    error(result, 0)
  end
  return result
end

---@param candidate unknown
---@return fun(): string?
function Scope:adopt(candidate)
  assert(not self._busy, "adopting menu visuals during preparation is forbidden")
  assert(not self._closed, "adopting menu visuals on a released scope is forbidden")
  assert(not self._retirementOutstanding, "adopting menu visuals before the outstanding retirement drains is forbidden")
  local record = type(candidate) == "table" and candidateByToken[
    candidate --[[@as table]]
  ] or nil
  assert(record ~= nil and record.scope == self, "only a candidate from this menu visual scope can be adopted")
  assert(record.valid == true and record.consumed == false, "a menu visual candidate can be adopted only once")
  local stage = record.stage --[[@as table<string, unknown> ]]
  assert(self._stage == stage and stage.ready == true, "only the current ready menu visual candidate can be adopted")
  record.consumed = true
  record.valid = false

  if record.noop == true then
    self._stage = nil
    record.stage = nil
    local info = { noop = true, drained = false }
    self._retiring = info
    self._retirementOutstanding = true
    local function retireNoop()
      if info.drained then
        return nil
      end
      info.drained = true
      if self._closed or self._retiring ~= info then
        return nil
      end
      assert(not self._busy, "retiring menu visuals during preparation is forbidden")
      self._retiring = nil
      self._retirementOutstanding = false
      return nil
    end
    return retireNoop
  end

  local lowerCandidate = stage.lowerCandidate --[[@as MenuImageScopeCandidate ]]
  local lowerRetire = self._inner:adopt(lowerCandidate)
  local oldGeneration = self._committed
  local newTokens = stage.tokens --[[@as table[] ]]
  invalidateTokens(
    (
      oldGeneration and oldGeneration.tokens --[[@as table[] ]]
    ) or {}
  )
  for _, token in ipairs(newTokens) do
    local leafRecord = preparedByToken[token]
    if leafRecord ~= nil then
      leafRecord.state = "committed"
    end
  end
  local oldOnlyQuads = {}
  if oldGeneration ~= nil then
    local newSet = stage.effectiveSet --[[@as table<table, boolean> ]]
    for _, quad in
      ipairs(oldGeneration.quadList --[[@as table[] ]])
    do
      if
        newSet[
          quad --[[@as table]]
        ] ~= true
      then
        oldOnlyQuads[#oldOnlyQuads + 1] = quad
      end
    end
  end
  self._committed = {
    snapshot = stage.snapshot,
    assets = stage.assets,
    tokens = newTokens,
    quadByLease = stage.quadByLease,
    quadList = stage.effectiveQuads,
  }
  self._stage = nil
  record.stage = nil
  local info = {
    noop = false,
    drained = false,
    oldOnlyQuads = oldOnlyQuads,
    lowerRetire = lowerRetire,
  }
  self._retiring = info
  self._retirementOutstanding = true

  local function retireOldOnly()
    if info.drained then
      return nil
    end
    info.drained = true
    if self._closed or self._retiring ~= info then
      return nil
    end
    assert(not self._busy, "retiring menu visuals during preparation is forbidden")
    self._busy = true
    self._retiring = nil
    self._retirementOutstanding = false
    local firstFailure = releaseQuads(oldOnlyQuads)
    local retireFn = lowerRetire
    local ok, result = pcall(retireFn)
    if not ok then
      if firstFailure == nil then
        firstFailure = tostring(result)
      end
    elseif type(result) == "string" and firstFailure == nil then
      firstFailure = result
    end
    self._busy = false
    return firstFailure
  end
  return retireOldOnly
end

---@return string?
function Scope:discard()
  assert(not self._busy, "discarding menu visuals during preparation is forbidden")
  if self._closed then
    return nil
  end
  local stage = self._stage
  if stage == nil then
    return nil
  end
  self._busy = true
  local ok, result = pcall(dropStage, self, stage)
  self._busy = false
  if not ok then
    error(result, 0)
  end
  return result
end

---@return string?
function Scope:release()
  assert(not self._busy, "releasing a menu visual scope during preparation is forbidden")
  if self._closed then
    return nil
  end
  self._closed = true
  self._busy = true
  local ok, result = pcall(function()
    local committed = self._committed
    local stage = self._stage
    local retiring = self._retiring
    if retiring ~= nil then
      retiring.drained = true
    end
    if committed ~= nil then
      invalidateTokens(committed.tokens --[[@as table[] ]])
    end
    if stage ~= nil then
      invalidateTokens(stage.tokens --[[@as table[] ]])
      local candidateToken = stage.candidateToken --[[@as table?]]
      if candidateToken ~= nil then
        local candidate = candidateByToken[candidateToken]
        if candidate ~= nil then
          candidate.valid = false
          candidate.stage = nil
        end
      end
    end
    self._committed = nil
    self._stage = nil
    self._retiring = nil
    self._retirementOutstanding = false

    local quads = {}
    local seen = {}
    local function collect(list)
      for _, quad in ipairs(list or {}) do
        if
          seen[
            quad --[[@as table]]
          ] ~= true
        then
          seen[
            quad --[[@as table]]
          ] = true
          quads[#quads + 1] = quad
        end
      end
    end
    if retiring ~= nil and retiring.oldOnlyQuads ~= nil then
      collect(retiring.oldOnlyQuads --[[@as table[] ]])
    end
    if stage ~= nil then
      collect(stage.newQuads --[[@as table[] ]])
      collect(stage.effectiveQuads --[[@as table[] ]])
    end
    if committed ~= nil then
      collect(committed.quadList --[[@as table[] ]])
    end
    local firstFailure = releaseQuads(quads)
    local lowerOk, lowerResult = pcall(function()
      return self._inner:release()
    end)
    if not lowerOk then
      if firstFailure == nil then
        firstFailure = tostring(lowerResult)
      end
    elseif type(lowerResult) == "string" and firstFailure == nil then
      firstFailure = lowerResult
    end
    return firstFailure
  end)
  self._busy = false
  if not ok then
    error(result, 0)
  end
  return result
end

return MenuVisualBundle
