-- Paths and strict readers for the source-independent startup visual bundles.

local Errors = require("libs.errors.src.Errors")
local Contract = require("libs.assets.src.DerivedAssetContract")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

local StartupAssetCache = {}

local TITLE_PATH = "data/generated/startup/title.lua"

-- Canonical walking pair: every follower below walks with Ethan in the first
-- half of the pair space and with Lyra in the second half, in this fixed
-- order. The ordered list is the positional source for the pair arithmetic;
-- add a follower here and the whole pair space follows.
local FOLLOWER_SPECIES_IDS = { 1, 4, 7, 152, 155, 158, 252, 255, 258, 387, 390, 393, 133, 25, 143, 183, 43 }
local FOLLOWER_COUNT = #FOLLOWER_SPECIES_IDS
-- Follower species membership by id; the ordered list above stays the
-- positional source for pair arithmetic.
local FOLLOWER_SPECIES = {}
for _, speciesId in ipairs(FOLLOWER_SPECIES_IDS) do
  FOLLOWER_SPECIES[speciesId] = true
end
local EDITIONS = { heartgold = true, soulsilver = true }
local SOURCE_FIELDS = { fileId = true, narcId = true, memberId = true }

local function invalid(reason, context)
  return Errors.new("STARTUP_ASSET_INVALID", "startup asset is invalid: " .. reason, {
    reason = reason,
    context = context,
  })
end

local function containsSourceIdentity(value, ancestors)
  if type(value) ~= "table" then
    return false
  end
  if ancestors[value] then
    return true
  end
  ancestors[value] = true
  for key, child in pairs(value) do
    if SOURCE_FIELDS[key] or containsSourceIdentity(child, ancestors) then
      ancestors[value] = nil
      return true
    end
  end
  ancestors[value] = nil
  return false
end

local function onlyKeys(value, allowed)
  for key in pairs(value) do
    if not allowed[key] then
      return false
    end
  end
  return true
end

local function generatedPath(path, family)
  return type(path) == "string" and path:match("^assets/generated/startup/" .. family .. "/.+$") ~= nil
end

local function isFiniteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isVector3(value)
  return type(value) == "table"
    and #value == 3
    and isFiniteNumber(value[1])
    and isFiniteNumber(value[2])
    and isFiniteNumber(value[3])
end

