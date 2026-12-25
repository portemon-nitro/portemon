-- Retail Berry Pots resource conformance: the bespoke art archive
-- a/2/1/6 (both native panes, the common object bank, the shared
-- plant cells/animation, and per-berry character/palette members
-- 76+b / 12+b for zero-based berry ordinal b), the growth archive
-- a/0/6/6 (sixty-four twelve-byte records: multiplier at offset 3,
-- interval hours at offset 4, drain per hour at offset 5), bank 248
-- messages, the shared list-menu tiles in sbox_gra, and the planter
-- sound cues compile into one published manifest whose every role
-- carries the source geometry, palette bank, timing, and pixels.
-- Source selection follows the retail planter application
-- (berry_pots_app.c loads NARC_a_2_1_6 and replaces each pot's
-- character/palette from members berryId+76 / berryId+12) and its
-- growth loader (berry_growth.c reads the three attribute bytes).
-- Every expectation below derives from those source members decoded
-- independently, never from producer output. The compiler does not
-- exist yet at this baseline, so the first missing behavior names
-- itself.

local Assert = require("tests.support.Assert")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local ItemSources = require("romdump.src.config.ItemSources")
local Lz10 = require("romdump.src.digest.Lz10")
local Lz11 = require("romdump.src.digest.Lz11")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local RomSuite = require("tests.rom.support.RomSuite")
local charmap = require("romdump.src.catalog.hgss.charmap")

local T = {}

local AUDIO_SYMBOLS = {
  "SEQ_SE_DP_SELECT",
  "SEQ_SE_DP_DECIDE",
  "SEQ_SE_PL_EFF05",
  "SEQ_SE_GS_KP01",
  "SEQ_SE_GS_MIZU",
  "SEQ_ME_KINOMI",
}

-- Semantic common clips by retail sequence: cell order is encoded
-- in the independently decoded animation, so this table pins only
-- the role, the authored frame durations, and the playback family.
local COMMON_CLIPS = {
  cancel = { sequence = 0, ticks = { 2 }, playback = { once = true, static = true } },
  cancelPressed = { sequence = 1, ticks = { 2, 2, 2, 2 }, playback = { once = true } },
  cursorShort = { sequence = 2, ticks = { 15, 15 }, playback = { loop = true } },
  cursorTall = { sequence = 3, ticks = { 15, 15 }, playback = { loop = true } },
  soil = { sequence = 4, ticks = { 1, 1, 1 }, playback = { once = true, loop = true, static = true } },
  seed = { sequence = 5, ticks = { 1, 1, 1 }, playback = { once = true, loop = true, static = true } },
  sprout = { sequence = 6, ticks = { 30, 30 }, playback = { loop = true } },
  growthEffect = { sequence = 7, ticks = { 10, 10 }, playback = { loop = true } },
  canRest = { sequence = 8, ticks = { 30 }, playback = { once = true, static = true } },
  canPour = { sequence = 9, ticks = { 6, 6, 6 }, playback = { loop = true } },
}

local MESSAGE_ROLES = {
  "close",
  "exit",
  "water",
  "plant",
  "fertilize",
  "take",
  "idle",
  "noBerries",
  "noFertilizer",
  "wateringHelp",
  "softSoil",
  "mulchLaid",
  "planted",
  "sprouted",
  "growing",
  "bloom",
  "hasBerries",
  "mulchScattered",
  "berryPlanted",
  "watered",
  "picked",
  "putAway",
  "bagFull",
}

-- Grouped retail growth tuples by zero-based member range:
-- { first, last, hours, drain per hour, yield multiplier }.
local GROWTH_RANGES = {
  { 0, 4, 3, 15, 1 },
  { 5, 7, 4, 15, 1 },
  { 8, 8, 12, 8, 1 },
  { 9, 9, 8, 7, 1 },
  { 10, 14, 5, 10, 1 },
  { 15, 19, 2, 35, 2 },
  { 20, 25, 8, 8, 1 },
  { 26, 29, 6, 10, 2 },
  { 30, 34, 15, 8, 3 },
  { 35, 51, 18, 6, 1 },
  { 52, 58, 24, 4, 1 },
  { 59, 63, 24, 7, 1 },
}

