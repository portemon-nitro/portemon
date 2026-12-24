-- Safari decoration recipe: Lua-owned composition over generic
-- operations. Leaf jobs render the overlay-108 BG screens and the
-- sprite sequences and decode bank-430 messages; the finalize folds
-- in the authored preview camera and the semantic object catalog and
-- assembles the manifest fragments.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local Hashing = require("romdump.src.build.Hashing")
local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")
local SafariDecorationSources = require("romdump.src.config.SafariDecorationSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local SafariDecoration = {}

local SCREEN_ROLES = {
  { role = "model", stem = "model", screen = "modelScreen", char = "mainChar", palette = "mainPalette" },
  { role = "backdrop", stem = "backdrop", screen = "backdropScreen", char = "mainChar", palette = "mainPalette" },
  { role = "list", stem = "list", screen = "listScreen", char = "subChar", palette = "subPalette" },
  { role = "confirm", stem = "confirm", screen = "confirmScreen", char = "subChar", palette = "subPalette" },
  { role = "listFrame", stem = "list-frame", screen = "listFrameScreen", char = "subChar", palette = "subPalette" },
}

local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

function SafariDecoration.families(version)
  local archive = HgssArchives.resolve(SafariDecorationSources.archive.alias, version.id)
  local members = SafariDecorationSources.archive.members
  local assetDir = SafariDecorationCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end

  for _, screen in ipairs(SCREEN_ROLES) do
    add({
      name = "safari-decoration.screen-" .. screen.role,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(members[screen.char]),
        palette = member(members[screen.palette]),
        screen = member(members[screen.screen]),
      },
      parameters = { transparentZero = true, backdrop = false },
      outputs = { image = { kind = "file", path = assetDir .. "/" .. screen.stem .. ".g4im" } },
      size = "normal",
    })
  end
  for _, sequenceId in ipairs(SafariDecorationSources.spriteSequences) do
    add({
      name = "safari-decoration.sprite-" .. sequenceId,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(members.spriteChar),
        palette = member(members.spritePalette),
        cells = member(members.spriteCells),
        animation = member(members.spriteAnimation),
      },
      parameters = { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" },
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/sprite-" .. sequenceId .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end

  local messagesPath = HgssArchives.resolve(SafariDecorationSources.messages.archive.alias, version.id).path
  add({
    name = "safari-decoration.messages",
    operation = "hgss.message_entries",
    sources = { archive = martNarcMember(messagesPath, SafariDecorationSources.messages.bank) },
    parameters = {
      messageIds = SafariDecorationSources.messages.messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "safari-decoration",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = SafariDecorationCache.manifestPath() },
      provenance = { kind = "file", path = SafariDecorationCache.provenancePath() },
      marker = { kind = "file", path = SafariDecorationCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

---@param results table<string, unknown>
---@param romSha1 string
---@return table<string, unknown>
function SafariDecoration.buildSafariDecorationFinalize(results, romSha1)
  local directory = SafariDecorationCache.assetDir()
  local function result(name)
    return assert(results[name], "safari-decoration finalize needs adopted result for " .. name)
  end
  local function imageRecord(name, expectedPath)
    local metadata = result(name)
    assert(metadata.path == expectedPath, name .. " projection path does not match its declaration")
    assert(
      isInteger(metadata.width) and metadata.width > 0 and isInteger(metadata.height) and metadata.height > 0,
      name .. " projection carries its size"
    )
    return {
      image = metadata.path,
      width = metadata.width,
      height = metadata.height,
      offsetX = 0,
      offsetY = 0,
    }
  end
  local function clipRecord(name, stem)
    local metadata = result(name)
    local playback = PLAYBACK_BY_MODE[metadata.playMode]
    assert(playback ~= nil, name .. " projection carries an unsupported source play mode")
    assert(type(metadata.frames) == "table" and #metadata.frames > 0, name .. " projection frames are missing")
    assert(
      isInteger(metadata.loopStartFrameIdx)
        and metadata.loopStartFrameIdx >= 0
        and metadata.loopStartFrameIdx < #metadata.frames,
      name .. " projection loop origin is outside the sequence"
    )
    local reverse = metadata.playMode == "reverse" or metadata.playMode == "reverse_loop"
    local frames, totalTicks = {}, 0
    local first, last, step = 1, #metadata.frames, 1
    if reverse then
      first, last, step = #metadata.frames, 1, -1
    end
    for position = first, last, step do
      local frame = metadata.frames[position]
      local expectedPath = directory .. "/" .. stem .. "-" .. frame.frameId .. ".g4im"
      assert(frame.path == expectedPath, name .. " projection frame path does not match its declaration")
      assert(
        isInteger(frame.width) and frame.width > 0 and isInteger(frame.height) and frame.height > 0,
        name .. " projection frame carries its size"
      )
      assert(isInteger(frame.duration) and frame.duration > 0, name .. " projection frame duration must be positive")
      frames[#frames + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX or 0,
        offsetY = frame.originY or 0,
        ticks = frame.duration,
      }
      totalTicks = totalTicks + frame.duration
    end
    if #frames == 1 then
      playback = "static"
    end
    return { playback = playback, loopFrom = metadata.loopStartFrameIdx + 1, totalTicks = totalTicks, frames = frames }
  end

  local screens = {}
  local seenScreens = {}
  for _, screen in ipairs(SCREEN_ROLES) do
    local record = imageRecord("safari-decoration.screen-" .. screen.role, directory .. "/" .. screen.stem .. ".g4im")
    assert(seenScreens[record.image] == nil, "decoration screens must never share one image")
    seenScreens[record.image] = true
    screens[screen.role] = record
  end

  local sprites = {}
  for _, sequenceId in ipairs(SafariDecorationSources.spriteSequences) do
    sprites[sequenceId + 1] = clipRecord("safari-decoration.sprite-" .. sequenceId, "sprite-" .. sequenceId)
  end

  local messages = {}
  for _, entry in ipairs(assert(result("safari-decoration.messages").entries, "decoration messages are missing")) do
    messages[entry.id] = martTokenize(entry.tokens)
  end
  for _, messageId in ipairs(SafariDecorationSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, "decoration messages are incomplete: " .. messageId)
  end

  local cameraSource = SafariDecorationSources.camera
  local cameraObjects = {}
  for objectId = 0, 23 do
    local entry = assert(cameraSource.objects[objectId + 1], "every object carries its authored camera")
    cameraObjects[objectId + 1] = {
      distance = entry.distance,
      target = { x = entry.target.x, y = entry.target.y, z = entry.target.z },
    }
  end
  local SafariZoneCompiler = require("romdump.src.digest.encounters.SafariZoneCompiler")
  local catalog = SafariZoneCompiler.objectData()
  local objects = {}
  for objectId = 0, 23 do
    local record = assert(catalog[objectId], "every object publishes its model identity")
    objects[objectId + 1] = {
      objectId = objectId,
      modelKey = record.modelKey,
      femaleModelKey = record.femaleModelKey,
    }
  end

  local manifest = {
    schema = SafariDecorationCache.SCHEMA,
    screens = screens,
    sprites = sprites,
    messages = messages,
    camera = {
      distance = cameraSource.distance,
      angle = { x = cameraSource.angleXIndex, y = cameraSource.angleYIndex },
      fov = cameraSource.fov,
      near = cameraSource.near,
      far = cameraSource.far,
      objects = cameraObjects,
    },
    objects = objects,
  }

  local dependencies = {
    {
      name = "assetContract",
      sha1 = SafariDecorationCache.FORMAT .. ":" .. SafariDecorationCache.SCHEMA,
    },
    { name = "safariDecorationSources", sha1 = Hashing.hashLua(SafariDecorationSources) },
  }
  local provenance = {
    cacheFormat = SafariDecorationCache.FORMAT,
    schema = SafariDecorationCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(SafariDecorationSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = SafariDecorationCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = SafariDecorationCache.referencedPaths(manifest),
  }
end

return SafariDecoration
