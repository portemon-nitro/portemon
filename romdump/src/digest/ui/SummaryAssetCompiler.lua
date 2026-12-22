-- Compiles the generated summary presentation class: canonical group
-- background variants, semantic windows, background/stamp/ribbon/egg
-- visuals, dynamic-chrome animation frames with cursor/star/leaf/ribbon
-- geometry, nested-state transition tracks, lowered text, palette roles,
-- picture timelines, ribbon definitions, performance tables, dex mapping,
-- and memo records. Source member selection and geometry live in
-- romdump/src/config/SummarySources.lua; this module owns the decode,
-- rasterization, and the normalized bundle. 2D mechanics reuse
-- G2dDecoder/G2dRasterizer/RasterEncoder; front-picture pixels resolve
-- through the existing mon presentation helper and are never repacked
-- here; species portraits stay in the mon class and are referenced, never
-- copied. The runtime consumes only the manifest and the generated
-- files, never this module. Pure module: no love dependency.
-- Source basis: the retail ROM
-- (see SummarySources for the per-table provenance).

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local HgssArchives = require("romdump.src.config.HgssArchives")
local ItemSources = require("romdump.src.config.ItemSources")
local SummaryAssetSchema = require("libs.assets.src.SummaryAssetSchema")
local SummaryCache = require("libs.assets.src.SummaryCache")
local SummarySources = require("romdump.src.config.SummarySources")
local SummaryPictureCompiler = require("romdump.src.digest.ui.SummaryPictureCompiler")
local Lz10 = require("romdump.src.digest.Lz10")
local MonSources = require("romdump.src.config.MonSources")
local MonPresentationCompiler = require("romdump.src.digest.mons.MonPresentationCompiler")
local UiMessageBank = require("romdump.src.digest.ui.UiMessageBank")
local UiAssetHelpers = require("romdump.src.digest.ui.UiAssetHelpers")
local charmap = require("romdump.src.catalog.hgss.charmap")

---@class SummaryAssetCompiler
local SummaryAssetCompiler = {}

-- Named ownership of the compiler protocol error code; tests assert the
-- constant, never the raw string.
SummaryAssetCompiler.ERROR = {
  SOURCE_INVALID = "SUMMARY_SOURCE_INVALID",
}

---@noreturn
local function sourceError(message, context)
  error(Errors.new(SummaryAssetCompiler.ERROR.SOURCE_INVALID, "summary " .. message, context or {}), 0)
end

local function openArchive(romFs, symbol, role)
  local archive, err = romFs:openNarc(symbol)
  if not archive then
    sourceError("the " .. role .. " archive does not open: " .. Errors.format(err), {})
  end
  assert(archive ~= nil, "unopenable archives fail above")
  return archive
end