---@param ordinal integer
---@return table expected growth record
local function expectedGrowth(ordinal)
  for _, range in ipairs(GROWTH_RANGES) do
    if ordinal >= range[1] and ordinal <= range[2] then
      return { intervalMinutes = range[3] * 60, drainPerHour = range[4], yieldMultiplier = range[5] }
    end
  end
  error("berry ordinal outside the authored ranges: " .. ordinal, 0)
end

---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. " [" .. moduleName .. ": " .. tostring(mod) .. "]", 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

local compiled = {}

---@param romFs table
---@param versionId string
---@return table bundle
local function bundleFor(romFs, versionId)
  if compiled[versionId] == nil then
    local Compiler = requireFeature(
      "romdump.src.digest.ui.BerryPotsCompiler",
      "the Berry Pots asset compiler does not exist yet: the retail planter art, growth records, and messages cannot be produced"
    )
    local bundle, err = Compiler.compile(romFs, versionId)
    Assert.notNil(
      bundle,
      versionId .. " compiles the Berry Pots family from the retail archives: " .. tostring(err and err.message or err)
    )
    assert(bundle ~= nil, "compiled bundle asserted above")
    compiled[versionId] = bundle
  end
  return compiled[versionId]
end

---@param archive table
---@param memberId integer
---@return string plain member bytes
local function plainMember(archive, memberId)
  local raw = assert(archive:readMember(memberId), "archive member " .. memberId .. " exists")
  local marker = string.byte(raw, 1)
  if marker == 0x10 then
    return assert(Lz10.decode(raw), "member " .. memberId .. " decompresses")
  end
  if marker == 0x11 then
    return assert(Lz11.decode(raw), "member " .. memberId .. " decompresses")
  end
  return raw
end

---@param archive table
---@param memberId integer
---@param kind string decoder entry name
---@param label string
---@return table decoded record
local function decodeMember(archive, memberId, kind, label)
  local fn = assert(G2dDecoder[kind], "the G2D decoder exposes " .. kind)
  return assert(fn(plainMember(archive, memberId), { label = label }), label .. " decodes")
end

---@param bytes string
---@return integer width, integer height, string rgba pixels
local function rasterPixels(bytes)
  local raster = RasterImageFormat.read(bytes, function()
    return "fixture-hash"
  end)
  if raster.representation == "rgba8" then
    return raster.width, raster.height, raster.indexData
  end
  local palette = assert(raster.paletteData, "indexed raster carries its palette")
  local rgba = {}
  for index = 1, raster.width * raster.height do
    local slot = assert(string.byte(raster.indexData, index), "indexed raster carries every pixel")
    rgba[index] = palette:sub(slot * 4 + 1, slot * 4 + 4)
  end
  return raster.width, raster.height, table.concat(rgba)
end

---@param bundle table
---@param record table visual or frame record
---@param rendered { width: integer, height: integer, pixels: string }
---@param label string
local function assertFragmentPixels(bundle, record, rendered, label)
  local path = record.image or record.path
  Assert.isTrue(type(path) == "string" and path ~= "", label .. " names its compiled image")
  assert(type(path) == "string", label .. " asserted above")
  local width, height, pixels = rasterPixels(assert(bundle.assets[path], label .. " pixels resolve in the bundle"))
  Assert.equal(width, rendered.width, label .. " raster width")
  Assert.equal(height, rendered.height, label .. " raster height")
  Assert.equal(pixels, rendered.pixels, label .. " pixels match the independently rasterized source")
end

