-- Safari area customizer recipe: Lua-owned composition over generic
-- operations. Leaf jobs render the overlay-108 BG screens, the twelve
-- area pictures, and the cursor sprite sequences, project the shared
-- list-menu tiles and palette, and decode bank-429 messages; the
-- finalize derives the Cancel exit hit mask from the committed main
-- screen raster and assembles the semantic manifest fragments.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local Hashing = require("romdump.src.build.Hashing")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")
local SafariAreaCustomizerSources = require("romdump.src.config.SafariAreaCustomizerSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local SafariAreaCustomizer = {}

local SCREEN_ROLES = {
  { role = "main", stem = "main", screen = "mainScreen", char = "mainChar", palette = "mainPalette" },
  { role = "mainAlt", stem = "main-alt", screen = "mainAltScreen", char = "mainChar", palette = "mainPalette" },
  { role = "locked", stem = "sub-locked", screen = "subLockedScreen", char = "subChar", palette = "subPalette" },
  { role = "unlocked", stem = "sub-unlocked", screen = "subUnlockedScreen", char = "subChar", palette = "subPalette" },
  { role = "subAlt", stem = "sub-alt", screen = "subAltScreen", char = "subChar", palette = "subPalette" },
  { role = "page", stem = "page", screen = "pageScreen", char = "mainChar", palette = "mainPalette" },
  {
    role = "selectFrame",
    stem = "select-frame",
    screen = "selectFrameScreen",
    char = "mainChar",
    palette = "mainPalette",
  },
}

local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

function SafariAreaCustomizer.families(version)
  local archive = HgssArchives.resolve(SafariAreaCustomizerSources.archive.alias, version.id)
  local members = SafariAreaCustomizerSources.archive.members
  local assetDir = SafariAreaCustomizerCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end

  for _, screen in ipairs(SCREEN_ROLES) do
    add({
      name = "safari-area-customizer.screen-" .. screen.role,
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
  for areaType = 0, 11 do
    add({
      name = "safari-area-customizer.area-" .. areaType,
      operation = "nitro.g2d.cell",
      sources = {
        character = member(members.firstAreaChar + areaType),
        palette = member(members.areaPalette),
        cells = member(members.areaCells),
      },
      parameters = { cellId = 0, mapping = 0, emptyCell = "transparent_pixel" },
      outputs = { image = { kind = "file", path = assetDir .. "/area-" .. areaType .. ".g4im" } },
      size = "normal",
    })
  end
  for _, sequenceId in ipairs(SafariAreaCustomizerSources.cursorSequences) do
    add({
      name = "safari-area-customizer.cursor-" .. sequenceId,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(members.cursorChar),
        palette = member(members.cursorPalette),
        cells = member(members.cursorCells),
        animation = member(members.cursorAnimation),
      },
      parameters = { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" },
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/cursor-" .. sequenceId .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end

  local listMenuPath = HgssArchives.resolve(SafariAreaCustomizerSources.listMenu.archive.alias, version.id).path
  local listMenu = SafariAreaCustomizerSources.listMenu
  add({
    name = "safari-area-customizer.list-menu-tiles",
    operation = "nitro.g2d.tiles",
    sources = {
      character = martNarcMember(listMenuPath, listMenu.char),
      palette = martNarcMember(listMenuPath, listMenu.palette),
    },
    parameters = { allTiles = true, paletteBank = 0 },
    outputs = { image = { kind = "file", path = assetDir .. "/list-menu-tiles.g4im" } },
    size = "normal",
  })
  local paletteEntries = {}
  for index = 0, 15 do
    paletteEntries[#paletteEntries + 1] = index
  end
  add({
    name = "safari-area-customizer.list-menu-palette",
    operation = "nitro.g2d.palette",
    sources = { palette = martNarcMember(listMenuPath, listMenu.palette) },
    parameters = { banks = { 0 }, entries = paletteEntries },
    outputs = {},
    size = "normal",
  })
  local messagesPath = HgssArchives.resolve(SafariAreaCustomizerSources.messages.archive.alias, version.id).path
  add({
    name = "safari-area-customizer.messages",
    operation = "hgss.message_entries",
    sources = { archive = martNarcMember(messagesPath, SafariAreaCustomizerSources.messages.bank) },
    parameters = {
      messageIds = SafariAreaCustomizerSources.messages.messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "safari-area-customizer",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = SafariAreaCustomizerCache.manifestPath() },
      provenance = { kind = "file", path = SafariAreaCustomizerCache.provenancePath() },
      marker = { kind = "file", path = SafariAreaCustomizerCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- The native Cancel exit rect on the main screen (x192..255,
-- y168..191): one binary row per pixel row of the rect, derived from
-- the alpha of the committed main raster, whose transparent index
-- zero is the source-empty pixel the declared screen recipe preserves.
local EXIT_RECT_X = 192
local EXIT_RECT_Y = 168
local EXIT_RECT_WIDTH = 64
local EXIT_RECT_HEIGHT = 24

local function exitHitMask(mainBytes)
  assert(type(mainBytes) == "string", "the customizer finalize needs the committed main screen raster")
  local raster = RasterImageFormat.read(mainBytes)
  assert(
    raster.width >= EXIT_RECT_X + EXIT_RECT_WIDTH and raster.height >= EXIT_RECT_Y + EXIT_RECT_HEIGHT,
    "the main screen does not cover the Cancel exit rect"
  )
  assert(
    type(raster.indexData) == "string" and (raster.representation ~= "r8" or type(raster.paletteData) == "string"),
    "the main screen raster carries no readable pixel bytes"
  )
  local indices = raster.indexData --[[@as string]]
  local palette = raster.paletteData --[[@as string]]
  local rows = {}
  for row = 0, EXIT_RECT_HEIGHT - 1 do
    local y = EXIT_RECT_Y + row
    local bits = {}
    for column = 0, EXIT_RECT_WIDTH - 1 do
      local x = EXIT_RECT_X + column
      local alpha
      if raster.representation == "rgba8" then
        alpha = indices:byte((y * raster.width + x) * 4 + 4)
      elseif raster.representation == "r8" then
        local slot = assert(indices:byte(y * raster.width + x + 1), "every exit pixel names a palette slot")
        alpha = palette:byte(slot * 4 + 4)
      else
        error("the main screen raster uses an unsupported representation: " .. tostring(raster.representation))
      end
      assert(alpha == 0 or alpha == 255, "the main screen carries a non-binary alpha inside the exit rect")
      bits[column + 1] = alpha == 255 and "1" or "0"
    end
    rows[row + 1] = table.concat(bits)
  end
  return rows
end

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

---@param results table<string, unknown>
---@param romSha1 string
---@param mainRasterBytes string|nil committed main screen .g4im bytes
---@return table<string, unknown>
function SafariAreaCustomizer.buildSafariAreaCustomizerFinalize(results, romSha1, mainRasterBytes)
  local directory = SafariAreaCustomizerCache.assetDir()
  local function result(name)
    return assert(results[name], "safari-area-customizer finalize needs adopted result for " .. name)
  end
  local function imageRecord(name, expectedPath, keepOrigin)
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
      offsetX = keepOrigin and (metadata.originX or 0) or 0,
      offsetY = keepOrigin and (metadata.originY or 0) or 0,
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
  for _, screen in ipairs(SCREEN_ROLES) do
    screens[screen.role] =
      imageRecord("safari-area-customizer.screen-" .. screen.role, directory .. "/" .. screen.stem .. ".g4im", false)
  end
  assert(screens.locked.image ~= screens.unlocked.image, "the unlock screen variants must publish distinct screens")

  local areas = {}
  local seenAreas = {}
  for areaType = 0, 11 do
    local record =
      imageRecord("safari-area-customizer.area-" .. areaType, directory .. "/area-" .. areaType .. ".g4im", true)
    assert(seenAreas[record.image] == nil, "area pictures must never share one image")
    seenAreas[record.image] = true
    record.areaType = areaType
    areas[areaType + 1] = record
  end

  local cursors = {}
  for _, sequenceId in ipairs(SafariAreaCustomizerSources.cursorSequences) do
    cursors[sequenceId + 1] = clipRecord("safari-area-customizer.cursor-" .. sequenceId, "cursor-" .. sequenceId)
  end

  local messages = {}
  for _, entry in ipairs(assert(result("safari-area-customizer.messages").entries, "customizer messages are missing")) do
    messages[entry.id] = martTokenize(entry.tokens)
  end
  for _, messageId in ipairs(SafariAreaCustomizerSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, "customizer messages are incomplete: " .. messageId)
  end

  local listMenuTiles =
    imageRecord("safari-area-customizer.list-menu-tiles", directory .. "/list-menu-tiles.g4im", false)
  local paletteEntries =
    assert(result("safari-area-customizer.list-menu-palette").entries, "list-menu palette entries are missing")
  assert(#paletteEntries == 16, "list-menu palette projection carries its bank")
  local listMenuPalette = {}
  for position, entry in ipairs(paletteEntries) do
    assert(entry.bank == 0 and entry.index == position - 1, "list-menu palette entries keep bank order")
    assert(
      isInteger(entry.r)
        and entry.r >= 0
        and entry.r <= 255
        and isInteger(entry.g)
        and entry.g >= 0
        and entry.g <= 255
        and isInteger(entry.b)
        and entry.b >= 0
        and entry.b <= 255,
      "list-menu palette entry carries its color"
    )
    listMenuPalette[position] = { r = entry.r, g = entry.g, b = entry.b }
  end

  local manifest = {
    schema = SafariAreaCustomizerCache.SCHEMA,
    screens = screens,
    areas = areas,
    cursors = cursors,
    messages = messages,
    listMenu = { tiles = listMenuTiles, palette = listMenuPalette },
    exitHitMask = exitHitMask(mainRasterBytes),
  }
  assert(SafariAreaCustomizerCache.isValidExitHitMask(manifest.exitHitMask), "the derived exit mask is valid")

  local dependencies = {
    {
      name = "assetContract",
      sha1 = SafariAreaCustomizerCache.FORMAT .. ":" .. SafariAreaCustomizerCache.SCHEMA,
    },
    { name = "safariAreaCustomizerSources", sha1 = Hashing.hashLua(SafariAreaCustomizerSources) },
  }
  local provenance = {
    cacheFormat = SafariAreaCustomizerCache.FORMAT,
    schema = SafariAreaCustomizerCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(SafariAreaCustomizerSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = SafariAreaCustomizerCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = SafariAreaCustomizerCache.referencedPaths(manifest),
  }
end

return SafariAreaCustomizer