local function isNonnegativeInteger(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value ~= math.huge
end

local function isPositiveInteger(value)
  return type(value) == "number" and value % 1 == 0 and value > 0 and value ~= math.huge
end

local function isBoundedChannel(value)
  return isFiniteNumber(value) and value >= 0 and value <= 255
end

local function hasAnimationClips(model, clips)
  local descriptor = {}
  for key, value in pairs(model) do
    descriptor[key] = value
  end
  descriptor.animations = {}
  for _, clip in pairs(clips) do
    descriptor.animations[#descriptor.animations + 1] = clip
  end
  return pcall(ModelAsset.validate, descriptor)
end

local function validateTitleSurfaces(cacheFs, surfaces)
  local expectedRoles = { editionLogo = true, subscreenLower = true }
  if type(surfaces) ~= "table" or not onlyKeys(surfaces, expectedRoles) then
    return false, "title surface roles are incomplete"
  end
  for role in pairs(expectedRoles) do
    local surface = surfaces[role]
    if
      type(surface) ~= "table"
      or not onlyKeys(surface, { image = true, width = true, height = true, sourceHash = true })
      or surface.width ~= 256
      or surface.height ~= 192
      or not generatedPath(surface.image, "title")
      or type(surface.sourceHash) ~= "string"
      or #surface.sourceHash ~= 40
      or surface.sourceHash:find("[^0-9a-f]") ~= nil
    then
      return false, "title surface " .. role .. " is malformed"
    end
    if not cacheFs:exists(surface.image, "file") then
      return false, "title surface " .. role .. " image is missing"
    end
  end
  return true
end

-- The title timing contract is structural and playable: every phase
-- carries its required fields with finite coordinates, positive
-- durations and integer frame counts, but no single sample of retail
-- constants is frozen here. Source timing authority stays with the
-- producer; the reader only rejects what cannot play.
local function validateTitleTimeline(timeline)
  if
    type(timeline) ~= "table"
    or not onlyKeys(timeline, {
      camera = true,
      animation = true,
      titleReveal = true,
      start = true,
      glow = true,
      attachments = true,
    })
  then
    return false
  end
  local camera = timeline.camera
  if
    type(camera) ~= "table"
    or not onlyKeys(camera, { start = true, target = true, endPosition = true, points = true, movement = true })
    or type(camera.start) ~= "table"
    or not onlyKeys(camera.start, { position = true, target = true })
    or not isVector3(camera.start.position)
    or not isVector3(camera.start.target)
    or not isVector3(camera.target)
    or not isVector3(camera.endPosition)
    or type(camera.points) ~= "table"
    or #camera.points ~= 4
    or type(camera.movement) ~= "table"
    or not onlyKeys(camera.movement, { unitsPerFrame = true, tolerance = true, waitFramesPerSecond = true })
    or not isFiniteNumber(camera.movement.unitsPerFrame)
    or camera.movement.unitsPerFrame <= 0
    or not isFiniteNumber(camera.movement.tolerance)
    or camera.movement.tolerance < 0
    or not isFiniteNumber(camera.movement.waitFramesPerSecond)
    or camera.movement.waitFramesPerSecond <= 0
  then
    return false
  end
  for _, point in ipairs(camera.points) do
    if
      type(point) ~= "table"
      or not onlyKeys(point, { position = true, durationSeconds = true })
      or not isVector3(point.position)
      or not isFiniteNumber(point.durationSeconds)
      or point.durationSeconds <= 0
    then
      return false
    end
  end
  local animation = timeline.animation
  local reveal = timeline.titleReveal
  local start = timeline.start
  local glow = timeline.glow
  local attachments = timeline.attachments
  return type(animation) == "table"
    and onlyKeys(animation, { startFrame = true, framesPerUpdate = true })
    and isNonnegativeInteger(animation.startFrame)
    and isPositiveInteger(animation.framesPerUpdate)
    and type(reveal) == "table"
    and onlyKeys(reveal, { delayFrames = true, durationFrames = true })
    and isNonnegativeInteger(reveal.delayFrames)
    and isPositiveInteger(reveal.durationFrames)
    and type(start) == "table"
    and onlyKeys(start, { initialDelayFrames = true, activeDurationFrames = true })
    and isNonnegativeInteger(start.initialDelayFrames)
    and isPositiveInteger(start.activeDurationFrames)
    and type(glow) == "table"
    and onlyKeys(glow, { fadeInSteps = true, fadeOutSteps = true, pauseFrames = true, color = true })
    and isPositiveInteger(glow.fadeInSteps)
    and isPositiveInteger(glow.fadeOutSteps)
    and isNonnegativeInteger(glow.pauseFrames)
    and type(glow.color) == "table"
    and #glow.color == 3
    and isBoundedChannel(glow.color[1])
    and isBoundedChannel(glow.color[2])
    and isBoundedChannel(glow.color[3])
    and type(attachments) == "table"
    and onlyKeys(attachments, { model = true, sparkle = true })
    and type(attachments.model) == "table"
    and onlyKeys(attachments.model, { framesPerUpdate = true, endFrame = true })
    and isPositiveInteger(attachments.model.framesPerUpdate)
    and attachments.model.endFrame == "wrap-to-zero"
    and type(attachments.sparkle) == "table"
    and onlyKeys(attachments.sparkle, { framesPerUpdate = true, endFrame = true })
    and isPositiveInteger(attachments.sparkle.framesPerUpdate)
    and attachments.sparkle.endFrame == "wrap-to-zero"
end

local function isRgb555(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 32767
end

local function isFx12Vector(value)
  return type(value) == "table"
    and #value == 3
    and type(value[1]) == "number"
    and value[1] % 1 == 0
    and value[1] >= -4096
    and value[1] <= 4096
    and type(value[2]) == "number"
    and value[2] % 1 == 0
    and value[2] >= -4096
    and value[2] <= 4096
    and type(value[3]) == "number"
    and value[3] % 1 == 0
    and value[3] >= -4096
    and value[3] <= 4096
end

local function isFloatTriple(value)
  return type(value) == "table"
    and #value == 3
    and isFiniteNumber(value[1])
    and isFiniteNumber(value[2])
    and isFiniteNumber(value[3])
end

local function isWhiteTriple(value)
  return isFloatTriple(value) and value[1] == value[2] and value[2] == value[3] and value[1] > 0
end

local function isNonzeroTriple(value)
  return isFloatTriple(value) and (value[1] ~= 0 or value[2] ~= 0 or value[3] ~= 0)
end

-- The projection contract pins the single source constant the runtime
-- camera executes: Nitro half-angle index 0xB60 on a 4:3 source frame
-- with the raw (0, 0.5) clip facts. Aspect accepts the packed number or
-- either table shape the producer may serialize.
local function validateTitleProjection(projection)
  if
    type(projection) ~= "table"
    or not onlyKeys(projection, {
      nitroHalfAngleIndex = true,
      sourceAspect = true,
      sourceNear = true,
      sourceFar = true,
    })
    or projection.nitroHalfAngleIndex ~= 0xB60
  then
    return false
  end
  local aspect = projection.sourceAspect
  local aspectOk = false
  if type(aspect) == "number" then
    aspectOk = math.abs(aspect - 4 / 3) < 1e-6
  elseif type(aspect) == "table" then
    aspectOk = (aspect.width == 4 and aspect.height == 3) or (aspect[1] == 4 and aspect[2] == 3)
  end
  return aspectOk
    and type(projection.sourceNear) == "number"
    and type(projection.sourceFar) == "number"
    and projection.sourceFar > projection.sourceNear
    and projection.sourceFar > 0
end

-- The lighting contract pins the constant original title profile: exactly
-- two enabled neutral-white lights with nonzero directions over four
-- slots, plus the four packed material registers. Every slot carries the
-- packed RGB555 register the GPU upload reads and the normalized float
-- aliases the shared lighting selection exposes; enabled slots must agree
-- on white in both spellings.
local function validateTitleLighting(lighting)
  if
    type(lighting) ~= "table"
    or not onlyKeys(lighting, { records = true })
    or type(lighting.records) ~= "table"
    or #lighting.records < 1
  then
    return false
  end
  local record = lighting.records[1]
  if
    type(record) ~= "table"
    or not onlyKeys(record, {
      endHalfSeconds = true,
      lights = true,
      diffuseRgb555 = true,
      ambientRgb555 = true,
      specularRgb555 = true,
      emissionRgb555 = true,
    })
    or not isNonnegativeInteger(record.endHalfSeconds)
    or type(record.lights) ~= "table"
    or #record.lights ~= 4
    or not isRgb555(record.diffuseRgb555)
    or not isRgb555(record.ambientRgb555)
    or not isRgb555(record.specularRgb555)
    or not isRgb555(record.emissionRgb555)
  then
    return false
  end
  local enabledCount = 0
  for _, light in ipairs(record.lights) do
    if
      type(light) ~= "table"
      or not onlyKeys(light, {
        enabled = true,
        colorRgb555 = true,
        color = true,
        vectorFx12 = true,
        direction = true,
      })
      or type(light.enabled) ~= "boolean"
      or not isRgb555(light.colorRgb555)
      or not isFloatTriple(light.color)
      or not isFx12Vector(light.vectorFx12)
      or not isFloatTriple(light.direction)
    then
      return false
    end
    if light.enabled then
      enabledCount = enabledCount + 1
      if not isWhiteTriple(light.color) or light.colorRgb555 == 0 or not isNonzeroTriple(light.direction) then
        return false
      end
    end
  end
  return enabledCount == 2
end

-- The prompt contract is relational: centered text whose token stream
-- renders that same text, with a flash cycle split into visible and
-- hidden phases. No retail flash count is frozen here.
local function validateTitlePrompt(prompt)
  local parsedOk, parsedText = false, nil
  if type(prompt) == "table" and type(prompt.tokens) == "table" then
    parsedOk, parsedText = pcall(FieldMessageText.tokensToText, prompt.tokens)
  end
  if
    type(prompt) ~= "table"
    or not onlyKeys(prompt, { text = true, alignment = true, tokens = true, color = true, flash = true })
    or type(prompt.text) ~= "string"
    or prompt.text == ""
    or prompt.alignment ~= "center"
    or type(prompt.tokens) ~= "table"
    or not parsedOk
    or parsedText ~= "{ALN_CENTER}" .. prompt.text
    or type(prompt.color) ~= "table"
    or type(prompt.flash) ~= "table"
    or not onlyKeys(prompt.flash, {
      initialDelayFrames = true,
      initialPhaseFrame = true,
      cycleFrames = true,
      visibleFrames = true,
      hiddenFrames = true,
    })
    or not isNonnegativeInteger(prompt.flash.initialDelayFrames)
    or not isNonnegativeInteger(prompt.flash.initialPhaseFrame)
    or not isPositiveInteger(prompt.flash.cycleFrames)
    or not isNonnegativeInteger(prompt.flash.visibleFrames)
    or not isNonnegativeInteger(prompt.flash.hiddenFrames)
    or prompt.flash.visibleFrames + prompt.flash.hiddenFrames ~= prompt.flash.cycleFrames
  then
    return false
  end
  return true
end

-- Top-level title manifest keys; the title bundle owns the default because
-- its schema predates the keyed lookup and carries the widest shape.
local TITLE_MANIFEST_KEYS = {
  schema = true,
  versionId = true,
  generationId = true,
  kind = true,
  legendary = true,
  crySpeciesId = true,
  sequence = true,
  menuSelectSequence = true,
  model = true,
  clips = true,
  surfaces = true,
  sparkle = true,
  timeline = true,
  prompt = true,
  projection = true,
  lighting = true,
}

-- Top-level manifest keys by closed schema.
local MANIFEST_KEYS = {
  [Contract.startupWalker.schema] = {
    schema = true,
    versionId = true,
    generationId = true,
    heroes = true,
    followers = true,
  },
  [Contract.startupOpeningScene.schema] = {
    schema = true,
    versionId = true,
    generationId = true,
    sceneNumber = true,
    sourceTickRate = true,
    initialDisplay = true,
    layers = true,
    spriteClips = true,
    models = true,
    particles = true,
    timeline = true,
    assets = true,
    camera = true,
    lighting = true,
  },
}

local function read(cacheFs, path, schema, versionId)
  assert(cacheFs and type(cacheFs.loadLua) == "function", "startup assets require a cache filesystem")
  local record, loadError = cacheFs:loadLua(path)
  if record == nil then
    return nil, loadError or invalid("manifest is missing", path)
  end
  if type(record) ~= "table" then
    return nil, invalid("manifest must be a table", path)
  end
  if record.schema ~= schema then
    return nil, invalid("manifest schema does not match", path)
  end
  assert(type(schema) == "string", "startup manifests declare their closed schema")
  local allowed = MANIFEST_KEYS[schema] or TITLE_MANIFEST_KEYS
  if not onlyKeys(record, allowed) then
    return nil, invalid("manifest contains an unknown field", path)
  end
  if not EDITIONS[record.versionId] or (versionId ~= nil and record.versionId ~= versionId) then
    return nil, invalid("manifest edition does not match", path)
  end
  if type(record.generationId) ~= "string" or record.generationId == "" then
    return nil, invalid("manifest generation is missing", path)
  end
  if containsSourceIdentity(record, {}) then
    return nil, invalid("manifest contains a source-only identity", path)
  end
  return record
end

local function hasAnimatedEastWalk(visual)
  if type(visual) ~= "table" or type(visual.render) ~= "table" or type(visual.directions) ~= "table" then
    return false
  end
  local render = visual.render
  local east = visual.directions.east
  local walk = east and east.walk
  if
    render.kind ~= "atlas"
    or type(render.frameWidth) ~= "number"
    or render.frameWidth <= 0
    or type(render.frameHeight) ~= "number"
    or render.frameHeight <= 0
    or type(render.frameCount) ~= "number"
    or render.frameCount < 2
    or type(walk) ~= "table"
    or type(walk.frames) ~= "table"
    or #walk.frames < 2
  then
    return false
  end
  local frameIndexes = {}
  for _, frame in ipairs(walk.frames) do
    if
      type(frame.frameIndex) ~= "number"
      or frame.frameIndex % 1 ~= 0
      or frame.frameIndex < 1
      or frame.frameIndex > render.frameCount
      or type(frame.ticks) ~= "number"
      or frame.ticks % 1 ~= 0
      or frame.ticks <= 0
    then
      return false
    end
    frameIndexes[frame.frameIndex] = true
  end
  local count = 0
  for _ in pairs(frameIndexes) do
    count = count + 1
  end
  return count > 1
end

---@param pairIndex integer
---@return { heroId: string, followerSpeciesId: integer }
function StartupAssetCache.walkerChoice(pairIndex)
  local pairCount = StartupAssetCache.walkerPairCount()
  assert(
    type(pairIndex) == "number" and pairIndex % 1 == 0 and pairIndex >= 1 and pairIndex <= pairCount,
    "walking pair index must be an integer 1.." .. tostring(pairCount)
  )
  local ordinal = (pairIndex - 1) % FOLLOWER_COUNT + 1
  local heroId = pairIndex <= FOLLOWER_COUNT and "ethan" or "lyra"
  return { heroId = heroId, followerSpeciesId = FOLLOWER_SPECIES_IDS[ordinal] }
end

---@param heroId string
---@param speciesId integer
---@return integer
function StartupAssetCache.walkerIndex(heroId, speciesId)
  assert(heroId == "ethan" or heroId == "lyra", "walking pair hero must be ethan or lyra")
  assert(type(speciesId) == "number" and speciesId % 1 == 0, "walking pair species must be an integer")
  local ordinal = nil
  for position, candidate in ipairs(FOLLOWER_SPECIES_IDS) do
    if candidate == speciesId then
      ordinal = position
      break
    end
  end
  assert(ordinal ~= nil, "walking pair species is not one of the catalog followers")
  if heroId == "ethan" then
    return ordinal
  end
  return FOLLOWER_COUNT + ordinal
end

-- Both heroes walk with every catalog follower, so the pair space is twice
-- the follower list. Selection, validation, and the producer's compiled pair
-- closure all read its size from here instead of restating it.
---@return integer
function StartupAssetCache.walkerPairCount()
  return FOLLOWER_COUNT * 2
end

---@return string
function StartupAssetCache.walkerCatalogPath()
  return "data/generated/startup/loader/catalog.lua"
end

function StartupAssetCache.titlePath()
  return TITLE_PATH
end

-- The five opening-movie scenes form one closed numeric family beside the
-- walking pair and title scopes: each scene addresses its own versioned
-- manifest, and no other key shape is routable.
---@param sceneNumber integer
---@return string
function StartupAssetCache.openingScenePath(sceneNumber)
  assert(
    type(sceneNumber) == "number" and sceneNumber % 1 == 0 and sceneNumber >= 1 and sceneNumber <= 5,
    "opening scene number must be an integer 1..5"
  )
  return "data/generated/startup/opening/" .. tostring(sceneNumber) .. ".lua"
end

-- Source starter emitter identities behind scene 4: the retail
-- sStarterParticleResIds rows group grass, fire, and water in this order.
-- The group vocabulary is closed; any other emitter id or group is a
-- malformed particle record, never a silent omission.
local OPENING_EMITTER_GROUPS = {
  [0] = "water",
  [1] = "water",
  [2] = "water",
  [3] = "fire",
  [4] = "fire",
  [5] = "fire",
  [6] = "grass",
  [7] = "grass",
  [8] = "grass",
}

local OPENING_OPS = {
  setLayer = true,
  setPalette = true,
  setScroll = true,
  setScrollPosition = true,
  setBrightness = true,
  setBlend = true,
  window = true,
  setWindowSecondary = true,
  setWindowVisible = true,
  circleWipe = true,
  shutterFade = true,
  setSpriteClip = true,
  spriteVisible = true,
  setModelClip = true,
  setModelVisible = true,
  setCamera = true,
  setLighting = true,
  startEmitters = true,
  setScreenMapping = true,
  setFade = true,
  waitTicks = true,
  enableSkip = true,
  finish = true,
}

local OPENING_ENGINES = { main = true, sub = true }

-- Play modes repeat the shared animation decoder's four normalized strings
-- here so the generated contract stays readable without ROM knowledge.
-- libs/assets must not import the decoder's producer module.
local OPENING_PLAY_MODES = { forward = true, forward_loop = true, reverse = true, reverse_loop = true }

-- Source window rectangles are 256x192 engine-local pixel endpoints: x in
-- 0..255 (255 denotes the full-width source helper case), y in 0..192.
---@param rect unknown candidate rectangle
---@return boolean whether the rectangle is a finite integer source rect
local function isWindowRect(rect)
  if type(rect) ~= "table" then
    return false
  end
  for _, key in ipairs({ "x1", "y1", "x2", "y2" }) do
    if type(rect[key]) ~= "number" or rect[key] % 1 ~= 0 then
      return false
    end
  end
  if rect.x1 < 0 or rect.x1 > 255 or rect.x2 < 0 or rect.x2 > 255 then
    return false
  end
  if rect.y1 < 0 or rect.y1 > 192 or rect.y2 < 0 or rect.y2 > 192 then
    return false
  end
  return true
end

-- Window plane masks are 5-bit source masks: bits 0..3 select BG0..BG3
-- and bit 4 selects OBJ.
---@param mask unknown candidate mask
---@return boolean whether the mask is an integer in 0..31
local function isPlaneMask(mask)
  return isNonnegativeInteger(mask) and mask <= 31
end

-- Visible-window masks are 2-bit source masks: bit 0 shows the first
-- (pan-driven) window and bit 1 the second (direct register) window.
---@param mask unknown candidate mask
---@return boolean whether the mask is an integer in 0..3
local function isWindowMask(mask)
  return isNonnegativeInteger(mask) and mask <= 3
end

-- Effect-starting ops: an `effect` identity on one of these starts the waitable
-- effect the step graph binds waits against.
local EFFECT_START_OPS =
  { setBlend = true, setScroll = true, setFade = true, circleWipe = true, shutterFade = true, window = true }

local function isOpeningSceneRoot(path, sceneNumber)
  if type(path) ~= "string" then
    return false
  end
  local prefix = "assets/generated/startup/opening/" .. tostring(sceneNumber) .. "/"
  return path:sub(1, #prefix) == prefix
end

local function checkOpeningAssetPath(cacheFs, path, sceneNumber, role)
  if not isOpeningSceneRoot(path, sceneNumber) then
    return nil, invalid("opening scene " .. role .. " escapes its scene asset root", path)
  end
  if not cacheFs:exists(path, "file") then
    return nil, invalid("opening scene " .. role .. " is missing", path)
  end
  return true
end

local function isHexHash(value)
  return type(value) == "string" and #value == 40 and value:find("[^0-9a-f]") == nil
end

local function isInteger(value)
  return type(value) == "number" and value % 1 == 0 and value ~= math.huge
end

local function isSixBitMask(value)
  return isNonnegativeInteger(value) and value <= 63
end

local function validateOpeningLayer(layer, sceneNumber, role)
  local path = StartupAssetCache.openingScenePath(sceneNumber)
  if
    type(layer) ~= "table"
    or not onlyKeys(layer, {
      bgSlot = true,
      priority = true,
      image = true,
      variants = true,
      width = true,
      height = true,
      sourceHash = true,
      initialVisible = true,
    })
    or type(layer.initialVisible) ~= "boolean"
    or not isNonnegativeInteger(layer.bgSlot)
    or layer.bgSlot > 3
    or not isNonnegativeInteger(layer.priority)
    or type(layer.image) ~= "string"
    or layer.image == ""
    or type(layer.variants) ~= "table"
    or not isNonnegativeInteger(layer.width)
    or layer.width < 256
    or not isNonnegativeInteger(layer.height)
    or layer.height < 192
    or not isHexHash(layer.sourceHash)
  then
    return nil, invalid("opening scene " .. role .. " layer is malformed", path)
  end
  local images = { layer.image }
  for _, alternate in ipairs(layer.variants) do
    if
      type(alternate) ~= "table"
      or not onlyKeys(alternate, { image = true, width = true, height = true })
      or type(alternate.image) ~= "string"
      or alternate.image == ""
      or not isNonnegativeInteger(alternate.width)
      or alternate.width < 256
      or not isNonnegativeInteger(alternate.height)
      or alternate.height < 192
    then
      return nil, invalid("opening scene " .. role .. " layer alternate is malformed", path)
    end
    images[#images + 1] = alternate.image
  end
  return images
end

local function validateOpeningClipFrame(frame, sceneNumber)
  if
    type(frame) ~= "table"
    or not onlyKeys(
      frame,
      { x = true, y = true, width = true, height = true, offsetX = true, offsetY = true, duration = true }
    )
    or not isFiniteNumber(frame.offsetX)
    or not isFiniteNumber(frame.offsetY)
    or not isNonnegativeInteger(frame.duration)
  then
    return nil, invalid("opening scene sprite clip frame is malformed", StartupAssetCache.openingScenePath(sceneNumber))
  end
  return true
end

local function validateOpeningClip(clip, sceneNumber)
  if
    type(clip) ~= "table"
    or not onlyKeys(clip, {
      id = true,
      bank = true,
      sequence = true,
      frameCount = true,
      playMode = true,
      loopStartFrameIdx = true,
      frames = true,
      speciesId = true,
    })
    or type(clip.id) ~= "string"
    or not isPositiveInteger(clip.frameCount)
    or type(clip.frames) ~= "table"
    or #clip.frames == 0
  then
    return nil, invalid("opening scene sprite clip is malformed", StartupAssetCache.openingScenePath(sceneNumber))
  end
  if type(clip.playMode) ~= "string" or OPENING_PLAY_MODES[clip.playMode] ~= true then
    return nil,
      invalid(
        "opening scene sprite clip carries no supported play mode",
        StartupAssetCache.openingScenePath(sceneNumber)
      )
  end
  if not isNonnegativeInteger(clip.loopStartFrameIdx) or clip.loopStartFrameIdx >= clip.frameCount then
    return nil,
      invalid(
        "opening scene sprite clip loop start is outside its frames",
        StartupAssetCache.openingScenePath(sceneNumber)
      )
  end
  if not isOpeningSceneRoot(clip.id, sceneNumber) then
    return nil, invalid("opening scene sprite clip escapes its scene asset root", clip.id)
  end
  for _, frame in ipairs(clip.frames) do
    local ok, err = validateOpeningClipFrame(frame, sceneNumber)
    if not ok then
      return nil, err
    end
  end
  return true
end

-- A 5-bit retail color channel triple.
---@param value unknown
---@return boolean
local function isRgb555Triple(value)
  if type(value) ~= "table" then
    return false
  end
  for _, channel in ipairs({ value.r, value.g, value.b }) do
    if not isNonnegativeInteger(channel) or channel > 31 then
      return false
    end
  end
  return value.r ~= nil and value.g ~= nil and value.b ~= nil
end

---@param value unknown
---@return boolean
local function isXyz(value)
  return type(value) == "table" and isFiniteNumber(value.x) and isFiniteNumber(value.y) and isFiniteNumber(value.z)
end

-- Checks one emitter scale animation block.
---@param scale unknown scale block under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkScaleBlock(scale, path)
  if
    type(scale) ~= "table"
    or not onlyKeys(scale, { startFx = true, normalFx = true, finishFx = true, inTick = true, outTick = true })
    or not isInteger(scale.startFx)
    or not isInteger(scale.normalFx)
    or not isInteger(scale.finishFx)
    or not isNonnegativeInteger(scale.inTick)
    or scale.inTick > 255
    or not isNonnegativeInteger(scale.outTick)
    or scale.outTick > 255
  then
    return nil, invalid("opening scene emitter scale block is malformed", path)
  end
  return true
end

-- Checks one emitter color animation block.
---@param color unknown color block under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkColorBlock(color, path)
  if
    type(color) ~= "table"
    or not onlyKeys(
      color,
      { startRgb = true, endRgb = true, inTick = true, peakTick = true, outTick = true, interpolate = true }
    )
    or not isRgb555Triple(color.startRgb)
    or not isRgb555Triple(color.endRgb)
    or not isNonnegativeInteger(color.inTick)
    or color.inTick > 255
    or not isNonnegativeInteger(color.peakTick)
    or color.peakTick > 255
    or not isNonnegativeInteger(color.outTick)
    or color.outTick > 255
    or type(color.interpolate) ~= "boolean"
  then
    return nil, invalid("opening scene emitter color block is malformed", path)
  end
  return true
end

-- Checks one emitter alpha animation block.
---@param alpha unknown alpha block under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkAlphaBlock(alpha, path)
  if
    type(alpha) ~= "table"
    or not onlyKeys(alpha, { start = true, normal = true, finish = true, flick = true, inTick = true, outTick = true })
    or not isNonnegativeInteger(alpha.start)
    or alpha.start > 31
    or not isNonnegativeInteger(alpha.normal)
    or alpha.normal > 31
    or not isNonnegativeInteger(alpha.finish)
    or alpha.finish > 31
    or not isNonnegativeInteger(alpha.flick)
    or alpha.flick > 255
    or not isNonnegativeInteger(alpha.inTick)
    or alpha.inTick > 255
    or not isNonnegativeInteger(alpha.outTick)
    or alpha.outTick > 255
  then
    return nil, invalid("opening scene emitter alpha block is malformed", path)
  end
  return true
end

-- Optional emitter animation blocks in validation order.
local ANIMATION_BLOCKS = {
  { key = "scale", check = checkScaleBlock },
  { key = "color", check = checkColorBlock },
  { key = "alpha", check = checkAlphaBlock },
}

---@param animations unknown
---@param sceneNumber integer
---@return boolean|nil, Errors.Error|nil
local function validateOpeningAnimationBlocks(animations, sceneNumber)
  local path = StartupAssetCache.openingScenePath(sceneNumber)
  if type(animations) ~= "table" or not onlyKeys(animations, { scale = true, color = true, alpha = true }) then
    return nil, invalid("opening scene emitter animations are malformed", path)
  end
  for _, block in ipairs(ANIMATION_BLOCKS) do
    local value = animations[block.key]
    if value ~= nil then
      local ok, err = block.check(value, path)
      if not ok then
        return nil, err
      end
    end
  end
  return true
end

---@param child unknown
---@param sceneNumber integer
---@return boolean|nil, Errors.Error|nil
local function validateOpeningChild(child, sceneNumber)
  local path = StartupAssetCache.openingScenePath(sceneNumber)
  if child == nil then
    return true
  end
  if
    type(child) ~= "table"
    or not onlyKeys(child, {
      useScaleAnm = true,
      useAlphaAnm = true,
      followEmitter = true,
      useChildColor = true,
      affectFields = true,
      childColor = true,
      drawType = true,
      rotationType = true,
      polygonRotationAxis = true,
      polygonPlane = true,
      directionFromCenter = true,
      fixedPolygonId = true,
      reverseTex = true,
      initVelRandom = true,
      scaleEnd = true,
      life = true,
      velRatio = true,
      sclRatio = true,
      genNum = true,
      genStart = true,
      genInterval = true,
      texNo = true,
      textureImage = true,
      texRepeat = true,
    })
    or type(child.useScaleAnm) ~= "boolean"
    or type(child.useAlphaAnm) ~= "boolean"
    or type(child.followEmitter) ~= "boolean"
    or type(child.useChildColor) ~= "boolean"
    or (child.affectFields ~= nil and child.affectFields ~= true)
    or not isRgb555Triple(child.childColor)
    or (child.drawType ~= 0 and child.drawType ~= 1 and child.drawType ~= 2 and child.drawType ~= 3)
    or (child.rotationType ~= nil and (child.rotationType ~= 1 and child.rotationType ~= 2 and child.rotationType ~= 3))
    or (child.polygonRotationAxis ~= "y" and child.polygonRotationAxis ~= "diagonal")
    or (child.polygonPlane ~= "xy" and child.polygonPlane ~= "xz")
    or (child.directionFromCenter ~= nil and child.directionFromCenter ~= true)
    or (child.fixedPolygonId ~= nil and child.fixedPolygonId ~= true)
    or type(child.reverseTex) ~= "table"
    or type(child.reverseTex.s) ~= "boolean"
    or type(child.reverseTex.t) ~= "boolean"
    or not isFiniteNumber(child.initVelRandom)
    or not isFiniteNumber(child.scaleEnd)
    or not isPositiveInteger(child.life)
    or not isNonnegativeInteger(child.velRatio)
    or child.velRatio > 255
    or not isNonnegativeInteger(child.sclRatio)
    or child.sclRatio > 255
    or not isNonnegativeInteger(child.genNum)
    or not isNonnegativeInteger(child.genStart)
    or child.genStart > 255
    or not isPositiveInteger(child.genInterval)
    or not isNonnegativeInteger(child.texNo)
    or child.texNo > 63
    or type(child.textureImage) ~= "string"
    or type(child.texRepeat) ~= "table"
    or not isNonnegativeInteger(child.texRepeat.s)
    or child.texRepeat.s > 3
    or not isNonnegativeInteger(child.texRepeat.t)
    or child.texRepeat.t > 3
  then
    return nil, invalid("opening scene emitter child record is malformed", path)
  end
  return true
end

-- Checks one emitter gravity field for its displacement vector.
---@param field table<string, unknown> emitter field under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkGravityField(field, path)
  if not onlyKeys(field, { kind = true, magnitude = true }) or not isXyz(field.magnitude) then
    return nil, invalid("opening scene emitter gravity field is malformed", path)
  end
  return true
end

-- Checks one emitter magnet field for its position and strength.
---@param field table<string, unknown> emitter field under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkMagnetField(field, path)
  if
    not onlyKeys(field, { kind = true, position = true, magnitude = true })
    or not isXyz(field.position)
    or not isFiniteNumber(field.magnitude)
  then
    return nil, invalid("opening scene emitter magnet field is malformed", path)
  end
  return true
end

-- Checks one emitter spin field for its rotation axis.
---@param field table<string, unknown> emitter field under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkSpinField(field, path)
  if
    not onlyKeys(field, { kind = true, rotation = true, axis = true })
    or not isNonnegativeInteger(field.rotation)
    or field.rotation > 65535
    or not isNonnegativeInteger(field.axis)
    or field.axis > 2
  then
    return nil, invalid("opening scene emitter spin field is malformed", path)
  end
  return true
end

-- Checks one emitter random field for its displacement magnitudes and tick interval.
---@param field table<string, unknown> emitter field under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkRandomField(field, path)
  if
    not onlyKeys(field, { kind = true, magnitude = true, interval = true })
    or not isXyz(field.magnitude)
    or not isPositiveInteger(field.interval)
  then
    return nil, invalid("opening scene emitter random field is malformed", path)
  end
  return true
end

-- Checks one emitter collision field for its plane height, bounce factor,
-- and response.
---@param field table<string, unknown> emitter field under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkCollisionField(field, path)
  if
    not onlyKeys(field, { kind = true, height = true, bounceFx = true, response = true })
    or not isFiniteNumber(field.height)
    or not isInteger(field.bounceFx)
    or (field.response ~= "kill" and field.response ~= "bounce" and field.response ~= "none")
  then
    return nil, invalid("opening scene emitter collision field is malformed", path)
  end
  return true
end

-- Emitter field checkers by valid field kind.
local FIELD_KIND_CHECKS = {
  gravity = checkGravityField,
  random = checkRandomField,
  magnet = checkMagnetField,
  spin = checkSpinField,
  collision = checkCollisionField,
}

---@param fields unknown
---@param sceneNumber integer
---@return boolean|nil, Errors.Error|nil
local function validateOpeningFields(fields, sceneNumber)
  local path = StartupAssetCache.openingScenePath(sceneNumber)
  if type(fields) ~= "table" then
    return nil, invalid("opening scene emitter fields are malformed", path)
  end
  for _, field in ipairs(fields) do
    if type(field) ~= "table" or type(field.kind) ~= "string" then
      return nil, invalid("opening scene emitter field is malformed", path)
    end
    local check = FIELD_KIND_CHECKS[field.kind]
    if check == nil then
      return nil, invalid("opening scene emitter field is outside the observed set", path)
    end
    local ok, err = check(field, path)
    if not ok then
      return nil, err
    end
  end
  return true
end

---@param emitter unknown
---@return boolean|nil, Errors.Error|nil
local function validateOpeningEmitter(emitter)
  local path = StartupAssetCache.openingScenePath(4)
  if
    type(emitter) ~= "table"
    or not onlyKeys(emitter, {
      id = true,
      group = true,
      emitterLife = true,
      particleLife = true,
      startOffset = true,
      generation = true,
      initPosType = true,
      circleAxis = true,
      drawType = true,
      radius = true,
      length = true,
      position = true,
      axis = true,
      baseColorRgb = true,
      baseAlpha = true,
      baseScaleFx = true,
      velocityFx = true,
      velRandom = true,
      scaleRandom = true,
      lifeRandom = true,
      rotation = true,
      useRotationAnim = true,
      useInitRotationRandom = true,
      initRotation = true,
      airResist = true,
      aspect = true,
      loopFrame = true,
      dbbScale = true,
      sclAnmDirect = true,
      texRepeat = true,
      reverseTex = true,
      randomLoopPhase = true,
      cameraOffset = true,
      fixedPolygonId = true,
      polygonRotationAxis = true,
      polygonPlane = true,
      directionFromCenter = true,
      texture = true,
      textureImage = true,
      drawChildFirst = true,
      animations = true,
      child = true,
      fields = true,
    })
    or not isNonnegativeInteger(emitter.id)
    or emitter.id > 8
    or emitter.group ~= OPENING_EMITTER_GROUPS[emitter.id]
    or (emitter.drawChildFirst ~= nil and emitter.drawChildFirst ~= true)
  then
    return nil, invalid("opening scene emitter is outside the nine source emitters", path)
  end
  -- Bounded lifespans retire their run cases; a zero interval or loop
  -- frame would divide by zero in the retail update.
  if
    not isPositiveInteger(emitter.emitterLife)
    or not isPositiveInteger(emitter.particleLife)
    or not isNonnegativeInteger(emitter.startOffset)
    or type(emitter.generation) ~= "table"
    or not onlyKeys(emitter.generation, { countFx = true, interval = true })
    or not isInteger(emitter.generation.countFx)
    or not isPositiveInteger(emitter.generation.interval)
  then
    return nil, invalid("opening scene emitter schedule is malformed", path)
  end
  if
    (emitter.initPosType ~= 0 and emitter.initPosType ~= 2 and emitter.initPosType ~= 6 and emitter.initPosType ~= 7)
    or (emitter.circleAxis ~= 0 and emitter.circleAxis ~= 1 and emitter.circleAxis ~= 2)
    or (emitter.drawType ~= 0 and emitter.drawType ~= 1)
  then
    return nil, invalid("opening scene emitter geometry kind is outside the observed set", path)
  end
  if
    not isFiniteNumber(emitter.radius)
    or emitter.radius < 0
    or not isFiniteNumber(emitter.length)
    or emitter.length < 0
    or not isXyz(emitter.position)
    or not isXyz(emitter.axis)
    or not isRgb555Triple(emitter.baseColorRgb)
    or not isNonnegativeInteger(emitter.baseAlpha)
    or emitter.baseAlpha > 31
    or not isInteger(emitter.baseScaleFx)
    or type(emitter.velocityFx) ~= "table"
    or not onlyKeys(emitter.velocityFx, { pos = true, axis = true })
    or not isInteger(emitter.velocityFx.pos)
    or not isInteger(emitter.velocityFx.axis)
    or not isNonnegativeInteger(emitter.velRandom)
    or emitter.velRandom > 255
    or not isNonnegativeInteger(emitter.scaleRandom)
    or emitter.scaleRandom > 255
    or not isNonnegativeInteger(emitter.lifeRandom)
    or emitter.lifeRandom > 255
  then
    return nil, invalid("opening scene emitter magnitudes are malformed", path)
  end
  if
    type(emitter.rotation) ~= "table"
    or not onlyKeys(emitter.rotation, { min = true, max = true })
    or not isInteger(emitter.rotation.min)
    or not isInteger(emitter.rotation.max)
    or type(emitter.useRotationAnim) ~= "boolean"
    or type(emitter.useInitRotationRandom) ~= "boolean"
    or not isNonnegativeInteger(emitter.initRotation)
    or emitter.initRotation > 65535
    or not isNonnegativeInteger(emitter.airResist)
    or emitter.airResist > 255
    or not isFiniteNumber(emitter.aspect)
    or not isPositiveInteger(emitter.loopFrame)
    or not isNonnegativeInteger(emitter.dbbScale)
    or emitter.dbbScale > 65535
    or not isNonnegativeInteger(emitter.sclAnmDirect)
    or emitter.sclAnmDirect > 7
    or type(emitter.texRepeat) ~= "table"
    or not isNonnegativeInteger(emitter.texRepeat.s)
    or emitter.texRepeat.s > 3
    or not isNonnegativeInteger(emitter.texRepeat.t)
    or emitter.texRepeat.t > 3
    or not isNonnegativeInteger(emitter.texture)
    or type(emitter.textureImage) ~= "string"
    or type(emitter.reverseTex) ~= "table"
    or type(emitter.reverseTex.s) ~= "boolean"
    or type(emitter.reverseTex.t) ~= "boolean"
    or (emitter.randomLoopPhase ~= nil and emitter.randomLoopPhase ~= true)
    or (emitter.cameraOffset ~= nil and emitter.cameraOffset ~= true)
    or (emitter.fixedPolygonId ~= nil and emitter.fixedPolygonId ~= true)
    or (emitter.polygonRotationAxis ~= "y" and emitter.polygonRotationAxis ~= "diagonal")
    or (emitter.polygonPlane ~= "xy" and emitter.polygonPlane ~= "xz")
    or (emitter.directionFromCenter ~= nil and emitter.directionFromCenter ~= true)
  then
    return nil, invalid("opening scene emitter motion record is malformed", path)
  end
  local ok, err = validateOpeningAnimationBlocks(emitter.animations, 4)
  if not ok then
    return nil, err
  end
  ok, err = validateOpeningChild(emitter.child, 4)
  if not ok then
    return nil, err
  end
  ok, err = validateOpeningFields(emitter.fields, 4)
  if not ok then
    return nil, err
  end
  return true
end

local function validateOpeningEmitters(emitters, sceneNumber)
  if type(emitters) ~= "table" then
    return nil, invalid("opening scene emitter records are malformed", StartupAssetCache.openingScenePath(sceneNumber))
  end
  if sceneNumber == 4 then
    if #emitters ~= 9 then
      return nil, invalid("opening scene 4 keeps all nine starter emitters", StartupAssetCache.openingScenePath(4))
    end
    for _, emitter in ipairs(emitters) do
      local ok, err = validateOpeningEmitter(emitter)
      if not ok then
        return nil, err
      end
    end
    return true
  end
  if #emitters ~= 0 then
    return nil,
      invalid("only opening scene 4 carries starter emitters", StartupAssetCache.openingScenePath(sceneNumber))
  end
  return true
end

-- Per-op operand shapes for the closed step-clocked grammar. The step clock
-- is the single source clock: events carry atStepTick and never a parallel
-- atTick. Returns true, or nil plus the rejection cause.
local function validateOpeningWaitTicks(event)
  if not isPositiveInteger(event.ticks) then
    return nil, "opening scene wait carries no source tick count"
  end
  return true
end

local function validateOpeningSetFade(event)
  if event.scope ~= "main" and event.scope ~= "sub" and event.scope ~= "both" then
    return nil, "opening scene fade names no source scope"
  end
  if event.mode ~= "brightness" and event.mode ~= "line-shutter" then
    return nil, "opening scene fade names no source mode"
  end
  if event.color ~= "white" and event.color ~= "black" then
    return nil, "opening scene fade names no source color"
  end
  if event.direction ~= "in" and event.direction ~= "out" then
    return nil, "opening scene fade names no source direction"
  end
  if not isPositiveInteger(event.ticks) then
    return nil, "opening scene effect carries no source tick count"
  end
  if event.terminal ~= "hold" and event.terminal ~= "neutral" then
    return nil, "opening scene fade names no terminal hold"
  end
  if event.mode == "line-shutter" then
    if event.shape ~= "center-out" and event.shape ~= "outer-in" then
      return nil, "opening scene line shutter carries no source shape"
    end
  elseif event.shape ~= nil then
    return nil, "opening scene brightness fade carries no shape"
  end
  if event.effect ~= nil and (type(event.effect) ~= "string" or event.effect == "") then
    return nil, "opening scene effect start names no effect"
  end
  return true
end

local function validateOpeningSetScrollPosition(event)
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene position names no source engine"
  end
  if not isNonnegativeInteger(event.bgSlot) or event.bgSlot > 3 then
    return nil, "opening scene position names no numeric background slot"
  end
  if not isInteger(event.x) or not isInteger(event.y) then
    return nil, "opening scene position carries no integer source coordinates"
  end
  return true
end

local function validateOpeningSetBrightness(event)
  -- Brightness registers are engine-bound (the TOP screen reset drives
  -- the main engine), so the reset names its engine directly; only the
  -- source neutral reset exists.
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene brightness names no source engine"
  end
  if event.value ~= "neutral" then
    return nil, "opening scene brightness carries no neutral reset"
  end
  return true
end

local function validateOpeningSetBlend(event)
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene blend names no source engine"
  end
  if not isSixBitMask(event.firstMask) then
    return nil, "opening scene blend carries no six-bit first plane mask"
  end
  if not isSixBitMask(event.secondMask) then
    return nil, "opening scene blend carries no six-bit second plane mask"
  end
  if event.ticks == 0 then
    -- An instant register restore carries the constant source weights
    -- and starts no timed program or effect wait; the timed direction
    -- has no meaning on a constant program.
    if event.direction ~= nil then
      return nil, "opening scene immediate blend carries no source direction"
    end
    if event.effect ~= nil then
      return nil, "opening scene immediate blend schedules no permanent wait"
    end
    if not isNonnegativeInteger(event.eva) or event.eva > 31 then
      return nil, "opening scene immediate blend carries no source first weight"
    end
    if not isNonnegativeInteger(event.evb) or event.evb > 31 then
      return nil, "opening scene immediate blend carries no source second weight"
    end
  else
    if event.direction ~= 0 and event.direction ~= 1 then
      return nil, "opening scene blend carries no source direction"
    end
    if not isPositiveInteger(event.ticks) then
      return nil, "opening scene blend carries no source tick count"
    end
    if event.eva ~= nil or event.evb ~= nil then
      return nil, "opening scene timed blend derives its weights from its direction"
    end
    if event.effect ~= nil and (type(event.effect) ~= "string" or event.effect == "") then
      return nil, "opening scene blend start names no effect"
    end
  end
  return true
end

local function validateOpeningSetScroll(event)
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene scroll names no source engine"
  end
  if not isNonnegativeInteger(event.bgSlot) or event.bgSlot > 3 then
    return nil, "opening scene scroll names no numeric background slot"
  end
  if not isInteger(event.dx) or not isInteger(event.dy) then
    return nil, "opening scene scroll carries no integer source displacement"
  end
  if not isInteger(event.ticks) or event.ticks < -1 then
    return nil, "opening scene scroll carries no source duration mode"
  end
  if event.ticks <= 0 and event.effect ~= nil then
    return nil, "opening scene immediate scroll schedules no effect wait"
  end
  if event.effect ~= nil and (type(event.effect) ~= "string" or event.effect == "") then
    return nil, "opening scene scroll start names no effect"
  end
  return true
end

local function validateOpeningCircleWipe(event)
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene wipe names no source engine"
  end
  if not isNonnegativeInteger(event.kind) or event.kind > 3 then
    return nil, "opening scene wipe carries no source kind"
  end
  if not isPositiveInteger(event.ticks) then
    return nil, "opening scene wipe carries no source tick count"
  end
  if event.effect ~= nil and (type(event.effect) ~= "string" or event.effect == "") then
    return nil, "opening scene wipe start names no effect"
  end
  return true
end

local function validateOpeningShutterFade(event, sceneNumber)
  -- The scene 5 sequential line shutter is one opening-specific event:
  -- both engines start together, main advances center-out before sub
  -- rises bottom-up, through black, one frame per step. No numeric
  -- retail fade type crosses the producer boundary.
  if sceneNumber ~= 5 then
    return nil, "only opening scene 5 carries its sequential line shutter"
  end
  if event.order ~= "main-then-sub" then
    return nil, "opening scene shutter carries no source engine order"
  end
  if event.mainPattern ~= "center-out" then
    return nil, "opening scene shutter carries no source main shape"
  end
  if event.subPattern ~= "bottom-up" then
    return nil, "opening scene shutter carries no source sub shape"
  end
  if event.color ~= "black" then
    return nil, "opening scene shutter carries no source color"
  end
  if event.steps ~= 18 then
    return nil, "opening scene shutter carries no source step count"
  end
  if event.framesPerStep ~= 1 then
    return nil, "opening scene shutter carries no source frame cadence"
  end
  if event.effect ~= "scene5-shutter" then
    return nil, "opening scene shutter start names no effect"
  end
  return true
end

local function validateOpeningSetLayer(event)
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene layer names no source engine"
  end
  if not isNonnegativeInteger(event.bgSlot) or event.bgSlot > 3 then
    return nil, "opening scene layer names no numeric background slot"
  end
  if type(event.image) ~= "string" or event.image == "" then
    return nil, "opening scene layer points at no compiled image"
  end
  if type(event.visible) ~= "boolean" then
    return nil, "opening scene layer carries no visibility"
  end
  if not isNonnegativeInteger(event.priority) then
    return nil, "opening scene layer carries no source priority"
  end
  return true
end

local function validateOpeningWindow(event)
  -- Engine-local source window: the engine whose registers the source
  -- wrote, source pixel endpoints, positive-or-zero duration, inside
  -- and outside plane masks, and an optional started effect that
  -- requires a positive duration.
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene window names no source engine"
  end
  if not isWindowRect(event.from) then
    return nil, "opening scene window carries no source start rectangle"
  end
  if not isWindowRect(event.to) then
    return nil, "opening scene window carries no source end rectangle"
  end
  if not isNonnegativeInteger(event.ticks) then
    return nil, "opening scene window carries no source frame count"
  end
  if not isPlaneMask(event.insideMask) then
    return nil, "opening scene window carries no inside plane mask"
  end
  if not isPlaneMask(event.outsideMask) then
    return nil, "opening scene window carries no outside plane mask"
  end
  if event.effect ~= nil then
    if type(event.effect) ~= "string" or event.effect == "" then
      return nil, "opening scene window start names no effect"
    end
    if event.ticks == 0 then
      return nil, "opening scene immediate window assignment schedules no permanent wait"
    end
  end
  return true
end

local function validateOpeningSetWindowSecondary(event)
  -- Direct WIN1 register override: immediate rect and inside mask only.
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene window override names no source engine"
  end
  if not isWindowRect(event.rect) then
    return nil, "opening scene window override carries no source rectangle"
  end
  if not isPlaneMask(event.insideMask) then
    return nil, "opening scene window override carries no inside plane mask"
  end
  return true
end

local function validateOpeningSetWindowVisible(event)
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene window visibility names no source engine"
  end
  if not isWindowMask(event.mask) then
    return nil, "opening scene window visibility names no window mask"
  end
  return true
end

local function validateOpeningSetModelVisible(event)
  if type(event.visible) ~= "boolean" then
    return nil, "opening scene town visibility is malformed"
  end
  return true
end

local function validateOpeningSetSpriteClip(event)
  if type(event.instanceId) ~= "string" or event.instanceId == "" then
    return nil, "opening scene sprite clip names no instance"
  end
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene sprite owns no source engine"
  end
  if not isFiniteNumber(event.x) or not isFiniteNumber(event.y) then
    return nil, "opening scene sprite carries no authored coordinates"
  end
  if not isNonnegativeInteger(event.drawOrder) then
    return nil, "opening scene sprite carries no draw order"
  end
  if not isNonnegativeInteger(event.objPriority) or event.objPriority > 3 then
    return nil, "opening scene sprite clip carries no hardware sprite priority"
  end
  if type(event.clipId) ~= "string" or event.clipId == "" then
    return nil, "opening scene sprite clip event points at no compiled clip"
  end
  if type(event.animate) ~= "boolean" then
    return nil, "opening scene sprite clip carries no animation flag"
  end
  return true
end

local function validateOpeningSpriteVisible(event)
  if type(event.instanceId) ~= "string" or event.instanceId == "" then
    return nil, "opening scene sprite visibility names no instance"
  end
  if OPENING_ENGINES[event.engine] ~= true then
    return nil, "opening scene sprite owns no source engine"
  end
  if not isFiniteNumber(event.x) or not isFiniteNumber(event.y) then
    return nil, "opening scene sprite carries no authored coordinates"
  end
  if not isNonnegativeInteger(event.drawOrder) then
    return nil, "opening scene sprite carries no draw order"
  end
  if type(event.visible) ~= "boolean" then
    return nil, "opening scene sprite visibility event is malformed"
  end
  return true
end

local function validateOpeningSetModelClip(event)
  if type(event.model) ~= "string" or type(event.clip) ~= "string" then
    return nil, "opening scene model clip event is malformed"
  end
  return true
end

local function validateOpeningSetCamera(event)
  if type(event.distance) ~= "number" then
    return nil, "opening scene camera event carries no source distance"
  end
  return true
end

local function validateOpeningSetLighting(event)
  if type(event.map) ~= "number" then
    return nil, "opening scene lighting event carries no town"
  end
  return true
end

local function validateOpeningStartEmitters(event)
  if
    type(event.group) ~= "string"
    or (event.group ~= "grass" and event.group ~= "fire" and event.group ~= "water")
    or type(event.emitters) ~= "table"
    or #event.emitters == 0
  then
    return nil, "opening scene emitter start names no source emitter group"
  end
  for _, id in ipairs(event.emitters) do
    if not isNonnegativeInteger(id) or id > 8 or OPENING_EMITTER_GROUPS[id] ~= event.group then
      return nil, "opening scene emitter id is outside its source group"
    end
  end
  return true
end

local function validateOpeningSetScreenMapping(event)
  if event.mainPhysical ~= "upper" and event.mainPhysical ~= "lower" then
    return nil, "opening scene screen mapping names no physical screen"
  end
  return true
end

local function validateOpeningEnableSkip(_, sceneNumber)
  if sceneNumber ~= 1 then
    return nil, "only opening scene 1 opens the movie skip gate"
  end
  return true
end

local function validateOpeningSetPalette(event)
  if event.ticks ~= nil and not isPositiveInteger(event.ticks) then
    return nil, "opening scene palette carries a malformed tick count"
  end
  return true
end

local OPENING_EVENT_OPERAND_VALIDATORS = {
  waitTicks = validateOpeningWaitTicks,
  setFade = validateOpeningSetFade,
  setScrollPosition = validateOpeningSetScrollPosition,
  setBrightness = validateOpeningSetBrightness,
  setBlend = validateOpeningSetBlend,
  setScroll = validateOpeningSetScroll,
  circleWipe = validateOpeningCircleWipe,
  shutterFade = validateOpeningShutterFade,
  setLayer = validateOpeningSetLayer,
  window = validateOpeningWindow,
  setWindowSecondary = validateOpeningSetWindowSecondary,
  setWindowVisible = validateOpeningSetWindowVisible,
  setModelVisible = validateOpeningSetModelVisible,
  setSpriteClip = validateOpeningSetSpriteClip,
  spriteVisible = validateOpeningSpriteVisible,
  setModelClip = validateOpeningSetModelClip,
  setCamera = validateOpeningSetCamera,
  setLighting = validateOpeningSetLighting,
  startEmitters = validateOpeningStartEmitters,
  setScreenMapping = validateOpeningSetScreenMapping,
  enableSkip = validateOpeningEnableSkip,
  setPalette = validateOpeningSetPalette,
}

local function validateOpeningEventOperands(event, sceneNumber)
  local validate = OPENING_EVENT_OPERAND_VALIDATORS[event.op]
  if validate ~= nil then
    return validate(event, sceneNumber)
  end
  return true
end

local OPENING_EVENT_KEYS = {
  waitTicks = { ticks = true },
  setFade = {
    scope = true,
    mode = true,
    color = true,
    direction = true,
    ticks = true,
    terminal = true,
    shape = true,
    effect = true,
  },
  setScrollPosition = { engine = true, bgSlot = true, x = true, y = true },
  setBrightness = { engine = true, value = true },
  setBlend = {
    ticks = true,
    effect = true,
    engine = true,
    firstMask = true,
    secondMask = true,
    direction = true,
    eva = true,
    evb = true,
  },
  setScroll = {
    ticks = true,
    dx = true,
    dy = true,
    effect = true,
    engine = true,
    bgSlot = true,
  },
  circleWipe = { engine = true, kind = true, ticks = true, effect = true },
  shutterFade = {
    order = true,
    mainPattern = true,
    subPattern = true,
    color = true,
    steps = true,
    framesPerStep = true,
    effect = true,
  },
  setLayer = { engine = true, bgSlot = true, image = true, visible = true, priority = true },
  window = {
    engine = true,
    from = true,
    to = true,
    ticks = true,
    insideMask = true,
    outsideMask = true,
    effect = true,
  },
  setWindowSecondary = { engine = true, rect = true, insideMask = true },
  setWindowVisible = { engine = true, mask = true },
  setModelVisible = { visible = true },
  setSpriteClip = {
    instanceId = true,
    engine = true,
    x = true,
    y = true,
    drawOrder = true,
    objPriority = true,
    clipId = true,
    animate = true,
  },
  spriteVisible = { instanceId = true, engine = true, x = true, y = true, drawOrder = true, visible = true },
  setModelClip = { model = true, clip = true },
  setCamera = { distance = true, angle = true },
  setLighting = { map = true, town = true },
  startEmitters = { group = true, emitters = true },
  setScreenMapping = { mainPhysical = true },
  setPalette = { ticks = true },
  enableSkip = {},
  finish = {},
}

-- Checks one duration step completion for its positive source ticks.
---@param finish table<string, unknown> step completion under validation
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkDurationFinish(finish, path)
  if not isPositiveInteger(finish.ticks) then
    return nil, invalid("opening scene step carries no source duration", path)
  end
  return true
end

-- Checks one named effect wait against the effects started so far.
---@param finish table<string, unknown> step completion under validation
---@param path string scene manifest path behind diagnostics
---@param guardResolves fun(name: string): boolean|nil, Errors.Error|nil started-effect resolver
---@return boolean|nil, Errors.Error|nil
local function checkEffectFinish(finish, path, guardResolves)
  if type(finish.effect) ~= "string" or finish.effect == "" then
    return nil, invalid("opening scene step waits on no named effect", path)
  end
  return guardResolves(finish.effect)
end

-- Checks one conjunctive effect wait for distinct started effects.
---@param finish table<string, unknown> step completion under validation
---@param path string scene manifest path behind diagnostics
---@param guardResolves fun(name: string): boolean|nil, Errors.Error|nil started-effect resolver
---@return boolean|nil, Errors.Error|nil
local function checkEffectsFinish(finish, path, guardResolves)
  if type(finish.effects) ~= "table" or #finish.effects == 0 then
    return nil, invalid("opening scene step waits on no named effect", path)
  end
  local distinct = {}
  for _, name in ipairs(finish.effects) do
    if type(name) ~= "string" or name == "" then
      return nil, invalid("opening scene step waits on no named effect", path)
    end
    if distinct[name] == true then
      return nil, invalid("opening scene step waits twice on one effect", path)
    end
    distinct[name] = true
    local ok, err = guardResolves(name)
    if not ok then
      return nil, err
    end
  end
  return true
end

---@type table<string, fun(finish: table<string, unknown>, path: string, guardResolves: fun(name: string): boolean|nil, Errors.Error|nil): boolean|nil, Errors.Error|nil>
local COMPLETION_CHECKS = {
  duration = checkDurationFinish,
  effect = checkEffectFinish,
  effects = checkEffectsFinish,
}

-- Checks one layer event against its compiled slot images and asset index.
---@param cacheFs CacheFs staged-asset filesystem
---@param event table<string, unknown> timeline event under validation
---@param sceneNumber integer scene identity behind diagnostics
---@param slotImageSets table<string, table<string, boolean>> compiled slot images by engine slot
---@param assetIndex table<string, boolean> staged asset index
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkLayerReference(cacheFs, event, sceneNumber, slotImageSets, assetIndex, path)
  local slotImages = slotImageSets[event.engine .. ":" .. event.bgSlot]
  if slotImages == nil or slotImages[event.image] ~= true then
    return nil, invalid("opening scene layer points outside its compiled slot images", path)
  end
  local okImage, imageErr = checkOpeningAssetPath(cacheFs, event.image, sceneNumber, "layer art")
  if not okImage then
    return nil, imageErr
  end
  if assetIndex[event.image] ~= true then
    return nil, invalid("opening scene layer art is missing from the asset index", path)
  end
  return true
end

-- Checks one sprite-clip event against its compiled clip and asset index.
---@param cacheFs CacheFs staged-asset filesystem
---@param event table<string, unknown> timeline event under validation
---@param sceneNumber integer scene identity behind diagnostics
---@param clipIds table<string, boolean> compiled sprite clip identities
---@param assetIndex table<string, boolean> staged asset index
---@param path string scene manifest path behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkClipReference(cacheFs, event, sceneNumber, clipIds, assetIndex, path)
  if clipIds[event.clipId] ~= true then
    return nil, invalid("opening scene sprite clip is unknown", path)
  end
  local okClip, clipErr = checkOpeningAssetPath(cacheFs, event.clipId, sceneNumber, "sprite clip")
  if not okClip then
    return nil, clipErr
  end
  if assetIndex[event.clipId] ~= true then
    return nil, invalid("opening scene sprite clip is missing from the asset index", path)
  end
  return true
end

local function validateOpeningTimeline(cacheFs, timeline, sceneNumber, clipIds, slotImageSets, assetIndex)
  local path = StartupAssetCache.openingScenePath(sceneNumber)
  if type(timeline) ~= "table" or type(timeline.steps) ~= "table" or type(timeline.events) ~= "table" then
    return nil, invalid("opening scene timeline is malformed", path)
  end
  local events = timeline.events
  if #events == 0 then
    return nil, invalid("opening scene timeline carries no events", path)
  end
  local defined, shown = {}, {}
  local skipCount = 0
  for _, event in ipairs(events) do
    if
      type(event) ~= "table"
      or type(event.op) ~= "string"
      or OPENING_OPS[event.op] ~= true
      or type(event.stepId) ~= "string"
      or type(event.atStepTick) ~= "number"
      or event.atStepTick % 1 ~= 0
      or event.atStepTick < 0
      or event.atTick ~= nil
    then
      return nil, invalid("opening scene event is outside the closed step-clocked movie grammar", path)
    end
    local allowed = OPENING_EVENT_KEYS[event.op]
    for key in pairs(event) do
      if key ~= "op" and key ~= "stepId" and key ~= "atStepTick" and not allowed[key] then
        return nil, invalid("opening scene event carries an unknown field", path)
      end
    end
    if event.op == "setModelVisible" and sceneNumber ~= 3 then
      return nil, invalid("only opening scene 3 stops its town drawing", path)
    end
    if event.op == "enableSkip" then
      skipCount = skipCount + 1
      if event.atStepTick == 0 then
        return nil, invalid("opening scene skip gate never opens on the first step tick", path)
      end
    end
    local ok, reason = validateOpeningEventOperands(event, sceneNumber)
    if not ok then
      return nil, invalid(assert(reason, "event rejection names its cause"), path)
    end
    if event.op == "setSpriteClip" then
      defined[event.instanceId] = true
    end
    if event.op == "spriteVisible" and event.visible then
      shown[event.instanceId] = true
    end
    if event.op == "setLayer" then
      local okLayer, layerErr = checkLayerReference(cacheFs, event, sceneNumber, slotImageSets, assetIndex, path)
      if not okLayer then
        return nil, layerErr
      end
    end
    if event.op == "setSpriteClip" then
      local okClipRef, clipRefErr = checkClipReference(cacheFs, event, sceneNumber, clipIds, assetIndex, path)
      if not okClipRef then
        return nil, clipRefErr
      end
    end
  end
  if sceneNumber == 1 and skipCount == 0 then
    return nil, invalid("opening scene 1 carries the source movie skip gate", path)
  end
  for instanceId in pairs(shown) do
    -- Showing an instance the program never assigns a clip to would read
    -- an undefined sprite; hiding an unshown instance is a safe no-op the
    -- source issues defensively.
    if defined[instanceId] ~= true then
      return nil, invalid("opening scene shows an instance it never assigns", path)
    end
  end
  -- One source case owns its entry events plus the completion events it
  -- fires when its guard passes. Every event belongs to exactly one owner:
  -- an index named twice (or never) is a malformed step graph.
  local covered = {}
  local function claimEvent(step, index)
    if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #events or events[index].stepId ~= step.id then
      return nil, invalid("opening scene step references no owned event", path)
    end
    if covered[index] ~= nil then
      return nil, invalid("opening scene event is owned twice", path)
    end
    covered[index] = step.id
    return true
  end
  -- Names a waitable the listed events start: a timed effect identity, an
  -- emitter group identity, or a compiled clip assignment.
  local function startsOf(indices)
    local found, assigned = {}, {}
    for _, index in ipairs(indices) do
      local event = events[index]
      if type(event) == "table" then
        if EFFECT_START_OPS[event.op] == true and type(event.effect) == "string" then
          found[event.effect] = true
        elseif event.op == "startEmitters" and type(event.group) == "string" then
          found["emitters-" .. event.group] = true
        elseif event.op == "setSpriteClip" and type(event.clipId) == "string" then
          assigned[event.clipId] = true
        end
      end
    end
    return found, assigned
  end
  local startedSoFar, assignedSoFar = {}, {}
  for _, step in ipairs(timeline.steps) do
    if
      type(step) ~= "table"
      or type(step.id) ~= "string"
      or type(step.events) ~= "table"
      or (step.onCompleteEvents ~= nil and type(step.onCompleteEvents) ~= "table")
      or type(step["until"]) ~= "table"
    then
      return nil, invalid("opening scene step is malformed", path)
    end
    local completion = step.onCompleteEvents or {}
    for _, index in ipairs(step.events) do
      local ok, err = claimEvent(step, index)
      if not ok then
        return nil, err
      end
    end
    for _, index in ipairs(completion) do
      local ok, err = claimEvent(step, index)
      if not ok then
        return nil, err
      end
    end
    -- The current case may wait on its own entry starts: they fire on
    -- dispatch before the guard is ever evaluated. Completion events fire
    -- only after the guard passes, so they never satisfy their own case;
    -- they join the started set for later cases only. A later step never
    -- satisfies the current wait.
    local entryFound, entryAssigned = startsOf(step.events)
    for name in pairs(entryFound) do
      startedSoFar[name] = true
    end
    for clipId in pairs(entryAssigned) do
      assignedSoFar[clipId] = true
    end
    local function guardResolves(name)
      if startedSoFar[name] == true then
        return true
      end
      if clipIds[name] == true and assignedSoFar[name] == true then
        return true
      end
      return nil, invalid("opening scene effect wait has no started effect or compiled clip", path)
    end
    local finish = step["until"]
    local check = type(finish.kind) == "string" and COMPLETION_CHECKS[finish.kind] or nil
    if check == nil then
      return nil, invalid("opening scene step completion is malformed", path)
    end
    local done, doneErr = check(finish, path, guardResolves)
    if not done then
      return nil, doneErr
    end
    -- Completion starts run with the guarded actions once the predicate
    -- passes, so later cases may wait on them but the current case cannot.
    local completionFound, completionAssigned = startsOf(completion)
    for name in pairs(completionFound) do
      startedSoFar[name] = true
    end
    for clipId in pairs(completionAssigned) do
      assignedSoFar[clipId] = true
    end
  end
  for index = 1, #events do
    if covered[index] == nil then
      return nil, invalid("opening scene event is unreachable from its steps", path)
    end
  end
  return true
end

-- One independently staged opening-movie scene: strict source-independent
-- g4-startup-opening-scene-v10 package with numbered scene, edition, 30Hz
-- duration, per-engine BG slots with priority and alternate tilemaps, sprite
-- clips with frame offsets, model descriptors and animations where used,
-- starter emitter records where used, and the closed step-clocked event
-- program with started effect waits, instance placements, and physical
-- display mapping. Every image, mesh, and clip lives under that scene's
-- asset root; source member identities, executable payloads, legacy v1
-- records, and sibling roots never cross into the runtime manifest.
---@param cacheFs table<string, unknown> CacheFs-shaped staged-asset filesystem
---@param sceneNumber integer
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function StartupAssetCache.loadOpeningScene(cacheFs, sceneNumber, versionId)
  assert(
    type(sceneNumber) == "number" and sceneNumber % 1 == 0 and sceneNumber >= 1 and sceneNumber <= 5,
    "opening scene number must be an integer 1..5"
  )
  assert(EDITIONS[versionId], "opening scene edition must be heartgold or soulsilver")
  local path = StartupAssetCache.openingScenePath(sceneNumber)
  local record, loadError = read(cacheFs, path, Contract.startupOpeningScene.schema, versionId)
  if record == nil then
    return nil, loadError
  end
  if record.sceneNumber ~= sceneNumber then
    return nil, invalid("opening scene manifest names another scene", path)
  end
  if record.sourceTickRate ~= Contract.startupOpeningScene.tickRate then
    return nil, invalid("opening scene manifest runs outside the source frame rate", path)
  end
  local entry = record.initialDisplay
  if type(entry) ~= "table" or not onlyKeys(entry, { mainPhysical = true, brightness = true }) then
    return nil, invalid("opening scene entry display is malformed", path)
  end
  if entry.mainPhysical ~= "upper" and entry.mainPhysical ~= "lower" then
    return nil, invalid("opening scene entry display names no physical screen", path)
  end
  local holds = entry.brightness
  if type(holds) ~= "table" or not onlyKeys(holds, { main = true, sub = true }) then
    return nil, invalid("opening scene entry holds are malformed", path)
  end
  for _, engine in ipairs({ "main", "sub" }) do
    if holds[engine] ~= "neutral" and holds[engine] ~= "white" and holds[engine] ~= "black" then
      return nil, invalid("opening scene entry hold names no source brightness", path)
    end
  end
  if type(record.layers) ~= "table" or not onlyKeys(record.layers, { main = true, sub = true }) then
    return nil, invalid("opening scene keeps its main and sub engine layers", path)
  end
  local slotImageSets = {}
  for _, role in ipairs({ "main", "sub" }) do
    if type(record.layers[role]) ~= "table" then
      return nil, invalid("opening scene keeps its main and sub engine layers", path)
    end
    for _, layer in ipairs(record.layers[role]) do
      local images, err = validateOpeningLayer(layer, sceneNumber, role)
      if not images then
        return nil, err
      end
      local key = role .. ":" .. layer.bgSlot
      slotImageSets[key] = slotImageSets[key] or {}
      for _, image in ipairs(images) do
        if slotImageSets[key][image] == true then
          return nil, invalid("opening scene slot images collide", path)
        end
        slotImageSets[key][image] = true
      end
    end
  end
  if type(record.spriteClips) ~= "table" then
    return nil, invalid("opening scene sprite clips are malformed", path)
  end
  if type(record.assets) ~= "table" then
    return nil, invalid("opening scene asset index is malformed", path)
  end
  local clipIds = {}
  for _, clip in ipairs(record.spriteClips) do
    local ok, err = validateOpeningClip(clip, sceneNumber)
    if not ok then
      return nil, err
    end
    if clipIds[clip.id] == true then
      return nil, invalid("opening scene sprite clip ids collide", path)
    end
    clipIds[clip.id] = true
    local okClip, clipErr = checkOpeningAssetPath(cacheFs, clip.id, sceneNumber, "sprite clip")
    if not okClip then
      return nil, clipErr
    end
    if record.assets[clip.id] ~= true then
      return nil, invalid("opening scene sprite clip is missing from the asset index", path)
    end
  end
  for assetPath in pairs(record.assets) do
    local okAsset, assetErr = checkOpeningAssetPath(cacheFs, assetPath, sceneNumber, "indexed asset")
    if not okAsset then
      return nil, assetErr
    end
  end
  for _, images in pairs(slotImageSets) do
    for image in pairs(images) do
      if record.assets[image] ~= true then
        return nil, invalid("opening scene slot image is missing from the asset index", path)
      end
      local okImage, imageErr = checkOpeningAssetPath(cacheFs, image, sceneNumber, "layer art")
      if not okImage then
        return nil, imageErr
      end
    end
  end
  if type(record.models) ~= "table" then
    return nil, invalid("opening scene models are malformed", path)
  end
  if #record.models > 0 then
    if sceneNumber ~= 3 or #record.models ~= 3 then
      return nil, invalid("only opening scene 3 carries its three town models", path)
    end
    for _, model in ipairs(record.models) do
      if
        type(model) ~= "table"
        or type(model.descriptor) ~= "table"
        or type(model.clips) ~= "table"
        or #model.clips < 2
      then
        return nil, invalid("opening scene town keeps its two animation channels", path)
      end
      for _, clip in ipairs(model.clips) do
        if type(clip) ~= "table" or not isPositiveInteger(clip.frameCount) then
          return nil, invalid("opening scene town animation channel is malformed", path)
        end
      end
    end
  end
  -- The persisted particle set carries compiled emitters only; the boot
  -- stream record lives with the boot, never in generated data. A staged
  -- seed marks the previous generation and is rejected.
  if type(record.particles) ~= "table" or record.particles.seed ~= nil then
    return nil, invalid("opening scene particles are malformed", path)
  end
  local ok, err = validateOpeningEmitters(record.particles.emitters, sceneNumber)
  if not ok then
    return nil, err
  end
  ok, err = validateOpeningTimeline(cacheFs, record.timeline, sceneNumber, clipIds, slotImageSets, record.assets)
  if not ok then
    return nil, err
  end
  return record
end

local function hasWalkerPivot(visual)
  local pivot = type(visual) == "table" and visual.pivot
  return type(pivot) == "table" and pivot.x == 0.5 and pivot.y == 1
end

local function heroSubjectPath(path, heroId)
  if not generatedPath(path, "loader") then
    return false
  end
  return path == "assets/generated/startup/loader/subjects/heroes/" .. heroId .. ".g4im"
end

local function followerSubjectPath(path, speciesId)
  if not generatedPath(path, "loader") then
    return false
  end
  return path == "assets/generated/startup/loader/subjects/followers/" .. tostring(speciesId) .. ".g4im"
end

local function validSubjectEntry(entry, atlasPath)
  return type(entry) == "table"
    and onlyKeys(entry, { visual = true, atlasPath = true })
    and entry.atlasPath == atlasPath
    and hasAnimatedEastWalk(entry.visual)
    and hasWalkerPivot(entry.visual)
end

---@param cacheFs table<string, unknown> CacheFs-shaped staged-asset filesystem
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function StartupAssetCache.loadWalker(cacheFs, versionId)
  assert(EDITIONS[versionId], "walking catalog edition must be heartgold or soulsilver")
  local path = StartupAssetCache.walkerCatalogPath()
  local bundle, err = read(cacheFs, path, Contract.startupWalker.schema, versionId)
  if bundle == nil then
    return nil, err
  end
  local heroes = bundle.heroes
  if type(heroes) ~= "table" or not onlyKeys(heroes, { ethan = true, lyra = true }) then
    return nil, invalid("walking catalog heroes must name exactly ethan and lyra", path)
  end
  for _, heroId in ipairs({ "ethan", "lyra" }) do
    local expected = "assets/generated/startup/loader/subjects/heroes/" .. heroId .. ".g4im"
    local hero = heroes[heroId]
    if not validSubjectEntry(hero, expected) or not heroSubjectPath(hero.atlasPath, heroId) then
      return nil, invalid("walking catalog hero needs an animated east walk atlas with source pivot", path)
    end
    if not cacheFs:exists(hero.atlasPath, "file") then
      return nil, invalid("walking catalog hero atlas is missing", hero.atlasPath)
    end
  end
  local followers = bundle.followers
  if type(followers) ~= "table" then
    return nil, invalid("walking catalog followers must name every catalog follower", path)
  end
  local followerCount = 0
  for key, follower in pairs(followers) do
    followerCount = followerCount + 1
    local speciesId = tonumber(key)
    if speciesId == nil or speciesId % 1 ~= 0 or not FOLLOWER_SPECIES[speciesId] or key ~= tostring(speciesId) then
      return nil, invalid("walking catalog follower key is unknown", path)
    end
    local expected = "assets/generated/startup/loader/subjects/followers/" .. key .. ".g4im"
    if not validSubjectEntry(follower, expected) or not followerSubjectPath(follower.atlasPath, speciesId) then
      return nil, invalid("walking catalog follower needs an animated east walk atlas with source pivot", path)
    end
    if not cacheFs:exists(follower.atlasPath, "file") then
      return nil, invalid("walking catalog follower atlas is missing", follower.atlasPath)
    end
  end
  if followerCount ~= FOLLOWER_COUNT then
    return nil, invalid("walking catalog followers must name every catalog follower", path)
  end
  return bundle
end

-- Validates one staged title model with its referenced art: the model
-- carries its dynamic kind and model contract, and every referenced asset
-- lives under the title generated root and exists on the cache.
---@param cacheFs CacheFs staged-asset filesystem
---@param model unknown staged model under validation
---@param role string model role behind diagnostics
---@return boolean|nil, Errors.Error|nil
local function checkStagedModel(cacheFs, model, role)
  if type(model) ~= "table" or model.kind ~= "nitro-dynamic" or not pcall(ModelAsset.validate, model) then
    return nil, invalid(role .. " is malformed", TITLE_PATH)
  end
  for _, assetPath in ipairs(ModelAsset.referencedPaths(model)) do
    if not generatedPath(assetPath, "title") then
      return nil, invalid(role .. " references an asset outside its generated root", assetPath)
    end
    if not cacheFs:exists(assetPath, "file") then
      return nil, invalid(role .. " asset is missing", assetPath)
    end
  end
  return true
end

-- Validates one staged animation-channel set against its expected
-- category/kind pairs. Channels in the optional set may be absent (an
-- edition whose source carries no targets omits them instead of
-- publishing a trackless clip); every other channel is required and
-- every present channel carries compiled tracks.
---@param clips table<string, unknown> staged channels under validation
---@param expected table<string, { category: string, kind: string }> required category/kind by channel
---@param optional table<string, boolean> channels allowed to be absent
---@param qualifier string role qualifier behind diagnostics, "" for the title model
---@return boolean|nil, Errors.Error|nil
local function checkClipChannels(clips, expected, optional, qualifier)
  for name, want in pairs(expected) do
    local clip = clips[name]
    if clip == nil then
      if not optional[name] then
        return nil, invalid("title " .. qualifier .. name .. " channel is missing", TITLE_PATH)
      end
    elseif
      type(clip) ~= "table"
      or clip.category ~= want.category
      or clip.kind ~= want.kind
      or type(clip.compiled) ~= "table"
      or type(clip.tracks) ~= "table"
      or #clip.tracks == 0
    then
      return nil, invalid("title " .. qualifier .. name .. " channel is malformed", TITLE_PATH)
    end
  end
  return true
end

-- Checks one prompt color triple against its edition RGB within tolerance.
---@param value unknown staged color triple under validation
---@param expectedRgb number[] edition prompt RGB behind validation
---@return boolean
local function isPromptRgb(value, expectedRgb)
  return type(value) == "table"
    and #value == 3
    and isFiniteNumber(value[1])
    and isFiniteNumber(value[2])
    and isFiniteNumber(value[3])
    and math.abs(value[1] - expectedRgb[1]) < 1e-6
    and math.abs(value[2] - expectedRgb[2]) < 1e-6
    and math.abs(value[3] - expectedRgb[3]) < 1e-6
end

---@param cacheFs CacheFs
---@param versionId string
---@return table<string, unknown>|nil
---@return Errors.Error|string|nil
function StartupAssetCache.loadTitle(cacheFs, versionId)
  assert(EDITIONS[versionId], "title edition must be heartgold or soulsilver")
  local bundle, err = read(cacheFs, TITLE_PATH, Contract.startupTitle.schema, versionId)
  if bundle == nil then
    return nil, err
  end
  local okModel, modelErr = checkStagedModel(cacheFs, bundle.model, "title model")
  if not okModel then
    return nil, modelErr
  end
  if type(bundle.surfaces) ~= "table" or type(bundle.clips) ~= "table" or type(bundle.timeline) ~= "table" then
    return nil, invalid("title layers, clips, and timeline are required", TITLE_PATH)
  end
  if bundle.sequence ~= "SEQ_GS_POKEMON_THEME" then
    return nil, invalid("title theme identity is missing", TITLE_PATH)
  end
  local crySpeciesId = versionId == "heartgold" and 250 or 249
  if bundle.crySpeciesId ~= crySpeciesId then
    return nil, invalid("title legendary cry does not match edition", TITLE_PATH)
  end
  if
    bundle.kind ~= "animated-title"
    or bundle.legendary ~= (versionId == "heartgold" and "ho-oh" or "lugia")
    or bundle.menuSelectSequence ~= "SEQ_SE_DP_SELECT"
  then
    return nil, invalid("title identity or menu effect is incomplete", TITLE_PATH)
  end
  if
    type(bundle.clips) ~= "table"
    or not onlyKeys(bundle.clips, { joint = true, srt = true, color = true, pattern = true })
  then
    return nil, invalid("title animation channels are incomplete", TITLE_PATH)
  end
  local expectedClips = {
    joint = { category = "joint", kind = "trs" },
    srt = { category = "material", kind = "texsrt" },
    color = { category = "material", kind = "color" },
    pattern = { category = "material", kind = "pattern" },
  }
  local okClips, clipsErr = checkClipChannels(bundle.clips, expectedClips, { pattern = true }, "")
  if not okClips then
    return nil, clipsErr
  end
  if not hasAnimationClips(bundle.model, bundle.clips) then
    return nil, invalid("title animation channels do not validate against the model contract", TITLE_PATH)
  end
  local surfacesValid, surfaceError = validateTitleSurfaces(cacheFs, bundle.surfaces)
  if not surfacesValid then
    return nil, invalid(surfaceError, TITLE_PATH)
  end
  if
    type(bundle.sparkle) ~= "table"
    or not onlyKeys(bundle.sparkle, { model = true, clips = true })
    or type(bundle.sparkle.clips) ~= "table"
    or not onlyKeys(bundle.sparkle.clips, { joint = true, pattern = true })
  then
    return nil, invalid("title sparkle model or channels are malformed", TITLE_PATH)
  end
  local okSparkle, sparkleErr = checkStagedModel(cacheFs, bundle.sparkle.model, "title sparkle model")
  if not okSparkle then
    return nil, sparkleErr
  end
  local sparkleExpected =
    { joint = { category = "joint", kind = "trs" }, pattern = { category = "material", kind = "pattern" } }
  local okSparkleClips, sparkleClipsErr = checkClipChannels(bundle.sparkle.clips, sparkleExpected, {}, "sparkle ")
  if not okSparkleClips then
    return nil, sparkleClipsErr
  end
  if not hasAnimationClips(bundle.sparkle.model, bundle.sparkle.clips) then
    return nil, invalid("title sparkle channels do not validate against the model contract", TITLE_PATH)
  end
  if not validateTitleTimeline(bundle.timeline) then
    return nil, invalid("title camera or animation timeline is malformed", TITLE_PATH)
  end
  if type(bundle.projection) ~= "table" or not validateTitleProjection(bundle.projection) then
    return nil, invalid("title source projection is malformed", TITLE_PATH)
  end
  if type(bundle.lighting) ~= "table" or not validateTitleLighting(bundle.lighting) then
    return nil, invalid("title lighting profile is malformed", TITLE_PATH)
  end
  if not validateTitlePrompt(bundle.prompt) then
    return nil, invalid("title prompt is malformed", TITLE_PATH)
  end
  -- The prompt ink pins the edition text-palette entry compiled from
  -- src/title_screen.c: HeartGold RGB(27, 8, 0), SoulSilver
  -- RGB(0, 28, 31), each as 0..1 floats with shadow matching foreground.
  local expectedColor = versionId == "heartgold" and { foreground = 1, shadow = 1, background = 0 }
    or { foreground = 2, shadow = 2, background = 0 }
  local expectedRgb = versionId == "heartgold" and { 27 / 31, 8 / 31, 0 } or { 0, 28 / 31, 1 }
  if
    not onlyKeys(bundle.prompt.color, {
      foreground = true,
      shadow = true,
      background = true,
      foregroundRgb = true,
      shadowRgb = true,
    })
    or bundle.prompt.color.foreground ~= expectedColor.foreground
    or bundle.prompt.color.shadow ~= expectedColor.shadow
    or bundle.prompt.color.background ~= expectedColor.background
    or not isPromptRgb(bundle.prompt.color.foregroundRgb, expectedRgb)
    or not isPromptRgb(bundle.prompt.color.shadowRgb, expectedRgb)
  then
    return nil, invalid("title prompt palette does not match edition", TITLE_PATH)
  end
  return bundle
end

return StartupAssetCache