---@param bundle table
---@param clip table compiled clip record
---@param sourceSequence table decoded NANR sequence
---@param ticks integer[] authored durations
---@param playbackAllowed table<string, boolean>
---@param charData table
---@param paletteData table
---@param cellData table
---@param label string
local function assertClip(bundle, clip, sourceSequence, ticks, playbackAllowed, charData, paletteData, cellData, label)
  Assert.isTrue(type(clip) == "table", label .. " resolves")
  assert(type(clip) == "table", label .. " asserted above")
  Assert.isTrue(
    playbackAllowed[tostring(clip.playback)] == true,
    label .. " playback is " .. tostring(clip.playback)
  )
  Assert.equal(clip.loopFrom, 1, label .. " loops from the first frame")
  local frames = assert(clip.frames, label .. " carries frames")
  Assert.equal(#frames, #ticks, label .. " frame count")
  Assert.equal(#sourceSequence.frames, #ticks, label .. " source sequence frame count")
  local totalTicks = 0
  for index, frame in ipairs(frames) do
    totalTicks = totalTicks + ticks[index]
    Assert.equal(frame.ticks, ticks[index], label .. " frame " .. (index - 1) .. " duration")
    Assert.equal(
      sourceSequence.frames[index].duration,
      ticks[index],
      label .. " source frame " .. (index - 1) .. " duration"
    )
    Assert.isTrue(
      type(frame.width) == "number" and frame.width > 0 and type(frame.height) == "number" and frame.height > 0,
      label .. " frame " .. (index - 1) .. " dimensions"
    )
    Assert.isTrue(
      type(frame.offsetX) == "number" and type(frame.offsetY) == "number",
      label .. " frame " .. (index - 1) .. " carries its signed origin"
    )
    local rendered = G2dRasterizer.renderAnimationFrame(
      charData,
      paletteData,
      cellData,
      sourceSequence,
      index,
      { role = label },
      nil,
      0
    )
    assertFragmentPixels(bundle, frame, rendered, label .. " frame " .. (index - 1))
  end
  Assert.equal(clip.totalTicks, totalTicks, label .. " total duration")
end

-- Compilation requires the job version explicitly, like its sibling
-- report compiler: dropping it must fail at the seam instead of
-- silently falling back to the reader version.
function T.compilation_requires_the_job_version(romFs)
  local Compiler = requireFeature(
    "romdump.src.digest.ui.BerryPotsCompiler",
    "the Berry Pots asset compiler does not exist yet: the retail planter art, growth records, and messages cannot be produced"
  )
  local err = Assert.throws(function()
    Compiler.compile(romFs)
  end)
  Assert.isTrue(
    tostring(err):find("version", 1, true) ~= nil,
    "a versionless compile fails naming the missing version: " .. tostring(err)
  )
end

-- The growth archive is the independent oracle: sixty-four
-- twelve-byte members read straight from a/0/6/6, joined to the
-- semantic berry keys (native item 149+b) the item catalog owns.
function T.growth_records_match_the_source_members_and_grouped_tuples(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  local manifest = bundle.manifest
  Assert.equal(manifest.schema, "g4-berry-pots-v1", versionId .. " manifest carries the family schema")
  Assert.equal(manifest.versionId, versionId, versionId .. " manifest identifies its resolved version")

  local archive = assert(romFs:openNarc("NARC_a_0_6_6"), versionId .. " growth archive opens")
  Assert.equal(archive:memberCount(), 64, versionId .. " growth archive carries exactly sixty-four members")
  local growth = assert(manifest.growth, versionId .. " manifest carries its growth map")
  local count = 0
  for _ in pairs(growth) do
    count = count + 1
  end
  Assert.equal(count, 64, versionId .. " growth map carries exactly sixty-four keys")
  for ordinal = 0, 63 do
    local member = plainMember(archive, ordinal)
    Assert.equal(#member, 12, versionId .. " growth member " .. ordinal .. " is twelve bytes")
    local fromSource = {
      intervalMinutes = string.byte(member, 5) * 60,
      drainPerHour = string.byte(member, 6),
      yieldMultiplier = string.byte(member, 4),
    }
    local key = assert(ItemSources.itemKeys[149 + ordinal], "berry ordinal " .. ordinal .. " resolves a key")
    Assert.deepEqual(growth[key], fromSource, versionId .. " " .. key .. " growth matches its raw source member")
    Assert.deepEqual(growth[key], expectedGrowth(ordinal), versionId .. " " .. key .. " growth matches its tuple group")
  end
  Assert.deepEqual(
    growth.CHERI_BERRY,
    { intervalMinutes = 180, drainPerHour = 15, yieldMultiplier = 1 },
    versionId .. " the first berry keeps its identity"
  )
  Assert.deepEqual(
    growth.ROWAP_BERRY,
    { intervalMinutes = 1440, drainPerHour = 7, yieldMultiplier = 1 },
    versionId .. " the last berry keeps its identity"
  )
end

-- Both panes, the ten common clips, representative plant clips for
-- the first/middle/last berries, every berry's plant membership,
-- the bank-248 messages, the list tiles, and the window inks all
-- witness against independently decoded source records.
function T.compiled_art_matches_the_source_rasters_clips_text_and_inks(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  local manifest = bundle.manifest

  local entry = assert(romFs:resolvedNarc("NARC_a_2_1_6"), versionId .. " planter archive resolves in the catalog")
  Assert.equal(entry.path, "a/2/1/6", versionId .. " planter archive keeps its catalog source path")
  local archive = assert(romFs:openNarc("NARC_a_2_1_6"), versionId .. " planter archive opens")
  Assert.equal(archive:memberCount(), 140, versionId .. " planter archive carries exactly 140 members")

  local backgrounds = assert(manifest.backgrounds, versionId .. " manifest carries its backgrounds")
  local paneMembers = {
    top = { palette = 0, character = 1, screen = 2 },
    bottom = { palette = 3, character = 4, screen = 5 },
  }
  for _, role in ipairs({ "top", "bottom" }) do
    local record = assert(backgrounds[role], versionId .. " background " .. role .. " resolves")
    Assert.equal(record.width, 256, versionId .. " " .. role .. " background width")
    Assert.equal(record.height, 192, versionId .. " " .. role .. " background height")
    Assert.equal(record.offsetX, 0, versionId .. " " .. role .. " background origin x")
    Assert.equal(record.offsetY, 0, versionId .. " " .. role .. " background origin y")
    local members = paneMembers[role]
    local rendered = G2dRasterizer.renderScreen(
      decodeMember(archive, members.character, "decodeChar", versionId .. " " .. role .. " witness char"),
      { colors = decodeMember(archive, members.palette, "decodePalette", versionId .. " " .. role .. " witness palette").colors },
      decodeMember(archive, members.screen, "decodeScreen", versionId .. " " .. role .. " witness screen"),
      { role = role .. " witness" },
      { transparentZero = true, backdrop = true }
    )
    local path = assert(record.image, versionId .. " " .. role .. " background names its image")
    local width, height, pixels =
      rasterPixels(assert(bundle.assets[path], versionId .. " " .. role .. " background pixels resolve"))
    Assert.equal(width, 256, versionId .. " " .. role .. " raster width")
    Assert.equal(height, 192, versionId .. " " .. role .. " raster clips to the visible height")
    local visible = rendered.pixels:sub(1, width * height * 4)
    for offset = 1, #visible, 4 do
      if string.byte(visible, offset + 3) == 255 then
        Assert.equal(
          pixels:sub(offset, offset + 3),
          visible:sub(offset, offset + 3),
          versionId .. " " .. role .. " opaque pixel at byte " .. offset .. " keeps its source color"
        )
      end
    end
  end

  local commonChar = decodeMember(archive, 7, "decodeChar", versionId .. " witness common char")
  local commonPal = decodeMember(archive, 6, "decodePalette", versionId .. " witness common palette")
  local commonCells = decodeMember(archive, 8, "decodeCell", versionId .. " witness common cells")
  local commonAnim = decodeMember(archive, 9, "decodeAnimation", versionId .. " witness common animation")
  Assert.equal(#commonCells.cells, 23, versionId .. " common cell bank carries twenty-three cells")
  Assert.equal(#commonAnim.anims, 10, versionId .. " common animation bank carries ten sequences")
  local common = assert(manifest.common, versionId .. " manifest carries its common clips")
  local commonCount = 0
  for _ in pairs(common) do
    commonCount = commonCount + 1
  end
  Assert.equal(commonCount, 10, versionId .. " exactly ten common clips are published")
  for role, spec in pairs(COMMON_CLIPS) do
    assertClip(
      bundle,
      common[role],
      commonAnim.anims[spec.sequence + 1],
      spec.ticks,
      spec.playback,
      commonChar,
      { colors = commonPal.colors },
      commonCells,
      versionId .. " common clip " .. role
    )
  end

  local plantCells = decodeMember(archive, 10, "decodeCell", versionId .. " witness plant cells")
  local plantAnim = decodeMember(archive, 11, "decodeAnimation", versionId .. " witness plant animation")
  Assert.equal(#plantCells.cells, 6, versionId .. " plant cell bank carries six shared cells")
  Assert.equal(#plantAnim.anims, 3, versionId .. " plant animation bank carries three sequences")
  local plantStages = {
    growing = { sequence = 0 },
    bloom = { sequence = 1 },
    ripe = { sequence = 2 },
  }
  local plants = assert(manifest.plants, versionId .. " manifest carries its plant clips")
  local plantCount = 0
  for _ in pairs(plants) do
    plantCount = plantCount + 1
  end
  Assert.equal(plantCount, 64, versionId .. " plant clips cover exactly sixty-four berries")
  local ripeBytes = {}
  for ordinal = 0, 63 do
    local key = assert(ItemSources.itemKeys[149 + ordinal])
    local entryForKey = assert(plants[key], versionId .. " " .. key .. " publishes plant clips")
    for stage, spec in pairs(plantStages) do
      local clip = assert(entryForKey[stage], versionId .. " " .. key .. " publishes its " .. stage .. " clip")
      Assert.equal(#clip.frames, 2, versionId .. " " .. key .. " " .. stage .. " frame count")
      for index, frame in ipairs(clip.frames) do
        Assert.equal(frame.ticks, 30, versionId .. " " .. key .. " " .. stage .. " frame " .. (index - 1) .. " ticks")
        Assert.notNil(
          bundle.assets[assert(frame.image)],
          versionId .. " " .. key .. " " .. stage .. " frame " .. (index - 1) .. " resolves"
        )
      end
      Assert.equal(clip.totalTicks, 60, versionId .. " " .. key .. " " .. stage .. " total ticks")
    end
    local ripePath = assert(entryForKey.ripe.frames[1].image)
    local bytes = assert(bundle.assets[ripePath])
    Assert.isNil(ripeBytes[bytes], versionId .. " " .. key .. " ripe art is distinct from every earlier berry")
    ripeBytes[bytes] = key
  end
  -- Every berry's pixels are witnessed, not a sample: a char/palette
  -- member transposition for any ordinal must fail here.
  for ordinal = 0, 63 do
    local key = assert(ItemSources.itemKeys[149 + ordinal])
    local charData = decodeMember(archive, 76 + ordinal, "decodeChar", versionId .. " witness plant char " .. ordinal)
    local palData = decodeMember(archive, 12 + ordinal, "decodePalette", versionId .. " witness plant palette " .. ordinal)
    for stage, spec in pairs(plantStages) do
      assertClip(
        bundle,
        plants[key][stage],
        plantAnim.anims[spec.sequence + 1],
        { 30, 30 },
        { loop = true },
        charData,
        { colors = palData.colors },
        plantCells,
        versionId .. " " .. key .. " " .. stage
      )
    end
  end

  local messagesArchive = assert(romFs:openNarc("messages"), versionId .. " message archive opens")
  local bank = assert(
    FieldMessageBank.decode(plainMember(messagesArchive, 248), { label = "bank 248" }),
    versionId .. " message bank 248 decodes"
  )
  Assert.isTrue(#bank.messages >= 23, versionId .. " bank 248 carries the full planter message set")
  local messages = assert(manifest.messages, versionId .. " manifest carries its messages")
  local messageCount = 0
  for _ in pairs(messages) do
    messageCount = messageCount + 1
  end
  Assert.equal(messageCount, 23, versionId .. " exactly twenty-three message roles are published")
  for index, role in ipairs(MESSAGE_ROLES) do
    local expected, tokenErr =
      FieldMessageTokenizer.tokenize(bank.messages[index].raw, charmap, {})
    Assert.notNil(expected, versionId .. " bank 248 message " .. (index - 1) .. " tokenizes: " .. tostring(tokenErr))
    assert(expected ~= nil, "tokenized bank message asserted above")
    local actual = assert(messages[role], versionId .. " message role " .. role .. " resolves")
    if type(actual) == "table" and type(actual.tokens) == "table" then
      actual = actual.tokens
    end
    Assert.deepEqual(actual, expected, versionId .. " message " .. role .. " matches bank 248 index " .. (index - 1))
  end

  local listArchive = assert(romFs:openNarc("sbox_gra"), versionId .. " list archive opens")
  local listChar = decodeMember(listArchive, 1, "decodeChar", versionId .. " witness list char")
  local listPal = decodeMember(listArchive, 0, "decodePalette", versionId .. " witness list palette")
  local listMenu = assert(manifest.listMenu, versionId .. " manifest carries its list menu")
  local tiles = assert(listMenu.tiles, versionId .. " list menu carries its tiles")
  local tileCount = 0
  for _ in pairs(tiles) do
    tileCount = tileCount + 1
  end
  Assert.equal(tileCount, 27, versionId .. " list menu carries exactly twenty-seven source tiles")
  local zeroBased = tiles[0] ~= nil
  local function tileAt(tileId)
    return zeroBased and tiles[tileId] or tiles[tileId + 1]
  end
  -- Every source tile is witnessed in order, including the
  -- separator-below-selected group and the last corner tile.
  for tileId = 0, 26 do
    assertFragmentPixels(
      bundle,
      assert(tileAt(tileId), versionId .. " list tile " .. tileId .. " resolves"),
      G2dRasterizer.renderTileGrid(listChar, { colors = listPal.colors }, tileId, 1, 1, 0, { role = "list witness" }),
      versionId .. " list tile " .. tileId
    )
  end

  local function colorOf(palette, index)
    local color = assert(palette.colors[index + 1], "palette entry " .. index .. " decodes")
    return { r = color.r, g = color.g, b = color.b }
  end
  local function triple(palette, foreground, shadow, background)
    return {
      foreground = colorOf(palette, foreground),
      shadow = colorOf(palette, shadow),
      background = colorOf(palette, background),
    }
  end
  local fontArchive = assert(romFs:openNarc("NARC_graphic_font"), versionId .. " font archive opens")
  local fontPal = decodeMember(fontArchive, 8, "decodePalette", versionId .. " witness font palette")
  local lowerPal = decodeMember(archive, 3, "decodePalette", versionId .. " witness lower palette")
  local function bankTriple(palette, bank, foreground, shadow, background)
    local function bankColor(index)
      local color = assert(palette.colors[bank * 16 + index + 1], "palette bank entry decodes")
      return { r = color.r, g = color.g, b = color.b }
    end
    return {
      foreground = bankColor(foreground),
      shadow = bankColor(shadow),
      background = bankColor(background),
    }
  end
  local textColors = assert(manifest.textColors, versionId .. " manifest carries its text colors")
  Assert.deepEqual(
    textColors.status,
    triple(fontPal, 1, 2, 15),
    versionId .. " status ink is the font palette (1,2,15)"
  )
  Assert.deepEqual(
    textColors.close,
    bankTriple(lowerPal, 9, 1, 2, 0),
    versionId .. " close ink is lower palette bank 9 (1,2,0)"
  )
  Assert.deepEqual(
    textColors.listNormal,
    triple(listPal, 1, 2, 3),
    versionId .. " list ink is the sbox palette (1,2,3)"
  )
  Assert.deepEqual(
    textColors.listSelected,
    triple(listPal, 4, 5, 6),
    versionId .. " selected list ink is the sbox palette (4,5,6)"
  )
end

-- Every planter cue resolves through the adopted audio index to a
-- planned bank, and the job dependency graph carries exactly those
-- banks beside the shared families: no scene identity resolves as a
-- sequence and no unrelated bank joins.
function T.audio_cues_resolve_to_exact_job_dependencies(romFs, versionId)
  local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
  local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
  -- Compiling first keeps this scenario red for the missing family
  -- rather than for an unregistered job kind.
  local _ = bundleFor(romFs, versionId)
  local plan = assert(
    AudioCompiler.plan(romFs),
    versionId .. " audio catalog plan resolves from the source sound archive"
  )
  local plannedBanks = {}
  for _, bankPlan in ipairs(plan.bankPlans) do
    plannedBanks[bankPlan.bankId] = true
  end
  local requiredBanks = {}
  for _, symbol in ipairs(AUDIO_SYMBOLS) do
    local sequenceId = plan.index.sequenceBySymbol[symbol]
    Assert.notNil(sequenceId, versionId .. " audio index resolves planter cue " .. symbol)
    assert(sequenceId ~= nil, "sequence resolution asserted above")
    local sequence = assert(plan.index.sequences[sequenceId], versionId .. " audio index carries " .. symbol)
    Assert.isTrue(type(sequence.bankId) == "number", versionId .. " cue " .. symbol .. " names its bank")
    requiredBanks[sequence.bankId] = true
    Assert.isTrue(
      plannedBanks[sequence.bankId] == true,
      versionId .. " planned bank closure covers the bank behind " .. symbol
    )
  end
  local dependencies, complete =
    ArtifactJobs.dependencies("berry-pots", "global", { audioPlan = plan })
  Assert.isTrue(complete, versionId .. " Berry Pots dependencies are complete against the adopted audio index")
  local seen = {}
  for _, job in ipairs(assert(dependencies, "Berry Pots dependencies asserted above")) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isNil(seen[jobKey], versionId .. " Berry Pots dependencies carry no duplicate: " .. jobKey)
    seen[jobKey] = true
  end
  for _, expected in ipairs({
    "field-ui:global",
    "field-font:global",
    "items:global",
    "bag:global",
    "audio-catalog:global",
  }) do
    Assert.isTrue(seen[expected] == true, versionId .. " Berry Pots dependencies carry " .. expected)
  end
  Assert.isNil(seen["audio-summary:global"], versionId .. " Berry Pots dependencies never enroll the audio summary")
  local requiredCount = 0
  for bankId in pairs(requiredBanks) do
    requiredCount = requiredCount + 1
    Assert.isTrue(
      seen["audio-bank:" .. tostring(bankId)] == true,
      versionId .. " Berry Pots dependencies carry the resolved bank " .. tostring(bankId)
    )
  end
  local dependencyCount = 0
  for _ in pairs(seen) do
    dependencyCount = dependencyCount + 1
  end
  Assert.equal(
    dependencyCount,
    requiredCount + 5,
    versionId .. " Berry Pots dependencies carry no bank beyond the resolved planter cue banks"
  )
end

return RomSuite.fromFacts(T)
