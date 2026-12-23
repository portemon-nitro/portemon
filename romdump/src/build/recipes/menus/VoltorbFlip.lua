-- Voltorb Flip recipe: Lua-owned composition over generic
-- operations. Leaf jobs render the board and sub screens, the sprite
-- sequences, the card/memo/list/digit tile fragments, the text ink
-- palettes and the bank messages; buildVoltorbFlipFinalize assembles
-- the manifest, provenance and marker emitted by the emit.bundle
-- root.

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")
local VoltorbFlipSources = require("romdump.src.config.VoltorbFlipSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local SCREEN_ROLES = {
  { role = "board", engine = "main", screen = "boardScreen" },
  { role = "coins", engine = "sub", screen = "coinsScreen" },
  { role = "hint", engine = "sub", screen = "hintScreen" },
  { role = "howToPlay", engine = "sub", screen = "howToPlayScreen" },
  { role = "memoTutorial", engine = "sub", screen = "memoTutorialScreen" },
}

local function voltorbFlipFamilies(version)
  local archive = HgssArchives.resolve(VoltorbFlipSources.archive.alias, version.id)
  local members = VoltorbFlipSources.archive.members
  local assetDir = VoltorbFlipCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end
  local visibleTiles = VoltorbFlipSources.archive.visibleHeight / 8
  for _, screen in ipairs(SCREEN_ROLES) do
    local charMember = screen.engine == "main" and members.mainChar or members.subChar
    local paletteMember = screen.engine == "main" and members.mainPalette or members.subPalette
    add({
      name = "voltorb-flip.screen-" .. screen.role,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(charMember),
        palette = member(paletteMember),
        screen = member(members[screen.screen]),
      },
      parameters = {
        transparentZero = true,
        backdrop = true,
        region = { x = 0, y = 0, widthTiles = 32, heightTiles = visibleTiles },
      },
      outputs = { image = { kind = "file", path = assetDir .. "/screen-" .. screen.role .. ".g4im" } },
      size = "normal",
    })
  end
  local function animationLeaf(
    name,
    sequenceId,
    paletteMember,
    charMember,
    cellsMember,
    animMember,
    stem,
    paletteOverride
  )
    local parameters = {
      sequenceId = sequenceId,
      mapping = VoltorbFlipSources.archive.cellMapping,
      emptyCell = "transparent_pixel",
    }
    if paletteOverride ~= nil then
      parameters.paletteOverride = paletteOverride
    end
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(charMember),
        palette = member(paletteMember),
        cells = member(cellsMember),
        animation = member(animMember),
      },
      parameters = parameters,
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/" .. stem .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  local animations = VoltorbFlipSources.animations
  for sequenceId = animations.mainFirstSequenceId, animations.mainLastSequenceId do
    animationLeaf(
      "voltorb-flip.animation-main-" .. sequenceId,
      sequenceId,
      members.mainObjPalette,
      members.mainObjChar,
      members.mainCells,
      members.mainAnimation,
      "main-" .. sequenceId
    )
  end
  for _, bank in ipairs(animations.cursorPaletteBanks) do
    for _, sequenceId in ipairs(animations.cursorSequences) do
      animationLeaf(
        "voltorb-flip.animation-cursor-" .. bank .. "-" .. sequenceId,
        sequenceId,
        members.mainObjPalette,
        members.mainObjChar,
        members.mainCells,
        members.mainAnimation,
        "cursor-" .. bank .. "-" .. sequenceId,
        bank
      )
    end
  end
  animationLeaf(
    "voltorb-flip.animation-sub-0",
    animations.subSequenceId,
    members.subObjPalette,
    members.subObjChar,
    members.subCells,
    members.subAnimation,
    "sub-0"
  )
  local function cardBlock(baseTile)
    local tiles = {}
    for row = 0, 2 do
      for column = 0, 2 do
        tiles[#tiles + 1] = baseTile + row * 32 + column
      end
    end
    return tiles
  end
  local function tilesLeaf(name, charMember, paletteMember, tileList, widthTiles, heightTiles, stem, backdrop)
    local entries = {}
    for index, tile in ipairs(tileList) do
      local destX = (index - 1) % widthTiles
      local destY = math.floor((index - 1) / widthTiles)
      entries[#entries + 1] = { sourceIndex = tile, destX = destX, destY = destY, bank = 0 }
    end
    add({
      name = name,
      operation = "nitro.g2d.tiles",
      sources = {
        character = member(charMember),
        palette = member(paletteMember),
      },
      parameters = {
        widthTiles = widthTiles,
        heightTiles = heightTiles,
        entries = entries,
        backdrop = backdrop,
      },
      outputs = { image = { kind = "file", path = assetDir .. "/" .. stem .. ".g4im" } },
      size = "normal",
    })
  end
  local sharedSources = VoltorbFlipSources.cards.shared
  tilesLeaf(
    "voltorb-flip.card-back",
    members.mainChar,
    members.mainPalette,
    cardBlock(sharedSources.back),
    3,
    3,
    "card-back",
    true
  )
  tilesLeaf(
    "voltorb-flip.card-edge",
    members.mainChar,
    members.mainPalette,
    cardBlock(sharedSources.edge),
    3,
    3,
    "card-edge",
    true
  )
  tilesLeaf(
    "voltorb-flip.card-back-angle",
    members.mainChar,
    members.mainPalette,
    cardBlock(sharedSources.backAngle),
    3,
    3,
    "card-back-angle",
    true
  )
  for face = 0, 3 do
    local pair = VoltorbFlipSources.cards.faces[face]
    tilesLeaf(
      "voltorb-flip.card-face-" .. face .. "-angle",
      members.mainChar,
      members.mainPalette,
      cardBlock(pair.angle),
      3,
      3,
      "card-face-" .. face .. "-angle",
      true
    )
    tilesLeaf(
      "voltorb-flip.card-face-" .. face .. "-front",
      members.mainChar,
      members.mainPalette,
      cardBlock(pair.front),
      3,
      3,
      "card-face-" .. face .. "-front",
      true
    )
  end
  local memoTiles = VoltorbFlipSources.tiles.memo
  for _, role in ipairs({ "voltorb", "one", "two", "three" }) do
    tilesLeaf(
      "voltorb-flip.memo-" .. role,
      members.mainChar,
      members.mainPalette,
      { memoTiles[role] },
      1,
      1,
      "memo-" .. role,
      false
    )
  end
  for digit = 0, 9 do
    tilesLeaf(
      "voltorb-flip.points-digit-" .. digit,
      members.mainChar,
      members.mainPalette,
      { VoltorbFlipSources.tiles.pointsDigitFirstTile + digit },
      1,
      1,
      "hint-points-" .. digit,
      false
    )
  end
  for digit = 0, 5 do
    tilesLeaf(
      "voltorb-flip.voltorb-digit-" .. digit,
      members.mainChar,
      members.mainPalette,
      { VoltorbFlipSources.tiles.voltorbDigitTopTile + digit, VoltorbFlipSources.tiles.voltorbDigitBottomTile + digit },
      1,
      2,
      "hint-voltorb-" .. digit,
      false
    )
  end
  local listSource = VoltorbFlipSources.listMenu
  local listPath = HgssArchives.resolve(listSource.archive, version.id).path
  for tileId = listSource.firstTile, listSource.lastTile do
    add({
      name = "voltorb-flip.list-tile-" .. tileId,
      operation = "nitro.g2d.tiles",
      sources = {
        character = martNarcMember(listPath, listSource.charMember),
        palette = martNarcMember(listPath, listSource.paletteMember),
      },
      parameters = {
        widthTiles = 1,
        heightTiles = 1,
        entries = { { sourceIndex = tileId, destX = 0, destY = 0, bank = 0 } },
      },
      outputs = { image = { kind = "file", path = assetDir .. "/list-tile-" .. tileId .. ".g4im" } },
      size = "normal",
    })
  end
  for digit = 0, 9 do
    local tiles = {}
    for _, base in ipairs(VoltorbFlipSources.tiles.coinDigitBases) do
      tiles[#tiles + 1] = base + digit * 2
    end
    tilesLeaf(
      "voltorb-flip.coin-digit-" .. digit,
      members.subChar,
      members.subPalette,
      tiles,
      2,
      #tiles / 2,
      "coin-digit-" .. digit,
      true
    )
  end
  local function paletteLeaf(name, palettePath, memberId, bank, indices)
    add({
      name = name,
      operation = "nitro.g2d.palette",
      sources = { palette = martNarcMember(palettePath, memberId) },
      parameters = { banks = { bank }, entries = indices },
      outputs = {},
      size = "normal",
    })
  end
  for _, role in ipairs({ "main", "subLabel", "title", "boardLabel", "listNormal", "listSelected" }) do
    local ink = VoltorbFlipSources.textInk[role]
    paletteLeaf(
      "voltorb-flip.palette-" .. role,
      HgssArchives.resolve(ink.archive, version.id).path,
      ink.member,
      0,
      { ink.foreground, ink.shadow, ink.background }
    )
  end
  local messageIds = {}
  for messageId = VoltorbFlipSources.messages.firstId, VoltorbFlipSources.messages.lastId do
    messageIds[#messageIds + 1] = messageId
  end
  add({
    name = "voltorb-flip.messages",
    operation = "hgss.message_entries",
    sources = {
      archive = martNarcMember(
        HgssArchives.resolve(VoltorbFlipSources.messages.archive.alias, version.id).path,
        VoltorbFlipSources.messages.bank
      ),
    },
    parameters = {
      messageIds = messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "voltorb-flip",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = VoltorbFlipCache.manifestPath() },
      provenance = { kind = "file", path = VoltorbFlipCache.provenancePath() },
      marker = { kind = "file", path = VoltorbFlipCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function buildVoltorbFlipFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.build.Hashing")
  local directory = VoltorbFlipCache.assetDir()
  local function result(name)
    return assert(results[name], "voltorb-flip finalize needs adopted results for " .. name)
  end
  local function screenRecord(leafName, stem)
    local metadata = result(leafName)
    local expectedPath = directory .. "/" .. stem .. ".g4im"
    assert(metadata.path == expectedPath, "voltorb-flip screen path does not match its binding: " .. leafName)
    return {
      path = expectedPath,
      width = metadata.width,
      height = metadata.height,
      origin = { x = 0, y = 0 },
    }
  end
  local screens = {}
  for _, screen in ipairs(SCREEN_ROLES) do
    local record = screenRecord("voltorb-flip.screen-" .. screen.role, "screen-" .. screen.role)
    assert(record.width == 256 and record.height == 192, "screen " .. screen.role .. " clips to the visible 256x192")
    screens[screen.role] = record
  end
  local function sequenceRecord(leafName, stem)
    local metadata = result(leafName)
    assert(type(metadata.playMode) == "string" and metadata.playMode ~= "", "voltorb-flip play mode is missing")
    assert(
      type(metadata.loopStartFrameIdx) == "number"
        and metadata.loopStartFrameIdx >= 0
        and metadata.loopStartFrameIdx < #metadata.frames,
      "voltorb-flip loop origin is outside the sequence"
    )
    local frames = {}
    for position, frame in ipairs(metadata.frames) do
      local expectedPath = directory .. "/" .. stem .. "-" .. frame.frameId .. ".g4im"
      assert(frame.path == expectedPath, "voltorb-flip frame path does not match its declaration")
      frames[position] = {
        path = frame.path,
        width = frame.width,
        height = frame.height,
        origin = { x = frame.originX, y = frame.originY },
        duration = frame.duration,
      }
    end
    return { frames = frames, playMode = metadata.playMode, loopStartFrameIdx = metadata.loopStartFrameIdx }
  end
  local animations = VoltorbFlipSources.animations
  local main = {}
  for sequenceId = animations.mainFirstSequenceId, animations.mainLastSequenceId do
    main[sequenceId] = sequenceRecord("voltorb-flip.animation-main-" .. sequenceId, "main-" .. sequenceId)
  end
  local cursor = {}
  for _, bank in ipairs(animations.cursorPaletteBanks) do
    local byBank = {}
    for _, sequenceId in ipairs(animations.cursorSequences) do
      byBank[sequenceId] = sequenceRecord(
        "voltorb-flip.animation-cursor-" .. bank .. "-" .. sequenceId,
        "cursor-" .. bank .. "-" .. sequenceId
      )
    end
    cursor[bank] = byBank
  end
  local sub = {}
  sub[animations.subSequenceId] = sequenceRecord("voltorb-flip.animation-sub-0", "sub-0")
  local function tileRecord(leafName, stem)
    local metadata = result(leafName)
    local expectedPath = directory .. "/" .. stem .. ".g4im"
    assert(metadata.path == expectedPath, "voltorb-flip tile path does not match its binding: " .. leafName)
    return { path = expectedPath, width = metadata.width, height = metadata.height, origin = { x = 0, y = 0 } }
  end
  local shared = {
    back = tileRecord("voltorb-flip.card-back", "card-back"),
    edge = tileRecord("voltorb-flip.card-edge", "card-edge"),
    backAngle = tileRecord("voltorb-flip.card-back-angle", "card-back-angle"),
  }
  local faces = {}
  for face = 0, 3 do
    faces[face] = {
      angle = tileRecord("voltorb-flip.card-face-" .. face .. "-angle", "card-face-" .. face .. "-angle"),
      front = tileRecord("voltorb-flip.card-face-" .. face .. "-front", "card-face-" .. face .. "-front"),
    }
  end
  local memo = {}
  for role in pairs(VoltorbFlipSources.tiles.memo) do
    memo[role] = tileRecord("voltorb-flip.memo-" .. role, "memo-" .. role)
  end
  local pointsDigits = {}
  for digit = 0, 9 do
    pointsDigits[digit] = tileRecord("voltorb-flip.points-digit-" .. digit, "hint-points-" .. digit)
  end
  local voltorbDigits = {}
  for digit = 0, 5 do
    voltorbDigits[digit] = tileRecord("voltorb-flip.voltorb-digit-" .. digit, "hint-voltorb-" .. digit)
  end
  local listTiles = {}
  for tileId = VoltorbFlipSources.listMenu.firstTile, VoltorbFlipSources.listMenu.lastTile do
    listTiles[tileId] = tileRecord("voltorb-flip.list-tile-" .. tileId, "list-tile-" .. tileId)
  end
  local coinDigits = {}
  for digit = 0, 9 do
    coinDigits[digit] = tileRecord("voltorb-flip.coin-digit-" .. digit, "coin-digit-" .. digit)
  end
  local messagesById = {}
  for _, entry in ipairs(result("voltorb-flip.messages").entries) do
    messagesById[entry.id] = martTokenize(entry.tokens)
  end
  local messages = {}
  for messageId = VoltorbFlipSources.messages.firstId, VoltorbFlipSources.messages.lastId do
    messages[messageId] = assert(messagesById[messageId], "voltorb-flip message is missing: " .. messageId)
  end
  local palette = {}
  for role in pairs(VoltorbFlipSources.textInk) do
    local ink = VoltorbFlipSources.textInk[role]
    local entries = assert(result("voltorb-flip.palette-" .. role).entries, "voltorb-flip palette entries are missing")
    local expected = { ink.foreground, ink.shadow, ink.background }
    local colors = {}
    for position, entry in ipairs(entries) do
      assert(entry.bank == 0 and entry.index == expected[position], "voltorb-flip palette entries keep order")
      colors[position] = { r = entry.r, g = entry.g, b = entry.b }
    end
    palette[role] = { foreground = colors[1], shadow = colors[2], background = colors[3] }
  end
  local manifest = {
    schema = VoltorbFlipCache.SCHEMA,
    versionId = versionId,
    screens = screens,
    cards = { shared = shared, faces = faces },
    memo = memo,
    list = { tiles = listTiles },
    hint = { pointsDigits = pointsDigits, voltorbDigits = voltorbDigits },
    coinDigits = coinDigits,
    animations = { main = main, cursor = cursor, sub = sub },
    messages = messages,
    palette = palette,
    audio = { sequences = martCopy(VoltorbFlipSources.audio.sequences) },
  }
  local dependencies = {
    { name = "assetContract", sha1 = VoltorbFlipCache.FORMAT .. ":" .. VoltorbFlipCache.SCHEMA },
    { name = "voltorbFlipSources", sha1 = Hashing.hashLua(VoltorbFlipSources) },
  }
  local provenance = {
    cacheFormat = VoltorbFlipCache.FORMAT,
    schema = VoltorbFlipCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(VoltorbFlipSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = VoltorbFlipCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = VoltorbFlipCache.paths(manifest),
  }
end

return {
  families = voltorbFlipFamilies,
  buildVoltorbFlipFinalize = buildVoltorbFlipFinalize,
}
