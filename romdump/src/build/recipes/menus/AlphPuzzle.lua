-- Ruins of Alph picture-puzzle recipe: Lua-owned composition over
-- generic operations. Leaf jobs render both panes and the hover
-- screen, realize the four boards' tile frames with alpha-pulse
-- masks, the cursor clips, the palette subsets and the bank-2
-- messages; buildAlphPuzzleFinalize assembles the manifest,
-- provenance and marker emitted by the emit.bundle root.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local AlphPuzzleCache = require("libs.assets.src.AlphPuzzleCache")
local AlphPuzzleSources = require("romdump.src.config.AlphPuzzleSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local SCREEN_ROLES = {
  { role = "main", stem = "main" },
  { role = "sub", stem = "sub" },
  { role = "subOverlay", stem = "sub-overlay" },
  { role = "hover", stem = "hover" },
}

local function alphPuzzleFamilies(version)
  local archive = HgssArchives.resolve(AlphPuzzleSources.archive.symbol, version.id)
  local messages = HgssArchives.resolve(AlphPuzzleSources.messages.archive.alias, version.id)
  local members = AlphPuzzleSources.archive.members
  local assetDir = AlphPuzzleCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end
  local screenMembers = {
    main = members.mainScreen,
    sub = members.subScreen,
    subOverlay = members.subOverlayScreen,
    hover = members.hoverScreen,
  }
  for _, screen in ipairs(SCREEN_ROLES) do
    add({
      name = "alph-puzzle.screen-" .. screen.role,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(members.bgChar),
        palette = member(members.bgPalette),
        screen = member(screenMembers[screen.role]),
      },
      parameters = { transparentZero = true, backdrop = false },
      outputs = { image = { kind = "file", path = assetDir .. "/" .. screen.stem .. ".g4im" } },
      size = "normal",
    })
  end
  for puzzleId = 0, 3 do
    for sequenceId = 0, 15 do
      add({
        name = "alph-puzzle.tile-" .. puzzleId .. "-" .. sequenceId,
        operation = "nitro.g2d.animation",
        sources = {
          character = member(members.firstTileChar + puzzleId),
          palette = member(members.objPalette),
          cells = member(members.tileCells),
          animation = member(members.tileAnim),
        },
        parameters = {
          sequenceId = sequenceId,
          mapping = 0,
          emptyCell = "transparent_pixel",
          maskSlotWindow = {
            offset = AlphPuzzleSources.clearPulse.offset,
            count = AlphPuzzleSources.clearPulse.count,
          },
        },
        outputs = {
          frames = {
            kind = "id",
            directory = assetDir .. "/tile-" .. puzzleId .. "-" .. sequenceId .. "-",
            suffix = ".g4im",
            minDigits = 1,
          },
          frameMasks = {
            kind = "id",
            directory = assetDir .. "/tile-" .. puzzleId .. "-" .. sequenceId .. "-",
            suffix = "-pulse.g4im",
            minDigits = 1,
          },
        },
        size = "normal",
      })
    end
  end
  for sequenceId = 0, 3 do
    add({
      name = "alph-puzzle.cursor-" .. sequenceId,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(members.cursorChar),
        palette = member(members.objPalette),
        cells = member(members.cursorCells),
        animation = member(members.cursorAnim),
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
  local function paletteLeaf(name, palettePath, paletteMember, entries)
    add({
      name = name,
      operation = "nitro.g2d.palette",
      sources = { palette = martNarcMember(palettePath, paletteMember) },
      parameters = { banks = { entries.bank }, entries = entries.indices },
      outputs = {},
      size = "normal",
    })
  end
  local pulse = AlphPuzzleSources.clearPulse
  local pulseIndices = {}
  for index = 0, pulse.count - 1 do
    pulseIndices[#pulseIndices + 1] = pulse.firstIndex + index
  end
  paletteLeaf(
    "alph-puzzle.palette-pulse",
    archive.path,
    members.objPalette,
    { bank = pulse.bank, indices = pulseIndices }
  )
  local windowPalette = AlphPuzzleSources.windowTextPalette
  local windowIndices = {}
  for index = 0, windowPalette.count - 1 do
    windowIndices[#windowIndices + 1] = index
  end
  paletteLeaf(
    "alph-puzzle.palette-window",
    archive.path,
    members.bgPalette,
    { bank = windowPalette.bank, indices = windowIndices }
  )
  local fontPalette = AlphPuzzleSources.fontPalette
  local fontIndices = {}
  for index = 0, fontPalette.count - 1 do
    fontIndices[#fontIndices + 1] = index
  end
  add({
    name = "alph-puzzle.palette-font",
    operation = "nitro.g2d.palette",
    sources = {
      palette = martNarcMember(HgssArchives.resolve(fontPalette.archive.alias, version.id).path, fontPalette.memberId),
    },
    parameters = { banks = { 0 }, entries = fontIndices },
    outputs = {},
    size = "normal",
  })
  add({
    name = "alph-puzzle.messages",
    operation = "hgss.message_entries",
    sources = { archive = martNarcMember(messages.path, AlphPuzzleSources.messages.bank) },
    parameters = {
      messageIds = AlphPuzzleSources.messages.messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "alph-puzzle",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = AlphPuzzleCache.manifestPath() },
      provenance = { kind = "file", path = AlphPuzzleCache.provenancePath() },
      marker = { kind = "file", path = AlphPuzzleCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

local function buildAlphPuzzleFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local directory = AlphPuzzleCache.assetDir()
  local function result(name)
    return assert(results[name], "alph-puzzle finalize needs adopted results for " .. name)
  end
  local function screenRecord(leafName, stem)
    local metadata = result(leafName)
    local expectedPath = directory .. "/" .. stem .. ".g4im"
    assert(metadata.path == expectedPath, "alph-puzzle screen path does not match its binding: " .. leafName)
    return { image = expectedPath, width = metadata.width, height = metadata.height, offsetX = 0, offsetY = 0 }
  end
  local screens = {}
  for _, screen in ipairs(SCREEN_ROLES) do
    screens[screen.role] = screenRecord("alph-puzzle.screen-" .. screen.role, screen.stem)
  end
  local hoverScreen = screens.hover
  assert(hoverScreen.width >= 96 and hoverScreen.height >= 32, "hover projection carries its three marks")
  local hoverPatches = {}
  for role = 1, 3 do
    hoverPatches[role] = {
      image = hoverScreen.image,
      width = 32,
      height = 32,
      offsetX = 0,
      offsetY = 0,
      region = { x = (role - 1) * 32, y = 0, width = 32, height = 32 },
    }
  end
  local puzzles = {}
  for puzzleId = 0, 3 do
    local tiles = {}
    for sequenceId = 0, 15 do
      local metadata = result("alph-puzzle.tile-" .. puzzleId .. "-" .. sequenceId)
      assert(type(metadata.frames) == "table" and #metadata.frames == 1, "tile sequence must carry exactly one frame")
      local frame = metadata.frames[1]
      local expectedPath = directory .. "/tile-" .. puzzleId .. "-" .. sequenceId .. "-" .. frame.frameId .. ".g4im"
      assert(frame.path == expectedPath, "tile frame path does not match its declaration")
      tiles[sequenceId + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX,
        offsetY = frame.originY,
        pulse = {
          image = assert(frame.maskPath, "tile frame carries its pulse mask"),
          width = frame.width,
          height = frame.height,
          offsetX = 0,
          offsetY = 0,
        },
      }
    end
    puzzles[puzzleId] = { tiles = tiles }
  end
  local function clipRecord(leafName, _)
    local metadata = result(leafName)
    local playback = PLAYBACK_BY_MODE[metadata.playMode]
    assert(playback ~= nil, "cursor projection carries an unsupported source play mode")
    assert(metadata.playMode ~= "reverse_loop", "cursor projection carries an unsupported reverse-loop play mode")
    assert(
      type(metadata.loopStartFrameIdx) == "number"
        and metadata.loopStartFrameIdx >= 0
        and metadata.loopStartFrameIdx < #metadata.frames,
      "cursor projection loop origin is outside the sequence"
    )
    local reverse = metadata.playMode == "reverse"
    local frames, totalTicks = {}, 0
    local first, last, step = 1, #metadata.frames, 1
    if reverse then
      first, last, step = #metadata.frames, 1, -1
    end
    for position = first, last, step do
      local frame = metadata.frames[position]
      frames[#frames + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX,
        offsetY = frame.originY,
        ticks = frame.duration,
      }
      totalTicks = totalTicks + frame.duration
    end
    if #frames == 1 then
      playback = "static"
    end
    return { playback = playback, loopFrom = metadata.loopStartFrameIdx + 1, totalTicks = totalTicks, frames = frames }
  end
  local cursor = {}
  for sequenceId = 0, 3 do
    cursor[sequenceId] = clipRecord("alph-puzzle.cursor-" .. sequenceId, "cursor-" .. sequenceId)
  end
  local function paletteColors(leafName, bank, firstIndex, count)
    local entries = assert(result(leafName).entries, "palette projection carries its entries")
    assert(#entries == count, "palette projection entry count disagrees with its declaration")
    local colors = {}
    for position, entry in ipairs(entries) do
      assert(
        entry.bank == bank and entry.index == bank * 16 + firstIndex + position - 1,
        "palette entries keep bank order"
      )
      colors[position] = { r = entry.r, g = entry.g, b = entry.b }
    end
    return colors
  end
  local pulse = AlphPuzzleSources.clearPulse
  local pulseSpec = AlphPuzzleSources.clearPulse
  local clearPulse = {
    offset = pulseSpec.offset,
    count = pulseSpec.count,
    entries = paletteColors("alph-puzzle.palette-pulse", pulse.bank, pulse.firstIndex, pulse.count),
    rampUpTicks = pulseSpec.rampUpTicks,
    rampDownTicks = pulseSpec.rampDownTicks,
  }
  local windowSpec = AlphPuzzleSources.windowTextPalette
  local bankColors = {}
  for position, color in ipairs(paletteColors("alph-puzzle.palette-window", windowSpec.bank, 0, windowSpec.count)) do
    bankColors[position - 1] = color
  end
  local function textColorTriple(foreground, shadow, background)
    return {
      foreground = assert(bankColors[foreground], "window palette carries its foreground entry"),
      shadow = assert(bankColors[shadow], "window palette carries its shadow entry"),
      background = assert(bankColors[background], "window palette carries its background entry"),
    }
  end
  local fontSpec = AlphPuzzleSources.fontPalette
  local fontColors = {}
  for position, color in ipairs(paletteColors("alph-puzzle.palette-font", 0, 0, fontSpec.count)) do
    fontColors[position - 1] = color
  end
  local confirmTriple = {
    foreground = assert(fontColors[1], "font palette carries its foreground entry"),
    shadow = assert(fontColors[2], "font palette carries its shadow entry"),
    background = assert(fontColors[15], "font palette carries its background entry"),
  }
  local messagesById = {}
  for _, entry in ipairs(result("alph-puzzle.messages").entries) do
    messagesById[entry.id] = martTokenize(entry.tokens)
  end
  for _, messageId in ipairs(AlphPuzzleSources.messages.messageIds) do
    assert(messagesById[messageId] ~= nil, "puzzle projection is missing message " .. messageId)
  end
  local hints = {}
  for puzzleId = 0, 3 do
    hints[puzzleId] = messagesById[puzzleId + 1]
  end
  local manifest = {
    schema = AlphPuzzleCache.SCHEMA,
    backgrounds = {
      main = screens.main,
      sub = screens.sub,
      subOverlay = screens.subOverlay,
      hoverScreen = screens.hover,
      hoverPatches = hoverPatches,
    },
    puzzles = puzzles,
    clips = { cursor = cursor },
    clearPulse = clearPulse,
    textColors = {
      hint = textColorTriple(2, 1, 0),
      quit = {
        [0] = textColorTriple(1, 2, 0),
        [1] = textColorTriple(3, 4, 0),
        [2] = textColorTriple(5, 6, 0),
      },
      confirm = confirmTriple,
    },
    texts = { quit = messagesById[0], confirmQuit = messagesById[5], hints = hints },
    audio = martCopy(AlphPuzzleSources.audio),
  }
  for _, role in ipairs({ "main", "sub", "subOverlay" }) do
    local pane = manifest.backgrounds[role]
    assert(pane.width == 256 and pane.height >= 192, "the " .. role .. " pane must publish the native 256-wide raster")
  end
  local dependencies = {
    { name = "assetContract", sha1 = AlphPuzzleCache.FORMAT .. ":" .. AlphPuzzleCache.SCHEMA },
    { name = "alphPuzzleSources", sha1 = Hashing.hashLua(AlphPuzzleSources) },
  }
  local provenance = {
    cacheFormat = AlphPuzzleCache.FORMAT,
    schema = AlphPuzzleCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(AlphPuzzleSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
      { role = "marker", kind = "bytes", value = AlphPuzzleCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = provenance },
    },
    references = AlphPuzzleCache.referencedPaths(manifest),
  }
end

return {
  families = alphPuzzleFamilies,
  buildAlphPuzzleFinalize = buildAlphPuzzleFinalize,
}