local function readMember(archive, memberId, role, dependencies, archiveLabel)
  local member, err = archive:readMember(memberId)
  if not member then
    sourceError("member " .. memberId .. " is unreadable: " .. Errors.format(err), { role = role, memberId = memberId })
  end
  assert(member ~= nil, "unreadable members fail above")
  dependencies[#dependencies + 1] =
    { name = (archiveLabel or "summary") .. ":member:" .. memberId, role = role, sha1 = Hashing.sha1hex(member) }
  return member
end

local function decode(kind, bytes, role)
  return UiAssetHelpers.decode(kind, bytes, role, "summary", sourceError)
end

local function paletteSlice(colors, bank, role)
  if bank < 0 or (bank + 1) * 16 > #colors then
    sourceError(role .. " palette bank is unavailable", { bank = bank, available = #colors })
  end
  local slice = {}
  for index = 1, 16 do
    slice[index] = colors[bank * 16 + index]
  end
  return slice
end

local function writeRaster(rendered, path, assets)
  assets[path] = RasterEncoder.encode(rendered.width, rendered.height, rendered.pixels)
  return { image = path, width = rendered.width, height = rendered.height }
end

-- Reads one little-endian word of the resdat resource-table/header
-- layout. Offsets are zero-based; a read past the member fails as
-- truncated source instead of wrapping around the dump.
local function u32le(bytes, offset, role)
  if offset + 4 > #bytes then
    sourceError(role .. " resource data is truncated", { sourceOffset = offset })
  end
  return string.byte(bytes, offset + 1)
    + string.byte(bytes, offset + 2) * 256
    + string.byte(bytes, offset + 3) * 65536
    + string.byte(bytes, offset + 4) * 16777216
end

-- Parses one resdat resource table into records keyed by object id.
-- Every record binds its source archive, its member there, and its
-- object id; the table ends at the native terminator. A duplicate
-- object id or a missing terminator is malformed source.
local function parseResourceTable(bytes, role)
  local records, offset = {}, 4
  while true do
    local narcId = u32le(bytes, offset, role)
    if narcId == 0xFFFFFFFE then
      return records
    end
    local fileId = u32le(bytes, offset + 4, role)
    local objectId = u32le(bytes, offset + 12, role)
    if records[objectId] ~= nil then
      sourceError(role .. " resource table contains a duplicate resource id", { objectId = objectId })
    end
    records[objectId] = { narcId = narcId, fileId = fileId }
    offset = offset + 24
  end
end

-- Resolves one header-85 resource set through the four resource tables
-- into source archive members. The header carries four object ids per
-- 32-byte set entry (character, palette, cell, animation); each table
-- maps its object id to the archive and member holding the resource.
-- A missing table entry is malformed source naming the semantic role.
local function resolveChromeSet(headerBytes, resourceSet, tables, role)
  local headerOffset = resourceSet * 32
  if headerOffset + 32 > #headerBytes then
    sourceError(role .. " selects a resource set outside its header", { resourceSet = resourceSet })
  end
  local kinds = { "char", "palette", "cell", "animation" }
  local resolved = {}
  for position, kind in ipairs(kinds) do
    local objectId = u32le(headerBytes, headerOffset + (position - 1) * 4, role .. " resource header")
    local record = tables[kind][objectId]
    if record == nil then
      sourceError(role .. " " .. kind .. " resource is missing its table entry", {
        resourceSet = resourceSet,
        objectId = objectId,
      })
    end
    assert(record ~= nil, "missing resource entries fail above")
    resolved[kind] = record
  end
  return resolved
end

-- Reads and decodes one resolved resource from its source archive.
-- Members arrive through the archive owning the table's source
-- archive; anything outside the summary and shared archives is
-- unsupported source for this screen.
local function decodeChromeResource(archives, record, kind, role, dependencies)
  local source = archives[record.narcId]
  if source == nil then
    sourceError(role .. " " .. kind .. " resource lives outside the supported source archives", {
      narcId = record.narcId,
      fileId = record.fileId,
    })
  end
  assert(source ~= nil, "unsupported source archives fail above")
  local bytes = readMember(source.handle, record.fileId, role .. "-" .. kind, dependencies, source.label)
  if kind == "char" then
    return decode("decodeChar", bytes, role .. "-" .. kind)
  elseif kind == "palette" then
    return decode("decodePalette", bytes, role .. "-" .. kind)
  elseif kind == "cell" then
    return decode("decodeCell", bytes, role .. "-" .. kind)
  else
    return decode("decodeAnimation", bytes, role .. "-" .. kind)
  end
end

local function renderChromeFrame(charData, paletteColors, cellData, sequence, frameIndex, role)
  local ok, rendered = pcall(
    G2dRasterizer.renderAnimationFrame,
    charData,
    { colors = paletteColors },
    cellData,
    sequence,
    frameIndex,
    { role = role, frame = frameIndex - 1 },
    0
  )
  if not ok then
    if Errors.is(rendered) then
      ---@cast rendered Errors.Error
      sourceError(role .. " does not rasterize: " .. rendered.message, { role = role, cause = rendered.code })
    end
    error(rendered, 0)
  end
  assert(type(rendered) == "table", "sprite rasterization returns an image")
  return rendered
end

local CHROME_PLAYBACKS = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

local function kebabName(name)
  return name:gsub("%u", "-%0"):lower()
end

-- Realizes every frame of one source animation sequence, retaining
-- source timing, rasterizer offsets, loop origin, and playback. A
-- single-frame sequence publishes static playback; every frame keeps
-- its source duration and offset. Frames become named family visuals;
-- the descriptor references those names only.
local function compileChromeSequence(charData, paletteColors, cellData, animation, sequenceNo, role, assets, visuals)
  local sequence = animation.anims[sequenceNo + 1]
  if sequence == nil then
    sourceError(role .. " selects a missing animation sequence", { sequence = sequenceNo })
  end
  assert(sequence ~= nil, "missing animation sequences fail above")
  local playback = CHROME_PLAYBACKS[sequence.playMode]
  if playback == nil then
    sourceError(role .. " carries an unsupported play mode", { sequence = sequenceNo, playMode = sequence.playMode })
  end
  if #sequence.frames == 1 then
    playback = "static"
  end
  if
    sequence.loopStartFrameIdx == nil
    or sequence.loopStartFrameIdx < 0
    or sequence.loopStartFrameIdx >= #sequence.frames
  then
    sourceError(role .. " carries a loop origin outside its sequence", {
      sequence = sequenceNo,
      loopStartFrameIdx = sequence.loopStartFrameIdx,
    })
  end
  local frames = {}
  for frameIndex, frame in ipairs(sequence.frames) do
    if type(frame.duration) ~= "number" or frame.duration <= 0 or frame.duration % 1 ~= 0 then
      sourceError(role .. " carries non-integral frame timing", { sequence = sequenceNo, frame = frameIndex - 1 })
    end
    local rendered = renderChromeFrame(charData, paletteColors, cellData, sequence, frameIndex, role)
    local visualName = kebabName(role) .. "-" .. (frameIndex - 1)
    if visuals[visualName] ~= nil then
      sourceError(role .. " reuses a frame visual name", { visual = visualName })
    end
    assets[SummaryCache.assetDir() .. "/" .. visualName .. ".g4im"] =
      RasterEncoder.encode(rendered.width, rendered.height, rendered.pixels)
    local visual = {
      image = SummaryCache.assetDir() .. "/" .. visualName .. ".g4im",
      width = rendered.width,
      height = rendered.height,
    }
    if rendered.offset.x ~= 0 or rendered.offset.y ~= 0 then
      visual.offset = { x = rendered.offset.x, y = rendered.offset.y }
    end
    visuals[visualName] = visual
    frames[frameIndex] = { visual = visualName, durationTicks = frame.duration }
  end
  return { frames = frames, loopFrom = sequence.loopStartFrameIdx + 1, playback = playback }
end

-- Resolves one semantic animation selection into its zero-based source
-- sequence and palette bank. A bare number keeps the role-wide palette
-- bank; a record names both explicitly and may omit the bank to keep
-- the role default. Anything else is malformed producer input.
---@param inventory table<string, unknown>
---@param key string
---@param name string
---@param selection unknown
---@return integer, integer
local function resolveAnimationSelection(inventory, key, name, selection)
  local sequence, bank = nil, nil
  if type(selection) == "number" then
    sequence = selection
    bank = inventory.paletteBank
  elseif type(selection) == "table" then
    local record = selection --[[@as table<string, unknown>]]
    sequence = record.sequence
    bank = record.paletteBank
    if bank == nil then
      bank = inventory.paletteBank
    end
  else
    sourceError("the chrome inventory carries no sequence selection", { role = key, animation = name })
  end
  if type(sequence) ~= "number" or sequence % 1 ~= 0 or sequence < 0 then
    sourceError("the chrome inventory carries an invalid sequence selection", { role = key, animation = name })
  end
  assert(sequence ~= nil, "invalid sequence selections fail above")
  if type(bank) ~= "number" or bank % 1 ~= 0 or bank < 0 then
    sourceError("the chrome inventory carries an invalid palette selection", { role = key, animation = name })
  end
  assert(bank ~= nil, "invalid palette selections fail above")
  return sequence, bank
end

-- Compiles the required dynamic-chrome roles from the resdat header
-- and resource tables: resolves each role's resource set, decodes
-- its character/palette/cell/animation resources, rasterizes each
-- semantic animation with its own selected sequence and palette bank,
-- and lowers the pinned geometry with animation
-- references only. No source archive, member, or sequence identity
-- reaches the published roles.
local function compileChrome(resdatArchive, archives, dependencies, assets, visuals)
  local selection = SummarySources.resdat
  local headerBytes = readMember(resdatArchive, selection.header, "chrome-header", dependencies, "resdat")
  local tables = {}
  for _, kind in ipairs({ "char", "palette", "cell", "animation" }) do
    local memberId = selection[kind .. "Table"]
    if type(memberId) ~= "number" then
      sourceError("the chrome inventory names no " .. kind .. " table", {})
    end
    tables[kind] = parseResourceTable(
      readMember(resdatArchive, memberId, "chrome-" .. kind .. "-table", dependencies, "resdat"),
      "chrome-" .. kind
    )
  end
  local animations = {}
  local function compileRole(key, role)
    local inventory = SummarySources.chromeResources[key]
    if type(inventory) ~= "table" then
      sourceError("the chrome inventory carries no role", { role = key })
    end
    if type(inventory.resourceSet) ~= "number" then
      sourceError("the chrome inventory carries no resource selection", { role = key })
    end
    if inventory.paletteBank ~= nil and type(inventory.paletteBank) ~= "number" then
      sourceError("the chrome inventory carries no resource selection", { role = key })
    end
    if type(inventory.sequences) ~= "table" or next(inventory.sequences) == nil then
      sourceError("the chrome inventory carries no sequence selection", { role = key })
    end
    local resolved = resolveChromeSet(headerBytes, inventory.resourceSet, tables, role)
    local charData = decodeChromeResource(archives, resolved.char, "char", role, dependencies)
    local paletteData = decodeChromeResource(archives, resolved.palette, "palette", role, dependencies)
    local cellData = decodeChromeResource(archives, resolved.cell, "cell", role, dependencies)
    local animation = decodeChromeResource(archives, resolved.animation, "animation", role, dependencies)
    local names = {}
    for name in pairs(inventory.sequences) do
      names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
      if animations[name] ~= nil then
        sourceError("the chrome inventory carries a duplicate animation", { animation = name })
      end
      local sequence, bank = resolveAnimationSelection(inventory, key, name, inventory.sequences[name])
      local paletteColors = paletteSlice(paletteData.colors, bank, name .. " palette")
      animations[name] =
        compileChromeSequence(charData, paletteColors, cellData, animation, sequence, name, assets, visuals)
    end
  end
  compileRole("primaryCursor", "primary cursor")
  compileRole("performance", "performance")
  compileRole("leaves", "leaves")
  compileRole("ribbonControls", "ribbon controls")
  compileRole("statusIcons", "status icons")
  compileRole("pokerusInfected", "pokerus")
  compileRole("shinyCured", "shiny markers")
  local function anchor(point, what)
    if type(point) ~= "table" or type(point.x) ~= "number" or type(point.y) ~= "number" then
      sourceError("the chrome inventory carries a malformed anchor", { role = what })
    end
    return { x = point.x, y = point.y }
  end
  local geometry = SummarySources.chromeGeometry
  local primaryAnchors = {}
  for _, point in ipairs(assert(geometry.primaryCursor, "the chrome inventory carries primary anchors").anchors) do
    primaryAnchors[#primaryAnchors + 1] = anchor(point, "primary cursor")
  end
  local iconAnchors = {}
  for _, point in ipairs(assert(geometry.primaryCursor.iconAnchors, "the chrome inventory carries icon anchors")) do
    iconAnchors[#iconAnchors + 1] = anchor(point, "member icons")
  end
  local move = assert(geometry.moveDetail, "the chrome inventory carries move geometry")
  local leafAnchors = {}
  for _, point in ipairs(assert(geometry.leaves, "the chrome inventory carries leaf anchors").anchors) do
    leafAnchors[#leafAnchors + 1] = anchor(point, "leaves")
  end
  local performanceRows = {}
  for _, row in ipairs(assert(geometry.performance, "the chrome inventory carries performance rows").rows) do
    local stars = {}
    for _, x in ipairs(assert(geometry.performance, "the chrome inventory carries star columns").starXs) do
      stars[#stars + 1] = { x = x, y = row.y }
    end
    performanceRows[#performanceRows + 1] = {
      stat = row.stat,
      stars = stars,
      modifier = { x = geometry.performance.modifierX, y = row.modifierY },
      starBase = "starBase",
      starAbove = "starAbove",
      starBelow = "starBelow",
      starEmpty = "starEmpty",
      modifierPositive = "modifierPositive",
      modifierNegative = "modifierNegative",
    }
  end
  local ribbonGeometry = assert(geometry.ribbons, "the chrome inventory carries ribbon geometry")
  return {
    animations = animations,
    primaryCursor = {
      anchors = primaryAnchors,
      iconAnchors = iconAnchors,
      rootFocus = "rootFocus",
      moveRowFocus = "moveRowFocus",
      restrictedCancel = "restrictedCancel",
    },
    secondaryMoveCursor = {
      x = move.x,
      rowBaseY = move.rowBaseY,
      rowStep = move.rowStep,
      cancelY = move.cancelY,
      restrictedCancelY = move.restrictedCancelY,
      cancelAnchor = anchor(move.cancelAnchor, "secondary move cursor"),
      restrictedSpecialAnchor = anchor(move.restrictedSpecialAnchor, "secondary move cursor"),
    },
    performance = { rows = performanceRows },
    status = {
      anchor = anchor(geometry.status.anchor, "status"),
      animations = {
        paralysis = "paralysis",
        freeze = "freeze",
        sleep = "sleep",
        poison = "poison",
        burn = "burn",
        faint = "faint",
      },
    },
    pokerus = { anchor = anchor(geometry.pokerus.anchor, "pokerus"), animation = "pokerusInfected" },
    shiny = { anchor = anchor(geometry.shiny.anchor, "shiny"), animation = "shiny" },
    pokerusCured = {
      anchor = anchor(geometry.pokerusCured.anchor, "pokerus cured"),
      animation = "pokerusCured",
    },
    leaves = {
      anchors = leafAnchors,
      crownAnchor = anchor(geometry.leaves.crownAnchor, "leaves"),
      leaf = "leaf",
      crown = "crown",
    },
    ribbons = {
      origin = anchor(ribbonGeometry.origin, "ribbons"),
      columns = ribbonGeometry.columns,
      columnStep = ribbonGeometry.columnStep,
      rowStep = ribbonGeometry.rowStep,
      cursor = "ribbonCursor",
      pagePrev = {
        anchor = anchor(ribbonGeometry.pagePrevAnchor, "ribbons"),
        animation = "ribbonPagePrev",
      },
      pageNext = {
        anchor = anchor(ribbonGeometry.pageNextAnchor, "ribbons"),
        animation = "ribbonPageNext",
      },
    },
  }
end

-- Lowers the nested-state background motion verbatim: the move detail
-- state steps the sub-pane background along X and the ribbon detail
-- state along Y through their native position traces.
local function compileTransitions()
  local transitions = {}
  for _, name in ipairs({ "moveDetail", "ribbonDetail" }) do
    local source = SummarySources.transitions[name]
    if type(source) ~= "table" then
      sourceError("the transition inventory carries no track", { track = name })
    end
    if source.pane ~= "main" and source.pane ~= "sub" then
      sourceError("the transition inventory names no native pane", { track = name })
    end
    if source.axis ~= "x" and source.axis ~= "y" then
      sourceError("the transition inventory names no native axis", { track = name })
    end
    if type(source.positions) ~= "table" or #source.positions == 0 then
      sourceError("the transition inventory carries no positions", { track = name })
    end
    local positions = {}
    for _, position in ipairs(source.positions) do
      if type(position) ~= "number" then
        sourceError("the transition inventory carries a non-numeric position", { track = name })
      end
      positions[#positions + 1] = position
    end
    transitions[name] = { pane = source.pane, axis = source.axis, positions = positions }
  end
  return transitions
end

local function rasterizeScreen(charData, paletteColors, screen, role)
  local ok, image = pcall(G2dRasterizer.renderScreen, charData, { colors = paletteColors }, screen, { role = role })
  if not ok then
    if Errors.is(image) then
      ---@cast image Errors.Error
      sourceError(role .. " does not rasterize: " .. image.message, { role = role, cause = image.code })
    end
    error(image, 0)
  end
  assert(type(image) == "table", "screen rasterization returns an image")
  return image
end

-- The 302 message names in bank order. Every non-blank message of the
-- summary bank carries exactly one of these roles; blank window fillers
-- carry no text and are skipped by the lowering below.
local SUMMARY_NAMES = {
  "nickname",
  "genderMale",
  "genderFemale",
  "levelNumber",
  "itemLabel",
  "itemName",
  "noItem",
  "info",
  "dexNoLabel",
  "dexNumber",
  "nameLabel",
  "speciesName",
  "typeLabel",
  "otLabel",
  "otName",
  "idNoLabel",
  "idNumber",
  "expPointsLabel",
  "expPoints",
  "toNextLabel",
  nil,
  "expToNext",
  "unknownValue",
  "trainerMemo",
  "natureHardy",
  "natureLonely",
  "natureBrave",
  "natureAdamant",
  "natureNaughty",
  "natureBold",
  "natureDocile",
  "natureRelaxed",
  "natureImpish",
  "natureLax",
  "natureTimid",
  "natureHasty",
  "natureSerious",
  "natureJolly",
  "natureNaive",
  "natureModest",
  "natureMild",
  "natureQuiet",
  "natureBashful",
  "natureRash",
  "natureCalm",
  "natureGentle",
  "natureSassy",
  "natureCareful",
  "natureQuirky",
  "memoWildEncounter",
  "memoWildEncounterTraded",
  "memoWildGift",
  "memoEggHatched",
  "memoEggHatchedTraded",
  "memoEggHatchedGift",
  "memoEggHatchedGiftTraded",
  "memoFatefulEncounter",
  "memoFatefulEncounterTraded",
  "memoFatefulEggHatched",
  "memoFatefulEggHatchedTraded",
  "memoFatefulEggHatchedArrived",
  "memoFatefulEggHatchedArrivedTraded",
  "memoFatefulEggHatchedGift",
  "memoFatefulEggHatchedGiftTraded",
  "memoMigrated",
  "flavorSpicy",
  "flavorDry",
  "flavorSweet",
  "flavorBitter",
  "flavorSour",
  "characteristicBase",
  "characteristicHp0",
  "characteristicHp1",
  "characteristicHp2",
  "characteristicHp3",
  "characteristicHp4",
  "characteristicAttack0",
  "characteristicAttack1",
  "characteristicAttack2",
  "characteristicAttack3",
  "characteristicAttack4",
  "characteristicDefense0",
  "characteristicDefense1",
  "characteristicDefense2",
  "characteristicDefense3",
  "characteristicDefense4",
  "characteristicSpeed0",
  "characteristicSpeed1",
  "characteristicSpeed2",
  "characteristicSpeed3",
  "characteristicSpeed4",
  "characteristicSpAttack0",
  "characteristicSpAttack1",
  "characteristicSpAttack2",
  "characteristicSpAttack3",
  "characteristicSpAttack4",
  "characteristicSpDefense0",
  "characteristicSpDefense1",
  "characteristicSpDefense2",
  "characteristicSpDefense3",
  "characteristicSpDefense4",
  "memoEgg",
  "memoEggTraded",
  "memoFatefulEgg",
  "memoFatefulEggArrived",
  "eggWatchSoon",
  "eggWatchClose",
  "eggWatchDistant",
  "eggWatchFar",
  "skills",
  "hpLabel",
  "attackLabel",
  "defenseLabel",
  "spAttackLabel",
  "spDefenseLabel",
  "speedLabel",
  "abilityLabel",
  "slashSeparator",
  "hpCurrent",
  "hpMax",
  "attackValue",
  "defenseValue",
  "spAttackValue",
  "spDefenseValue",
  "speedValue",
  "abilityName",
  nil,
  nil,
  "battleMoves",
  nil,
  "moveName0",
  "moveName1",
  "moveName2",
  "moveName3",
  "ppNumber0",
  "ppLabel",
  "ppNumber1",
  "ppNumber2",
  "ppNumber3",
  "ppNumber4",
  "ppNumber5",
  "ppNumber6",
  "ppNumber7",
  "ppNumber8",
  "ppNumber9",
  "ppNumber10",
  "cancelButton",
  "powerLabel",
  "accuracyLabel",
  "categoryLabel",
  "powerValue",
  "accuracyValue",
  "switchButton",
  "dashes",
  "dashesLong",
  nil,
  "hmWarning",
  "performance",
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  nil,
  "ribbons",
  nil,
  nil,
  "ribbonsCountLabel",
  "ribbonsCount",
  nil,
  nil,
  nil,
  "speedName",
  "powerName",
  "skillName",
  "staminaName",
  "jumpName",
  "shinyLeaf",
  "forgetButton",
  "switchMoveButton",
}

-- Lowers one tokenized message into label text or template segments.
-- Glyph runs become text; control records keep their source color slots,
-- alignment, and substitution roles. Any other source control is
-- malformed input, never a skipped operation.
---@param tokens table[]
---@param bankId integer
---@param index integer
---@return table<string, unknown>|nil record
---@return string|nil alignment
local function lowerMessage(tokens, bankId, index)
  local role = "template:message:" .. bankId .. ":" .. index
  local segments = {}
  local pending = {}
  local alignment = nil
  local function flush()
    if #pending > 0 then
      segments[#segments + 1] = { kind = "text", value = table.concat(pending) }
      pending = {}
    end
  end
  for position, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      pending[#pending + 1] = token.text
    elseif token.kind == "line_break" then
      flush()
      segments[#segments + 1] = { kind = "lineBreak" }
    elseif token.kind == "prompt_break" then
      flush()
      segments[#segments + 1] = { kind = "lineBreak", flow = "prompt" }
    elseif token.kind == "page_break" then
      flush()
      segments[#segments + 1] = { kind = "lineBreak", flow = "page" }
    elseif token.kind == "substitution" then
      local selection = SummarySources.substitutions[token.control]
      if selection == nil then
        sourceError("summary text carries an unmapped substitution " .. tostring(token.control), {
          role = role,
          bank = bankId,
          index = index,
          control = token.control,
        })
      end
      assert(selection ~= nil, "unmapped substitutions fail above")
      flush()
      local field = 0
      if token.args ~= nil and token.args[1] ~= nil then
        field = token.args[1]
      end
      segments[#segments + 1] = { kind = selection.role, field = field }
    elseif token.kind == "style" then
      if token.control == 0xFF00 and token.args ~= nil and #token.args == 1 then
        flush()
        segments[#segments + 1] = { kind = "color", color = token.args[1] }
      else
        sourceError("summary text carries an unsupported style " .. tostring(token.control), {
          role = role,
          bank = bankId,
          index = index,
        })
      end
    elseif token.kind == "unsupported_control" and token.control == 0x0205 then
      if position ~= 1 or alignment ~= nil then
        sourceError("summary text carries a misplaced alignment control", { role = role, bank = bankId, index = index })
      end
      alignment = "center"
    else
      sourceError("summary text carries an unsupported token " .. tostring(token.kind), {
        role = role,
        bank = bankId,
        index = index,
        kind = token.kind,
        control = token.control,
      })
    end
  end
  flush()
  if #segments == 0 then
    return nil, nil
  end
  if #segments == 1 and segments[1].kind == "text" and (alignment == nil or alignment == "center") then
    return { label = segments[1].value }, nil
  end
  return { template = { segments = segments, alignment = alignment } }, alignment
end

local function readMessageBank(archive, bankId, role, dependencies)
  return UiAssetHelpers.readMessageBank(archive, bankId, role, dependencies, "summary", sourceError)
end

local function tokenizeBank(bank, bankId, role)
  ---@type table[][] one token stream per bank message
  local tokens = {}
  for index = 0, #bank.messages - 1 do
    local stream, failure = UiMessageBank.tokens(bank, bankId, index, charmap)
    if not stream then
      assert(failure)
      sourceError(
        "summary message does not tokenize: " .. failure.message,
        { role = role, bank = bankId, index = index }
      )
    end
    assert(stream ~= nil, "untokenizable summary messages fail above")
    tokens[index + 1] = stream
  end
  return tokens
end

local function isBlankRecord(record)
  if record.label ~= nil then
    return record.label:match("^%s*$") ~= nil
  end
  local template = record.template
  if template == nil then
    return true
  end
  for _, segment in ipairs(template.segments) do
    if segment.kind == "text" then
      if segment.value:match("%S") ~= nil then
        return false
      end
    else
      return false
    end
  end
  return true
end

local function compileSummaryText(messageArchive, dependencies)
  local bank = readMessageBank(messageArchive, SummarySources.textBanks.summary, "message-bank-302", dependencies)
  local tokens = tokenizeBank(bank, SummarySources.textBanks.summary, "message-bank-302")
  if SUMMARY_NAMES[#tokens + 1] ~= nil then
    sourceError("the summary bank carries an unexpected message census", { messages = #tokens })
  end
  local labels, templates = {}, {}
  for index, stream in ipairs(tokens) do
    local name = SUMMARY_NAMES[index]
    local record, _ = lowerMessage(stream, SummarySources.textBanks.summary, index - 1)
    if record == nil or isBlankRecord(record) then
      if name ~= nil then
        sourceError("the named summary message carries no text", { name = name, index = index - 1 })
      end
    elseif name == nil then
      sourceError("the summary bank carries an unnamed text message", { index = index - 1 })
    elseif record.label ~= nil then
      labels[name] = record.label
    elseif record.template ~= nil then
      templates[name] = record.template
    end
  end
  return { labels = labels, templates = templates, count = #tokens }
end

local function joinDisplayText(record, what)
  if record == nil then
    sourceError(what .. " carries no text", {})
  end
  assert(record ~= nil, "missing text fails above")
  if record.label ~= nil then
    return record.label
  end
  if record.template == nil then
    sourceError(what .. " carries no text", {})
  end
  assert(record.template ~= nil, "missing text fails above")
  local parts = {}
  for _, segment in ipairs(record.template.segments) do
    if segment.kind == "text" then
      parts[#parts + 1] = segment.value
    elseif segment.kind == "lineBreak" and segment.flow == nil then
      parts[#parts + 1] = "\n"
    else
      sourceError(what .. " carries a non-display segment", { kind = segment.kind })
    end
  end
  return table.concat(parts)
end

local function compileMoveNoneText(messageArchive, dependencies)
  local bankId = assert(SummarySources.textBanks.moveNames, "the summary text inventory names the move-name bank")
  local bank = readMessageBank(messageArchive, bankId, "message-bank-750", dependencies)
  local tokens = tokenizeBank(bank, bankId, "message-bank-750")
  local stream = tokens[1]
  if stream == nil then
    sourceError("the move-name bank carries no MOVE_NONE label", {})
  end
  assert(stream ~= nil, "missing move-none label fails above")
  local record, _ = lowerMessage(stream, bankId, 0)
  return joinDisplayText(record, "the move-name MOVE_NONE label")
end

local function compileRibbonText(messageArchive, dependencies)
  local bankId = SummarySources.textBanks.ribbons
  local bank = readMessageBank(messageArchive, bankId, "message-bank-424", dependencies)
  local tokens = tokenizeBank(bank, bankId, "message-bank-424")
  local labels = {}
  for _, entry in ipairs(SummarySources.ribbons) do
    local stream = tokens[entry.name + 1]
    if stream == nil then
      sourceError("the ribbon bank carries no name message", { ribbon = entry.key, index = entry.name })
    end
    assert(stream ~= nil, "missing ribbon names fail above")
    local record, _ = lowerMessage(stream, bankId, entry.name)
    labels["ribbonName_" .. entry.key] = joinDisplayText(record, "the ribbon name")
    if entry.description ~= nil then
      local descriptionStream = tokens[entry.description + 1]
      if descriptionStream == nil then
        sourceError("the ribbon bank carries no description message", { ribbon = entry.key })
      end
      assert(descriptionStream ~= nil, "missing ribbon descriptions fail above")
      local description, _ = lowerMessage(descriptionStream, bankId, entry.description)
      labels["ribbonDescription_" .. entry.key] = joinDisplayText(description, "the ribbon description")
    else
      local fallback = tokens[SummarySources.ribbonSpecials.base + 1]
      if fallback == nil then
        sourceError("the ribbon bank carries no special base message", {})
      end
      assert(fallback ~= nil, "missing special base messages fail above")
      local description, _ = lowerMessage(fallback, bankId, SummarySources.ribbonSpecials.base)
      labels["ribbonDescription_" .. entry.key] = joinDisplayText(description, "the ribbon special base")
    end
  end
  return labels
end

local function compileMonthText(messageArchive, dependencies)
  local bankId = SummarySources.textBanks.months
  local bank = readMessageBank(messageArchive, bankId, "message-bank-239", dependencies)
  local tokens = tokenizeBank(bank, bankId, "message-bank-239")
  if #tokens ~= 12 then
    sourceError("the month bank carries an unexpected message census", { messages = #tokens })
  end
  local months = {}
  for index, stream in ipairs(tokens) do
    local record, _ = lowerMessage(stream, bankId, index - 1)
    months[index] = joinDisplayText(record, "the month bank")
  end
  return months
end

local function compileLandmarkText(messageArchive, dependencies)
  local groups = {
    { bank = SummarySources.textBanks.landmarks, role = "landmark-bank-279", prefix = "landmarkNormal" },
    { bank = SummarySources.textBanks.giftLandmarks, role = "landmark-bank-281", prefix = "landmarkGift" },
    { bank = SummarySources.textBanks.externalLandmarks, role = "landmark-bank-280", prefix = "landmarkExternal" },
  }
  local landmarks = {}
  for _, group in ipairs(groups) do
    local bank = readMessageBank(messageArchive, group.bank, group.role, dependencies)
    local tokens = tokenizeBank(bank, group.bank, group.role)
    local names, list = {}, {}
    for index, stream in ipairs(tokens) do
      local record, _ = lowerMessage(stream, group.bank, index - 1)
      local name = group.prefix .. "_" .. (index - 1)
      names[#names + 1] = name
      list[#list + 1] = joinDisplayText(record, group.role)
    end
    landmarks[group.prefix] = { names = names, list = list }
  end
  return landmarks
end

local function compileGroups()
  local groups = {}
  for _, name in ipairs({ "info", "skills", "performance" }) do
    local selection = SummarySources.groupMaps[name]
    if name == "performance" then
      groups[name] = {
        main = { map = selection.main, locked = selection.lockedMain },
        sub = { normal = selection.sub },
      }
    else
      groups[name] = {
        main = { map = selection.main },
        sub = {
          normal = selection.sub,
          restricted = selection.restricted,
        },
      }
    end
  end
  return groups
end

-- Lowers one source window row to its runtime semantic record: the
-- native pane, the pixel rectangle, the window palette slot, and the
-- caller-chosen default text ink. Tile units become pixels; the background engine
-- becomes the pane; the source base-tile allocator never reaches
-- runtime.
local function lowerWindowRow(row, name, ink)
  local pane = nil
  if row.bg == "bg4" then
    pane = "sub"
  elseif row.bg == "bg1" then
    pane = "main"
  else
    sourceError("the window template names no background engine", { bg = row.bg, role = name })
  end
  assert(pane ~= nil, "unnamed window engines fail above")
  if type(row.palette) ~= "number" then
    sourceError("the window template carries no palette slot", { role = name })
  end
  return {
    pane = pane,
    rect = { x = row.x * 8, y = row.y * 8, width = row.width * 8, height = row.height * 8 },
    palette = row.palette,
    ink = ink,
  }
end

-- Compiles the persistent fixed windows to semantic role records. Role
-- names align positionally with the fixed source inventory; a drift
-- between the role table and the source rows fails instead of
-- publishing misbound geometry.
local function compileFixedWindows()
  local roles = SummarySources.fixedRoles
  local rows = SummarySources.fixedWindows
  if #roles ~= #rows then
    sourceError("the fixed role inventory drifts from its source rows", { roles = #roles, rows = #rows })
  end
  local fixed = {}
  for index, row in ipairs(rows) do
    local name = roles[index]
    if type(name) ~= "string" or name == "" then
      sourceError("the fixed role inventory carries an unnamed role", { position = index })
    end
    if fixed[name] ~= nil then
      sourceError("the fixed role inventory carries a duplicate role", { role = name })
    end
    fixed[name] = lowerWindowRow(row, name, "ordinary")
  end
  return fixed
end

-- Compiles the normal-group windows to per-group semantic pane roles.
-- Each pane role list aligns positionally with that pane's rows of the
-- matching source inventory; a drift between roles and rows fails
-- instead of publishing misbound geometry. Runtime never sees source
-- table positions, only these names.
local function compileGroupWindows()
  local groups = {}
  for _, name in ipairs({ "info", "skills", "performance" }) do
    local rows = SummarySources.groupWindows[name]
    local roles = SummarySources.groupRoles[name]
    if rows == nil or roles == nil then
      sourceError("the group window inventory covers no group", { group = name })
    end
    assert(rows ~= nil and roles ~= nil, "missing group inventories fail above")
    local main, sub = {}, {}
    local mainPosition, subPosition = 1, 1
    for _, row in ipairs(rows) do
      if row.bg == "bg4" then
        local role = roles.sub[subPosition]
        if role == nil then
          sourceError("the group role inventory drifts from its source rows", { group = name, pane = "sub" })
        end
        assert(role ~= nil, "drifting group roles fail above")
        -- The Switch tab prints light ink over its dark stamp.
        sub[role] = lowerWindowRow(row, name .. ".sub." .. role, role == "switchLabel" and "ordinary" or "dark")
        subPosition = subPosition + 1
      elseif row.bg == "bg1" then
        local role = roles.main[mainPosition]
        if role == nil then
          sourceError("the group role inventory drifts from its source rows", { group = name, pane = "main" })
        end
        assert(role ~= nil, "drifting group roles fail above")
        main[role] = lowerWindowRow(row, name .. ".main." .. role, "dark")
        mainPosition = mainPosition + 1
      else
        sourceError("the window template names no background engine", { bg = row.bg, group = name })
      end
    end
    if mainPosition ~= #roles.main + 1 or subPosition ~= #roles.sub + 1 then
      sourceError("the group role inventory drifts from its source rows", { group = name })
    end
    groups[name] = { main = main, sub = sub }
  end
  return groups
end

local function compileWindows()
  return { fixed = compileFixedWindows(), groups = compileGroupWindows() }
end

-- Resolves the producer window-text role slots to RGBA role tables while
-- the background palette is available. Records carry detached byte
-- channels, never palette indices. Text prints over filled windows and
-- realized chrome, so the background class stays transparent in the
-- flattened runtime compositor while foreground and shadow stay opaque.
-- Every numeric window palette slot the templates use must bind through
-- the source slot table; a used slot without a binding fails loudly
-- instead of publishing an unresolvable family.
local function compileTextRoles(palette, windows)
  local config = SummarySources.textRoles
  local bank = paletteSlice(palette.colors, config.bank, "summary text")
  local function role(slots, name)
    local picked = slots --[[@as integer[] ]]
    if type(picked) ~= "table" or #picked ~= 3 then
      sourceError("the summary text role keeps a foreground/shadow/background triple", { role = name })
    end
    local colors = {}
    for position, slot in ipairs(picked) do
      local color = bank[slot + 1]
      if color == nil then
        sourceError("summary text role slot is unavailable", { role = name, slot = slot })
      end
      assert(color ~= nil, "missing text role entries fail above")
      local alpha = position == 3 and 0 or 255
      colors[position] = { r = color.r, g = color.g, b = color.b, a = alpha }
    end
    return { foreground = colors[1], shadow = colors[2], background = colors[3] }
  end
  local roles = {}
  for name, slots in pairs(config.inks) do
    roles[name] = role(slots, name)
  end
  for color = 0, config.messageColors - 1 do
    roles["slot" .. color] = role({ 2 * color + 1, 2 * color + 2, 0 }, "message color " .. color)
  end
  for slot, ink in pairs(config.windowSlots) do
    if roles[ink] == nil then
      sourceError("the summary window slot binds an unknown ink", { slot = slot, ink = ink })
    end
    roles["slot" .. slot] = roles[ink]
  end
  local function checkWindow(window, what)
    if roles["slot" .. window.palette] == nil then
      sourceError("the summary window palette slot resolves through no text role", {
        role = what,
        palette = window.palette,
      })
    end
    if roles[window.ink] == nil then
      sourceError("the summary window ink resolves through no text role", { role = what, ink = window.ink })
    end
  end
  for name, window in pairs(assert(windows.fixed, "the semantic layout carries its fixed roles")) do
    checkWindow(window, "fixed." .. tostring(name))
  end
  for group, panes in pairs(assert(windows.groups, "the semantic layout carries its group roles")) do
    for pane, roleset in pairs(panes) do
      for name, window in pairs(roleset) do
        checkWindow(window, group .. "." .. pane .. "." .. tostring(name))
      end
    end
  end
  return roles
end

local function compileBackgrounds(archive, dependencies, assets)
  local charMain = decode(
    "decodeChar",
    readMember(archive, SummarySources.backgrounds.mainChar, "main-char", dependencies),
    "main-char"
  )
  local charSub =
    decode("decodeChar", readMember(archive, SummarySources.backgrounds.subChar, "sub-char", dependencies), "sub-char")
  local palette = decode(
    "decodePalette",
    readMember(archive, SummarySources.backgrounds.palette, "main-palette", dependencies),
    "main-palette"
  )
  local charMove = decode(
    "decodeChar",
    readMember(archive, SummarySources.backgrounds.moveChar, "move-char", dependencies),
    "move-char"
  )
  local visuals = {}
  local seen = {}
  for _, name in ipairs({ "info", "skills", "performance" }) do
    local selection = SummarySources.groupMaps[name]
    local maps = { selection.main, selection.sub }
    if selection.restricted ~= nil then
      maps[#maps + 1] = selection.restricted
    end
    if selection.lockedMain ~= nil then
      maps[#maps + 1] = selection.lockedMain
    end
    for _, map in ipairs(maps) do
      if seen[map] == nil then
        seen[map] = true
        local screen =
          decode("decodeScreen", readMember(archive, map, "backdrop-" .. map, dependencies), "backdrop-" .. map)
        local image = nil
        if map == selection.main or (name == "performance" and map == selection.lockedMain) then
          image = rasterizeScreen(charMain, palette.colors, screen, "backdrop-" .. map)
        else
          image = rasterizeScreen(charSub, palette.colors, screen, "backdrop-" .. map)
        end
        local path = SummaryCache.assetDir() .. "/backdrop-" .. map .. ".g4im"
        visuals["backdrop" .. map] = writeRaster(image, path, assets)
      end
    end
  end
  local backing = decode(
    "decodeScreen",
    readMember(archive, SummarySources.backgrounds.detailBacking, "detail-backing", dependencies),
    "detail-backing"
  )
  local backingImage = rasterizeScreen(charMove, palette.colors, backing, "detail-backing")
  visuals.detailBacking = writeRaster(backingImage, SummaryCache.assetDir() .. "/detail-backing.g4im", assets)
  return visuals, palette, charMain, charSub
end

local function compileStamps(archive, charSub, paletteColors, dependencies, assets)
  local visuals = {}
  for _, stamp in ipairs(SummarySources.stamps) do
    local screen = decode(
      "decodeScreen",
      readMember(archive, stamp.member, "stamp-" .. stamp.member, dependencies),
      "stamp-" .. stamp.member
    )
    local columns, rows = stamp.width / 8, stamp.height / 8
    if screen.width / 8 < columns or screen.height / 8 < rows then
      sourceError("the stamp fragment escapes its screen", { member = stamp.member })
    end
    local entries = {}
    for row = 0, rows - 1 do
      for column = 0, columns - 1 do
        entries[#entries + 1] = screen.entries[row * (screen.width / 8) + column + 1]
      end
    end
    local cropped = { width = stamp.width, height = stamp.height, entries = entries }
    local image = rasterizeScreen(charSub, paletteColors, cropped, "stamp-" .. stamp.member)
    visuals["stamp" .. stamp.member] =
      writeRaster(image, SummaryCache.assetDir() .. "/stamp-" .. stamp.member .. ".g4im", assets)
    if stamp.pressed ~= nil then
      local pressedEntries = {}
      for index, entry in ipairs(entries) do
        local row = math.floor((index - 1) / columns)
        local recolored = row >= stamp.pressed.row and row < stamp.pressed.row + stamp.pressed.rows
        pressedEntries[index] = recolored and setmetatable({ palette = stamp.pressed.palette }, { __index = entry })
          or entry
      end
      local pressed = { width = stamp.width, height = stamp.height, entries = pressedEntries }
      local pressedImage = rasterizeScreen(charSub, paletteColors, pressed, "stamp-" .. stamp.member .. "-pressed")
      visuals["stamp" .. stamp.member .. "Pressed"] =
        writeRaster(pressedImage, SummaryCache.assetDir() .. "/stamp-" .. stamp.member .. "-pressed.g4im", assets)
    end
  end
  return visuals
end

local function opaquePixelCount(rgba)
  local count = 0
  for offset = 4, #rgba, 4 do
    if string.byte(rgba, offset) ~= 0 then
      count = count + 1
    end
  end
  return count
end

local function compileRibbonArt(sharedArchive, dependencies, assets)
  local paletteMember = readMember(sharedArchive, 136, "ribbon-palette", dependencies, "shared")
  local paletteData = decode("decodePalette", paletteMember, "ribbon-palette")
  local visuals = {}
  for _, entry in ipairs(SummarySources.ribbons) do
    local charMember = readMember(sharedArchive, entry.art, "ribbon-" .. entry.key, dependencies, "shared")
    local charData = decode("decodeChar", charMember, "ribbon-" .. entry.key)
    if charData.depth ~= 3 then
      sourceError("ribbon art is not 4bpp", { ribbon = entry.key, depth = charData.depth })
    end
    if math.floor(#charData.tiles / 32) ~= 16 then
      sourceError("ribbon art carries an unexpected tile census", { ribbon = entry.key, tiles = #charData.tiles / 32 })
    end
    local bank = paletteSlice(paletteData.colors, entry.palette, "ribbon " .. entry.key)
    local entries = {}
    for tile = 0, 15 do
      entries[#entries + 1] = { tile = tile, flipH = false, flipV = false, palette = 0 }
    end
    local screen = { width = 32, height = 32, entries = entries }
    local image = rasterizeScreen(charData, bank, screen, "ribbon-" .. entry.key)
    if opaquePixelCount(image.pixels) == 0 then
      sourceError("ribbon art addresses no visible pixels", { ribbon = entry.key })
    end
    local path = SummaryCache.assetDir() .. "/ribbon-" .. entry.key .. ".g4im"
    visuals[entry.key] = writeRaster(image, path, assets)
  end
  return visuals
end

-- Lowers one gauge run to its empty/full track strips plus the 8-pixel
-- tiles the runtime composes partial fill from. The strips rasterize the
-- exact source tiles (empty tile repeated across the track, full tile
-- repeated across the track), never redrawn pixels: the empty strip is
-- what the source draws at zero fill and the full strip is what it draws
-- at full fill. Colors resolve the state ink slots of the run's palette
-- bank; the health rule carries its threshold inks while the experience
-- rule repeats its single blue ink across all three state keys.
local function barRunTiles(charData, bank, base, columns, role)
  local tileCount = math.floor(#charData.tiles / 32)
  if base < 0 or base + 8 >= tileCount then
    sourceError(role .. " tile run escapes its character block", { base = base, tiles = tileCount })
  end
  local function strip(tile, width, name)
    local entries = {}
    for _ = 1, width do
      entries[#entries + 1] = { tile = tile, flipH = false, flipV = false, palette = 0 }
    end
    return rasterizeScreen(charData, bank, { width = width * 8, height = 8, entries = entries }, name)
  end
  local partialEntries = {}
  for offset = 1, 7 do
    partialEntries[#partialEntries + 1] = { tile = base + offset, flipH = false, flipV = false, palette = 0 }
  end
  local partial =
    rasterizeScreen(charData, bank, { width = 7 * 8, height = 8, entries = partialEntries }, role .. "-partials")
  return strip(base, columns, role .. "-empty"),
    strip(base + 8, columns, role .. "-full"),
    strip(base, 1, role .. "-tile-empty"),
    strip(base + 8, 1, role .. "-tile-full"),
    partial
end

local function bankInk(palette, bank, slot, role)
  local slice = paletteSlice(palette.colors, bank, role)
  local color = slice[slot + 1]
  if color == nil then
    sourceError(role .. " ink slot is unavailable", { bank = bank, slot = slot })
  end
  assert(color ~= nil, "missing bar inks fail above")
  return { r = color.r, g = color.g, b = color.b }
end

local function compileBars(charMain, charSub, palette, assets)
  local specs = SummarySources.bars
  if type(specs) ~= "table" or type(specs.hp) ~= "table" or type(specs.exp) ~= "table" then
    sourceError("the bar rule selection carries no health and experience tracks", {})
  end
  local blocks = { mainChar = charMain, subChar = charSub }
  local visuals = {}
  local bars = {}
  local function compileRule(name, tileName)
    local spec = specs[name]
    local charData = blocks[spec.charBlock]
    if charData == nil then
      sourceError("the " .. name .. " track names no decoded character block", { block = spec.charBlock })
    end
    assert(charData ~= nil, "missing bar character blocks fail above")
    local memberId = SummarySources.backgrounds[spec.charBlock]
    local bank = paletteSlice(palette.colors, spec.paletteBank, name .. " bar")
    local runs = assert(spec.runs, "the " .. name .. " track carries its tile runs")
    local emptyBase = name == "hp" and assert(runs.high, "the health track carries its high run")
      or assert(runs.fill, "the experience track carries its fill run")
    local emptyImage, fullImage, emptyTile, fullTile, partialImage =
      barRunTiles(charData, bank, emptyBase, spec.columns, name .. " bar")
    if opaquePixelCount(emptyImage.pixels) == 0 then
      sourceError("the " .. name .. " empty track addresses no visible pixels", { member = memberId })
    end
    if opaquePixelCount(fullImage.pixels) == 0 then
      sourceError("the " .. name .. " full track addresses no visible pixels", { member = memberId })
    end
    local dir = SummaryCache.assetDir()
    visuals[tileName .. "-empty"] = writeRaster(emptyTile, dir .. "/" .. tileName .. "-empty.g4im", assets)
    visuals[tileName .. "-full"] = writeRaster(fullTile, dir .. "/" .. tileName .. "-full.g4im", assets)
    visuals[tileName .. "-partials"] = writeRaster(partialImage, dir .. "/" .. tileName .. "-partials.g4im", assets)
    local colors = nil
    if name == "hp" then
      colors = {
        high = bankInk(palette, spec.paletteBank, spec.inkSlots.high, "healthy"),
        low = bankInk(palette, spec.paletteBank, spec.inkSlots.low, "weakened"),
        critical = bankInk(palette, spec.paletteBank, spec.inkSlots.critical, "critical"),
      }
    else
      local fill = bankInk(palette, spec.paletteBank, spec.inkSlots.fill, "experience")
      colors = {
        high = { r = fill.r, g = fill.g, b = fill.b },
        low = { r = fill.r, g = fill.g, b = fill.b },
        critical = { r = fill.r, g = fill.g, b = fill.b },
      }
    end
    bars[name] = {
      length = spec.length,
      origin = { x = spec.origin.x, y = spec.origin.y },
      colors = colors,
      empty = writeRaster(emptyImage, dir .. "/" .. tileName .. "-track-empty.g4im", assets),
      full = writeRaster(fullImage, dir .. "/" .. tileName .. "-track-full.g4im", assets),
      partials = visuals[tileName .. "-partials"],
    }
  end
  compileRule("hp", "hp")
  compileRule("exp", "exp")
  return visuals, bars
end

-- Lowers the transcribed touch inventory to the runtime hitbox set. Keys
-- and rects transfer verbatim in source order; blank-cell eligibility
-- stays representable because rows and cells remain separate boxes for
-- the consumer to qualify against its facts.
local function compileTouch()
  local touch = {}
  for position, entry in ipairs(SummarySources.touch) do
    if type(entry.key) ~= "string" or entry.key == "" then
      sourceError("the touch inventory carries an unnamed entry", { position = position })
    end
    if touch[entry.key] ~= nil then
      sourceError("the touch inventory carries a duplicate key", { key = entry.key })
    end
    for _, edge in ipairs({ "top", "bottom", "left", "right" }) do
      if type(entry[edge]) ~= "number" or entry[edge] % 1 ~= 0 then
        sourceError("the touch entry carries a non-integral edge", { key = entry.key, edge = edge })
      end
    end
    touch[entry.key] = { top = entry.top, bottom = entry.bottom, left = entry.left, right = entry.right }
  end
  if next(touch) == nil then
    sourceError("the touch inventory compiles to no hitbox", {})
  end
  return touch
end

local function pictureSelections(catalog)
  local selections = {}
  for speciesKey in pairs(catalog.species) do
    if speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      local speciesId = MonSources.speciesId(speciesKey)
      if speciesId == nil then
        sourceError("the catalog carries an unknown species", { species = speciesKey })
      end
      assert(speciesId ~= nil, "unknown catalog species fail above")
      selections[#selections + 1] = { key = speciesKey, species = speciesId }
    end
  end
  selections[#selections + 1] = { key = "EGG", egg = true, form = 0 }
  selections[#selections + 1] = { key = "EGG/f1", egg = true, form = 1 }
  table.sort(selections, function(a, b)
    return a.key < b.key
  end)
  return selections
end

local function representativePortrait(portraitManifest, speciesKey)
  if type(portraitManifest) ~= "table" or type(portraitManifest.entries) ~= "table" then
    sourceError("the portrait manifest carries no entries", {})
  end
  local entries = portraitManifest.entries
  local direct = entries[speciesKey .. "/f0/male/plain"] ~= nil
  if direct then
    return speciesKey .. "/f0/male/plain"
  end
  if entries[speciesKey .. "/f0/female/plain"] ~= nil then
    return speciesKey .. "/f0/female/plain"
  end
  local fallback = nil
  for selector in pairs(entries) do
    if selector:sub(1, #speciesKey + 1) == speciesKey .. "/" then
      if fallback == nil or selector < fallback then
        fallback = selector
      end
    end
  end
  if fallback == nil then
    sourceError("the portrait manifest carries no portrait", { species = speciesKey })
  end
  assert(fallback ~= nil, "missing portraits fail above")
  return fallback
end

local function writeEggVisual(romFs, form, dependencies, assets)
  local eggId = MonSources.speciesId("EGG")
  if eggId == nil then
    sourceError("the mon sources carry no egg species", {})
  end
  assert(eggId ~= nil, "missing egg species fail above")
  local frames, err = MonPresentationCompiler.compileFrontFrames(romFs, eggId, form, "male", false)
  if frames == nil then
    assert(err)
    sourceError("egg art does not decode: " .. err.message, { form = form, cause = err.code })
  end
  assert(frames ~= nil, "undecodable egg art fails above")
  local rgba = frames.frames[1]
  if type(rgba) ~= "string" or #rgba ~= 80 * 80 * 4 then
    sourceError("egg art has an unexpected shape", { form = form, bytes = type(rgba) == "string" and #rgba or 0 })
  end
  if opaquePixelCount(rgba) == 0 then
    sourceError("egg art addresses no visible pixels", { form = form })
  end
  dependencies[#dependencies + 1] = { name = "egg:front:" .. form, role = "egg art" }
  local path = SummaryCache.assetDir() .. "/egg-f" .. form .. ".g4im"
  assets[path] = RasterEncoder.encode(80, 80, rgba)
  return { image = path, width = 80, height = 80 }
end

local function compilePictures(romFs, catalog, portraitManifest, dependencies, assets)
  local selections = pictureSelections(catalog)
  local compiled, err = SummaryPictureCompiler.compile(romFs, selections)
  if compiled == nil then
    assert(err)
    sourceError("picture timelines do not compile: " .. Errors.format(err), {})
  end
  assert(compiled ~= nil, "uncompilable picture timelines fail above")
  for _, dependency in ipairs(compiled.dependencies) do
    dependencies[#dependencies + 1] = dependency
  end
  local pictures = {}
  for _, selection in ipairs(selections) do
    local track = compiled.tracks[selection.key]
    if track == nil then
      sourceError("the picture closure drops its selection", { key = selection.key })
    end
    assert(track ~= nil, "dropped picture selections fail above")
    if selection.egg == true then
      local visual = writeEggVisual(romFs, selection.form, dependencies, assets)
      pictures[selection.key] = {
        visual = visual.image,
        cryDelayTicks = track.cryDelayTicks,
        samples = track.samples,
        placement = track.placement,
      }
      if track.terminal ~= nil then
        pictures[selection.key].terminal = track.terminal
      else
        pictures[selection.key].loopFrom = track.loopFrom
      end
    else
      pictures[selection.key] = {
        portrait = representativePortrait(portraitManifest, selection.key),
        cryDelayTicks = track.cryDelayTicks,
        samples = track.samples,
        placement = track.placement,
      }
      if track.terminal ~= nil then
        pictures[selection.key].terminal = track.terminal
      else
        pictures[selection.key].loopFrom = track.loopFrom
      end
    end
    if pictures[selection.key].terminal == nil and pictures[selection.key].loopFrom == nil then
      sourceError("the picture track ends nowhere", { key = selection.key })
    end
  end
  return pictures, compiled.programs
end

local function compileRibbons(ribbonVisuals, ribbonLabels)
  local entries = {}
  for index, entry in ipairs(SummarySources.ribbons) do
    local visual = ribbonVisuals[entry.key]
    if visual == nil then
      sourceError("ribbon art is missing its visual", { ribbon = entry.key })
    end
    assert(visual ~= nil, "missing ribbon visuals fail above")
    local record = {
      key = entry.key,
      bitGroup = entry.bitGroup,
      bit = entry.bit,
      name = "ribbonName_" .. entry.key,
      description = "ribbonDescription_" .. entry.key,
      art = { image = visual.image, width = visual.width, height = visual.height, palette = entry.palette },
    }
    -- Special slots arrive zero-based from the source description table
    -- while the display context is a one-based slot array, so the entry
    -- carries the normalized index the consumer resolves directly. The raw
    -- source slots stay visible under descriptionChoices for bank math.
    if entry.special ~= nil then
      if type(entry.special) ~= "number" or entry.special % 1 ~= 0 or entry.special < 0 or entry.special > 13 then
        sourceError("the special ribbon slot is outside the context array", { ribbon = entry.key })
      end
      record.special = entry.special + 1
    end
    entries[index] = record
  end
  -- The source's zero-initialized caller context selects the special base
  -- message for every slot, which compileRibbonText already lowered as the
  -- description of each special ribbon.
  local baseDescription = nil
  for _, entry in ipairs(SummarySources.ribbons) do
    if entry.special ~= nil then
      baseDescription = ribbonLabels["ribbonDescription_" .. entry.key]
      break
    end
  end
  assert(baseDescription ~= nil, "the ribbon table carries a special ribbon")
  local initial = {}
  for _ = 1, 14 do
    initial[#initial + 1] = baseDescription
  end
  return {
    entries = entries,
    initialSpecialDescriptions = initial,
    descriptionChoices = { base = SummarySources.ribbonSpecials.base, slots = SummarySources.ribbonSpecials.slots },
  }
end

local function compilePerformance(performanceArchive, catalog, dependencies)
  local forms = {}
  local names = {}
  for speciesKey, species in pairs(catalog.species) do
    if
      speciesKey ~= "EGG"
      and speciesKey ~= "BAD_EGG"
      and speciesKey ~= "NONE"
      and type(species) == "table"
      and type(species.forms) == "table"
    then
      local speciesId = MonSources.speciesId(speciesKey)
      if speciesId == nil or SummarySources.performanceArcIdxs[speciesId + 1] == nil then
        sourceError("performance covers no species", { species = speciesKey })
      end
      assert(speciesId ~= nil, "unknown catalog species fail above")
      local baseMember = SummarySources.performanceArcIdxs[speciesId + 1]
      for formId in pairs(species.forms) do
        if type(formId) ~= "number" or formId % 1 ~= 0 or formId < 0 then
          sourceError("performance covers no form", { species = speciesKey, form = formId })
        end
        local memberId = baseMember + formId
        local member =
          readMember(performanceArchive, memberId, "performance " .. speciesKey, dependencies, "performance")
        if #member ~= 20 then
          sourceError("the performance record has an unexpected size", { species = speciesKey, bytes = #member })
        end
        local bytes = { string.byte(member, 1, 20) }
        local rows = {}
        local named = { power = bytes[1], stamina = bytes[2], jump = bytes[3], skill = bytes[4], speed = bytes[5] }
        local bounds = {
          power = { lo = bytes[10], hi = bytes[11] },
          stamina = { lo = bytes[12], hi = bytes[13] },
          jump = { lo = bytes[14], hi = bytes[15] },
          skill = { lo = bytes[16], hi = bytes[17] },
          speed = { lo = bytes[18], hi = bytes[19] },
        }
        for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
          local bound = bounds[stat]
          if not (bound.lo <= named[stat] and named[stat] <= bound.hi) then
            sourceError("the performance record breaks its bounds", { species = speciesKey, stat = stat })
          end
          rows[stat] = { base = named[stat], lo = bound.lo, hi = bound.hi }
        end
        local key = speciesKey .. "/f" .. formId
        forms[key] = rows
        names[#names + 1] = key
      end
    end
  end
  table.sort(names)
  local ordered = {}
  for _, key in ipairs(names) do
    ordered[key] = forms[key]
  end
  local modifiers = {}
  for _, row in ipairs(SummarySources.performanceNatureMods) do
    modifiers[#modifiers + 1] = { power = row[1], skill = row[2], speed = row[3], jump = row[4], stamina = row[5] }
  end
  return {
    forms = ordered,
    natureModifiers = modifiers,
    zeroAprijuice = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
  }
end

local function compileDexNumbers(dexArchive, catalog, dependencies)
  local member = readMember(dexArchive, 0, "dex order", dependencies, "dexOrder")
  if #member ~= 494 * 2 then
    sourceError("the dex order has an unexpected size", { bytes = #member })
  end
  local regional = {}
  for species = 0, 493 do
    regional[species] = string.byte(member, species * 2 + 1) + string.byte(member, species * 2 + 2) * 256
  end
  local numbers = {}
  for speciesKey in pairs(catalog.species) do
    if speciesKey ~= "EGG" and speciesKey ~= "BAD_EGG" and speciesKey ~= "NONE" then
      local speciesId = MonSources.speciesId(speciesKey)
      if speciesId == nil or speciesId < 1 or speciesId > 493 then
        sourceError("dex mapping covers no species", { species = speciesKey })
      end
      assert(speciesId ~= nil, "unknown catalog species fail above")
      numbers[speciesKey] = { national = speciesId, regional = regional[speciesId] or 0 }
    end
  end
  return numbers
end

local function templateNameByMsgId(count)
  local names = {}
  for index = 1, count do
    local name = SUMMARY_NAMES[index]
    if name ~= nil then
      names[index - 1] = name
    end
  end
  if SUMMARY_NAMES[count + 1] ~= nil then
    sourceError("the summary names carry an unexpected message census", { messages = count })
  end
  return names
end

-- Lowered substitution kinds each memo semantic binding arrives through:
-- month controls bind month bindings, number controls bind year, day,
-- and level bindings, and landmark controls bind location bindings. A
-- lowered kind that disagrees with its semantic is malformed producer
-- input, never a skipped operation.
local MEMO_BINDING_KINDS = {
  metYear = "number",
  metMonth = "month",
  metDay = "number",
  metLevel = "number",
  metLocation = "landmark",
  eggYear = "number",
  eggMonth = "month",
  eggDay = "number",
  eggLocation = "landmark",
  migrationRegion = "landmark",
}

-- Normalizes one lowered memo template into runtime semantic segments:
-- literal text, line breaks, and color operations transfer verbatim
-- while every placeholder field becomes its semantic binding through the
-- producer field table. No numeric message-format field survives for
-- runtime to decode. Templates selected by a migration condition bind
-- their location slot to the origin-game region instead of a landmark.
---@param key string
---@param msgId integer
---@param template table<string, unknown>
---@return table<string, unknown>[]
local function normalizeMemoTemplate(key, msgId, template)
  local segments = assert(template.segments, "memo templates carry segments")
  assert(type(segments) == "table", "memo template segments are an array")
  local normalized = {}
  for _, segment in ipairs(segments) do
    assert(type(segment) == "table", "memo template segments are records")
    if segment.kind == "text" then
      if type(segment.value) ~= "string" then
        sourceError("the memo template carries text without wording", { key = key })
      end
      normalized[#normalized + 1] = { kind = "text", value = segment.value }
    elseif segment.kind == "lineBreak" then
      if segment.flow == nil then
        normalized[#normalized + 1] = { kind = "lineBreak" }
      elseif segment.flow == "prompt" or segment.flow == "page" then
        normalized[#normalized + 1] = { kind = "lineBreak", flow = segment.flow }
      else
        sourceError("the memo template carries a malformed break", { key = key, flow = segment.flow })
      end
    elseif segment.kind == "color" then
      if type(segment.color) ~= "number" then
        sourceError("the memo template carries a color without its slot", { key = key })
      end
      normalized[#normalized + 1] = { kind = "color", color = segment.color }
    else
      local semantic = SummarySources.memoFieldSemantics[segment.field]
      if semantic == nil then
        sourceError("the memo template carries an unmapped placeholder field", {
          key = key,
          kind = segment.kind,
          field = segment.field,
        })
      end
      assert(semantic ~= nil, "unmapped memo placeholders fail above")
      if semantic == "metLocation" and SummarySources.memoMigrationTemplates[msgId] == true then
        semantic = "migrationRegion"
      end
      if segment.kind ~= MEMO_BINDING_KINDS[semantic] then
        sourceError("the memo placeholder disagrees with its semantic binding", {
          key = key,
          kind = segment.kind,
          field = segment.field,
        })
      end
      normalized[#normalized + 1] = { kind = semantic }
    end
  end
  if #normalized == 0 then
    sourceError("the memo template carries no segments", { key = key })
  end
  return normalized
end

-- Resolves native map sections to their landmark labels the way the source
-- landmark reader does: normal ids read the normal bank directly, gift
-- and external ids read their own banks, and anything unmapped reads the
-- source out-of-range fallback (external bank message 2). The gift bank
-- keys both maps in native 2000-range source order.
---@param landmarks table<string, { names: string[], list: string[] }>
---@return table<string, unknown>
local function compileLandmarkMaps(landmarks)
  local bases = SummarySources.memoLocationBases
  local normal = assert(landmarks.landmarkNormal, "the landmark closure carries the normal bank")
  local gift = assert(landmarks.landmarkGift, "the landmark closure carries the gift bank")
  local external = assert(landmarks.landmarkExternal, "the landmark closure carries the external bank")
  local wildByLocation = {}
  for position, name in ipairs(normal.names) do
    wildByLocation[bases.normal + position - 1] = name
  end
  local giftByLocation = {}
  for offset, name in ipairs(gift.names) do
    giftByLocation[bases.gift + offset - 1] = name
    wildByLocation[bases.gift + offset - 1] = name
  end
  for offset, name in ipairs(external.names) do
    wildByLocation[bases.external + offset - 1] = name
  end
  local fallback = external.names[3]
  if type(fallback) ~= "string" or fallback == "" then
    sourceError("the external bank carries no out-of-range fallback", {})
  end
  assert(type(fallback) == "string" and fallback ~= "", "missing landmark fallbacks fail above")
  return { wildByLocation = wildByLocation, giftByLocation = giftByLocation, fallback = fallback }
end

-- Resolves the migrated-region wording per origin game through the
-- generated gift landmark bank: each game reads its source arrival
-- region entry, so Diamond/Pearl/Platinum bind the dashes wording and
-- GameCube binds Distant Land. The numeric gift packing stops here;
-- runtime reads the game-keyed mapping only.
---@param landmarkMaps table<string, unknown>
---@return table<string, string>
local function compileMigrationRegions(landmarkMaps)
  local giftByLocation = assert(landmarkMaps.giftByLocation, "the landmark closure carries gift locations")
  assert(type(giftByLocation) == "table", "gift locations are a record")
  local mapping = SummarySources.memoMigrationRegions
  if type(mapping) ~= "table" or next(mapping) == nil then
    sourceError("the migration inventory carries no origin-game mapping", {})
  end
  local regions = {}
  for game, region in pairs(mapping) do
    local location = SummarySources.memoLocations[region]
    if location == nil then
      sourceError("the migration inventory names an unknown region", { game = game, region = region })
    end
    local key = giftByLocation[location]
    if type(key) ~= "string" or key == "" then
      sourceError("the gift bank carries no migration region", { game = game, location = location })
    end
    regions[game] = key
  end
  return regions
end

-- Compiles the ordered memo selection rules: one entry per source
-- condition in source evaluation order, each carrying its semantic
-- key, its selectability, its normalized match predicates, its line
-- placement, and its normalized date template. Closure-only entries
-- travel with the rules for template inheritance but never select.
-- Location classes arrive normalized instead of as packed source ids.
local function compileMemo(summaryText, months, landmarks)
  local namesByMsg = templateNameByMsgId(summaryText.count)
  local compiled = {}
  for _, source in ipairs(SummarySources.memoConditions) do
    local name = namesByMsg[source.template]
    if name == nil then
      sourceError("the memo condition selects no named template", { key = source.key, index = source.template })
    end
    assert(name ~= nil, "missing memo templates fail above")
    local lowered = summaryText.templates[name]
    if lowered == nil then
      sourceError("the memo condition template lowers to no template record", { key = source.key, name = name })
    end
    assert(lowered ~= nil, "missing memo template records fail above")
    local match = { isEgg = source.egg, fateful = source.fateful }
    if source.mine ~= nil then
      match.mine = source.mine
    end
    if source.eggLocation ~= nil then
      match.eggLocation = source.eggLocation
    end
    if source.metLocation ~= nil then
      match.metLocation = source.metLocation
    end
    compiled[#compiled + 1] = {
      key = source.key,
      selectable = source.closure ~= true,
      match = match,
      lines = {
        nature = source.nature,
        date = source.date,
        characteristic = source.characteristic,
        flavor = source.flavor,
        eggWatch = source.eggWatch,
      },
      dateTemplate = { segments = normalizeMemoTemplate(source.key, source.template, lowered) },
    }
  end
  local statNames = { "Hp", "Attack", "Defense", "Speed", "SpAttack", "SpDefense" }
  local characteristics = {}
  for stat = 1, 6 do
    characteristics[stat] = {}
    for mod = 0, 4 do
      characteristics[stat][mod + 1] = "characteristic" .. statNames[stat] .. mod
    end
  end
  local flavorNames = { "flavorSpicy", "flavorDry", "flavorSweet", "flavorBitter", "flavorSour" }
  local flavors = { default = "characteristicBase", byFlavor = flavorNames }
  local eggWatchNames = { "eggWatchSoon", "eggWatchClose", "eggWatchDistant", "eggWatchFar" }
  local eggWatch = { thresholds = SummarySources.memoEggWatch.thresholds, templates = eggWatchNames }
  local monthNames = {}
  for index in ipairs(months) do
    monthNames[index] = "month" .. string.format("%02d", index)
  end
  local giftEggOrigins = {}
  for _, origin in ipairs(SummarySources.memoGiftEggOrigins) do
    giftEggOrigins[#giftEggOrigins + 1] = origin
  end
  local landmarkMaps = compileLandmarkMaps(landmarks)
  return {
    conditions = compiled,
    locations = {
      palPark = SummarySources.memoLocations.palPark,
      linkTrade = SummarySources.memoLocations.linkTrade,
      linkTrade2 = SummarySources.memoLocations.linkTrade2,
      ranger = SummarySources.memoLocations.ranger,
      giftEggOrigins = giftEggOrigins,
    },
    months = monthNames,
    landmarks = landmarkMaps,
    migrationRegions = compileMigrationRegions(landmarkMaps),
    characteristics = characteristics,
    flavors = flavors,
    eggWatch = eggWatch,
  }
end

-- Lowers the pinned type and category icon placement: the icons themselves
-- are the shared move-icons family, so the summary only owns where they sit.
local function compileMoveIconPlacement()
  local geometry = assert(SummarySources.chromeGeometry.moveIcons, "the chrome inventory carries move icon placement")
  local function anchor(point)
    return { x = point.x, y = point.y }
  end
  return {
    infoSingle = anchor(geometry.infoSingle),
    infoPair = { anchor(geometry.infoPair[1]), anchor(geometry.infoPair[2]) },
    moveRowX = geometry.moveRowX,
    moveRowBaseY = geometry.moveRowBaseY,
    moveRowStep = geometry.moveRowStep,
    prospective = anchor(geometry.prospective),
    category = anchor(geometry.category),
    detailTypes = { anchor(geometry.detailTypes[1]), anchor(geometry.detailTypes[2]) },
  }
end

-- Places the open move detail's mon icon and Switch tab stamp. The tab
-- names the stamp visual the compiler already published.
local function compileMoveDetailPanel(visuals)
  local geometry =
    assert(SummarySources.chromeGeometry.moveDetailPanel, "the chrome inventory carries the move detail panel")
  local visual = "stamp" .. geometry.switchTab.stamp
  local pressed = visual .. "Pressed"
  if visuals[visual] == nil or visuals[pressed] == nil then
    sourceError("the Switch tab names an unpublished stamp", { stamp = geometry.switchTab.stamp })
  end
  return {
    monIcon = { x = geometry.monIcon.x, y = geometry.monIcon.y },
    switchTab = {
      visual = visual,
      pressedVisual = pressed,
      origin = { x = geometry.switchTab.origin.x, y = geometry.switchTab.origin.y },
    },
  }
end

-- Rasterizes one Poké Ball sprite per ball item: the shared cell and
-- animation draw each ball's own character and palette member. The
-- visuals land in `visuals` keyed by ball item; the placement records the
-- sprite center and which visual each item key draws.
local function compileBallIcons(archive, sharedArchive, dependencies, assets, visuals)
  local facts = SummarySources.ballIcons
  local cell =
    decode("decodeCell", readMember(sharedArchive, facts.cellMember, "ball-cell", dependencies, "shared"), "ball-cell")
  local animation = decode(
    "decodeAnimation",
    readMember(sharedArchive, facts.animationMember, "ball-animation", dependencies, "shared"),
    "ball-animation"
  )
  local sequence = animation.anims[facts.sequence + 1]
  if sequence == nil then
    sourceError("the ball sprite selects a missing animation sequence", { sequence = facts.sequence })
  end
  local icons = {}
  for ballId = 1, #facts.paletteSlots do
    -- BallToItemId: balls 1..16 map to items 1..16, 17..24 to 492..499.
    local nativeId = ballId <= 16 and ballId or ballId - 17 + 492
    local itemKey = assert(ItemSources.itemKeys[nativeId], "ball items carry semantic keys")
    local role = "ball-" .. itemKey
    local charBytes = readMember(archive, facts.charBase + ballId, role .. "-char", dependencies, "summary")
    local paletteBytes =
      readMember(archive, facts.paletteBase + facts.paletteSlots[ballId], role .. "-palette", dependencies, "summary")
    local rendered = renderChromeFrame(
      decode("decodeChar", charBytes, role .. "-char"),
      decode("decodePalette", paletteBytes, role .. "-palette").colors,
      cell,
      sequence,
      1,
      role
    )
    local name = "ballIcon_" .. itemKey
    local path = SummaryCache.assetDir() .. "/ball-" .. (itemKey:lower():gsub("_", "-")) .. ".g4im"
    assets[path] = RasterEncoder.encode(rendered.width, rendered.height, rendered.pixels)
    local visual = { image = path, width = rendered.width, height = rendered.height }
    if rendered.offset.x ~= 0 or rendered.offset.y ~= 0 then
      visual.offset = { x = rendered.offset.x, y = rendered.offset.y }
    end
    visuals[name] = visual
    icons[itemKey] = name
  end
  return { center = { x = facts.center.x, y = facts.center.y }, icons = icons }
end

-- Rasterizes the six marking shapes in their unset and set states. Visuals
-- land in `visuals`; the placement lists each marking's center and the two
-- visuals it chooses between.
local function compileMarkings(archive, sharedArchive, dependencies, assets, visuals)
  local facts = SummarySources.markings
  local function member(id, role)
    return readMember(sharedArchive, id, role, dependencies, "shared")
  end
  local palette = decode(
    "decodePalette",
    readMember(archive, facts.paletteMember, "marking-palette", dependencies, "summary"),
    "marking-palette"
  )
  local cell = decode("decodeCell", member(facts.cellMember, "marking-cell"), "marking-cell")
  local animation = decode("decodeAnimation", member(facts.animationMember, "marking-animation"), "marking-animation")
  local function render(char, sequenceNo, role, name)
    local sequence = animation.anims[sequenceNo + 1]
    if sequence == nil then
      sourceError(role .. " selects a missing animation sequence", { sequence = sequenceNo })
    end
    local rendered = renderChromeFrame(char, palette.colors, cell, sequence, 1, role)
    local path = SummaryCache.assetDir() .. "/" .. kebabName(name) .. ".g4im"
    assets[path] = RasterEncoder.encode(rendered.width, rendered.height, rendered.pixels)
    local visual = { image = path, width = rendered.width, height = rendered.height }
    if rendered.offset.x ~= 0 or rendered.offset.y ~= 0 then
      visual.offset = { x = rendered.offset.x, y = rendered.offset.y }
    end
    visuals[name] = visual
    return name
  end
  local icons = {}
  for index, charMember in ipairs(facts.charMembers) do
    local role = "marking-" .. index
    local char = decode("decodeChar", member(charMember, role .. "-char"), role .. "-char")
    local center = facts.centers[index]
    icons[index] = {
      center = { x = center.x, y = center.y },
      unset = render(char, facts.unsetSequence, role, "marking" .. index .. "Unset"),
      set = render(char, facts.setSequence, role, "marking" .. index .. "Set"),
    }
  end
  return icons
end

-- Recolors the "Lv." prefix glyph through the dark text ink: the glyph
-- tiles carry foreground and shadow cells over transparency.
local function compileLevelPrefix(fontArchive, ink, dependencies, assets)
  local facts = SummarySources.levelPrefix
  -- The font member may be LZ10-packed; the packed marker is the first byte.
  local bytes = readMember(fontArchive, facts.fontMember, "level-prefix", dependencies, "font")
  if string.byte(bytes, 1) == 0x10 then
    local plain, lzErr = Lz10.decode(bytes)
    if not plain then
      sourceError("the level prefix font does not unpack: " .. Errors.format(lzErr), {})
    end
    bytes = plain
  end
  local font = decode("decodeChar", bytes, "level-prefix")
  if #font.tiles < (facts.tile + facts.tiles) * 32 then
    sourceError("the numeric font carries too few cells for the level prefix", { bytes = #font.tiles })
  end
  local out = {}
  for y = 0, 7 do
    for tile = 0, facts.tiles - 1 do
      for x = 0, 7 do
        local byte = string.byte(font.tiles, (facts.tile + tile) * 32 + y * 4 + math.floor(x / 2) + 1)
        local value = x % 2 == 0 and byte % 16 or math.floor(byte / 16)
        local color = value == 1 and ink.foreground or (value == 2 and ink.shadow or nil)
        if color ~= nil then
          out[#out + 1] = string.char(color.r, color.g, color.b, 255)
        else
          out[#out + 1] = string.char(0, 0, 0, 0)
        end
      end
    end
  end
  local path = SummaryCache.assetDir() .. "/level-prefix.g4im"
  local width = facts.tiles * 8
  assets[path] = RasterEncoder.encode(width, 8, table.concat(out))
  return { image = path, width = width, height = 8 }
end

local function _compile(romFs, catalog, portraitManifest)
  if
    romFs == nil
    or type(romFs.metadata) ~= "function"
    or type(romFs.openNarc) ~= "function"
    or type(romFs.resolvedNarc) ~= "function"
  then
    sourceError("summary compilation requires source metadata and archive reader", {})
  end
  if type(catalog) ~= "table" or type(catalog.species) ~= "table" then
    sourceError("summary compilation requires the mon catalog", {})
  end
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "summary source metadata must carry sha1")
  local dependencies = {
    { name = "assetContract", sha1 = SummaryCache.FORMAT .. ":" .. SummaryCache.SCHEMA },
  }
  local archive = openArchive(romFs, SummarySources.archives.ui.symbol, "summary ui")
  if archive:memberCount() ~= SummarySources.archives.ui.members then
    sourceError("the summary archive carries an unexpected member census", { members = archive:memberCount() })
  end
  local sharedArchive = openArchive(romFs, SummarySources.archives.shared.symbol, "shared graphics")
  local resdatArchive = openArchive(romFs, SummarySources.archives.resdat.symbol, "summary resdat")
  local messageArchive = openArchive(romFs, SummarySources.archives.messages.symbol, "messages")
  local performanceArchive = openArchive(romFs, SummarySources.archives.performance.symbol, "performance")
  local dexArchive = openArchive(romFs, SummarySources.archives.dexOrder.symbol, "dex order")
  local assets = {}
  local groups = compileGroups()
  local windows = compileWindows()
  local backdropVisuals, palette, charMain, charBlocksSub = compileBackgrounds(archive, dependencies, assets)
  local charSub =
    decode("decodeChar", readMember(archive, SummarySources.backgrounds.subChar, "sub-char", dependencies), "sub-char")
  local stampVisuals = compileStamps(archive, charSub, palette.colors, dependencies, assets)
  local ribbonVisuals = compileRibbonArt(sharedArchive, dependencies, assets)
  local barVisuals, bars = compileBars(charMain, charBlocksSub, palette, assets)
  local visuals = {}
  for name, visual in pairs(backdropVisuals) do
    visuals[name] = visual
  end
  for name, visual in pairs(barVisuals) do
    visuals[name] = visual
  end
  for name, visual in pairs(stampVisuals) do
    visuals[name] = visual
  end
  for name, visual in pairs(ribbonVisuals) do
    visuals["ribbonArt_" .. name] = visual
  end
  -- Chrome resources resolve through the summary and shared archives
  -- only: each resource-table entry names its source archive, and the
  -- lookup below binds those archives to their dependency labels.
  local chromeArchives = {
    [HgssArchives.resolve(SummarySources.archives.ui.symbol).narcId] = { handle = archive, label = "summary" },
    [HgssArchives.resolve(SummarySources.archives.shared.symbol).narcId] = {
      handle = sharedArchive,
      label = "shared",
    },
  }
  local sprites = compileChrome(resdatArchive, chromeArchives, dependencies, assets, visuals)
  sprites.moveIcons = compileMoveIconPlacement()
  sprites.moveDetail = compileMoveDetailPanel(visuals)
  sprites.ballIcons = compileBallIcons(archive, sharedArchive, dependencies, assets, visuals)
  sprites.markings = compileMarkings(archive, sharedArchive, dependencies, assets, visuals)
  local summaryText = compileSummaryText(messageArchive, dependencies)
  local moveNoneLabel = compileMoveNoneText(messageArchive, dependencies)
  local ribbonLabels = compileRibbonText(messageArchive, dependencies)
  local months = compileMonthText(messageArchive, dependencies)
  local landmarks = compileLandmarkText(messageArchive, dependencies)
  local labels = {}
  for name, value in pairs(summaryText.labels) do
    labels[name] = value
  end
  labels.moveNone = moveNoneLabel
  for name, value in pairs(ribbonLabels) do
    labels[name] = value
  end
  for index, value in ipairs(months) do
    labels["month" .. string.format("%02d", index)] = value
  end
  for _, group in ipairs({ "landmarkNormal", "landmarkGift", "landmarkExternal" }) do
    local records = landmarks[group]
    for position, value in ipairs(records.list) do
      labels[records.names[position]] = value
    end
  end
  local text = { labels = labels, templates = summaryText.templates, roles = compileTextRoles(palette, windows) }
  local fontArchive = openArchive(romFs, SummarySources.archives.font.symbol, "font")
  visuals.levelPrefix = compileLevelPrefix(fontArchive, text.roles.dark, dependencies, assets)
  local palettes = { banks = {} }
  for bank = 0, 15 do
    local colors = {}
    for index = 1, 16 do
      local color = palette.colors[bank * 16 + index]
      colors[#colors + 1] = { r = color.r, g = color.g, b = color.b, a = 255 }
    end
    palettes.banks["bg" .. bank] = colors
  end
  local pictures, usedPrograms = compilePictures(romFs, catalog, portraitManifest, dependencies, assets)
  local ribbons = compileRibbons(ribbonVisuals, ribbonLabels)
  local performance = compilePerformance(performanceArchive, catalog, dependencies)
  local dexNumbers = compileDexNumbers(dexArchive, catalog, dependencies)
  local memo = compileMemo(summaryText, months, landmarks)
  local manifest = {
    schema = SummaryAssetSchema.SCHEMA,
    paneSize = { width = SummaryAssetSchema.PANE_WIDTH, height = SummaryAssetSchema.PANE_HEIGHT },
    groups = groups,
    windows = windows,
    visuals = visuals,
    sprites = sprites,
    hitboxes = { touch = compileTouch() },
    text = text,
    palettes = palettes,
    bars = bars,
    pictures = pictures,
    ribbons = ribbons,
    performance = performance,
    dexNumbers = dexNumbers,
    memo = memo,
    -- Sounds stay empty by calibration: the overlay resolves sound
    -- effects at its state call sites and no generated-family consumer
    -- reads this section (see SummarySources.absences). The closed key
    -- and its shape validator remain so a future populated section
    -- validates.
    sounds = {},
    transitions = compileTransitions(),
  }
  local ok, err = pcall(SummaryAssetSchema.assertManifest, manifest)
  if not ok then
    sourceError("compiled summary manifest is invalid: " .. Errors.format(err), {})
  end
  local dependencyRecord = {
    cacheFormat = SummaryCache.FORMAT,
    schema = SummaryCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    source = SummarySources.provenance,
    selection = SummarySources,
    dependencies = dependencies,
    closure = { programs = usedPrograms },
  }
  return {
    marker = SummaryCache.marker(metadata.sha1, Hashing.hashLua(dependencyRecord)),
    manifest = manifest,
    dependencies = dependencyRecord,
    assets = assets,
  }
end

---@param romFs RomFs
---@param catalog table<string, unknown>
---@param portraitManifest table<string, unknown>
---@return table<string, unknown>|nil bundle
---@return Errors.Error?
function SummaryAssetCompiler.compile(romFs, catalog, portraitManifest)
  assert(romFs and romFs.read and romFs.openNarc and romFs.resolvedNarc, "compile requires a RomFs-shaped object")
  local ok, result = xpcall(function()
    return _compile(romFs, catalog, portraitManifest)
  end, function(e)
    if Errors.is(e) then
      return e
    end
    return { raw = e, trace = debug.traceback("", 2) }
  end)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  if type(result) == "table" and result.trace then
    error(result.raw, 0)
  end
  error(result, 0)
end

return SummaryAssetCompiler
