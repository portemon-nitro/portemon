-- Specialized walker compiler: reads the curated overlay course table,
-- route motif payloads, and walker icon archive from the cartridge, runs
-- the ordinary course-text recipe through the shared message executor,
-- and publishes the semantic walker catalog through the generated-cache
-- lifecycle. The walker's 2bpp column payloads do not fit the ordinary
-- G2D recipe vocabulary, so their bitplane decoding stays local to this
-- leaf; no runtime package ever reads a NARC or overlay.

local Errors = require("libs.errors.src.Errors")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local Hashing = require("romdump.src.digest.Hashing")
local LegacyUiAssets = require("romdump.src.digest.ui.LegacyUiAssets")
local Lz10 = require("romdump.src.digest.Lz10")
local Lz11 = require("romdump.src.digest.Lz11")
local Narc = require("libs.nds.src.nitro.Narc")
local MonCache = require("libs.assets.src.MonCache")
local MonPresentationCompiler = require("romdump.src.digest.mons.MonPresentationCompiler")
local ItemSources = require("romdump.src.config.ItemSources")
local MonCatalogCompiler = require("romdump.src.digest.mons.MonCatalogCompiler")
local MonSources = require("romdump.src.config.MonSources")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local PokewalkerLcdCompiler = require("romdump.src.build.PokewalkerLcdCompiler")
local PokewalkerRecipe = require("romdump.src.build.recipes.Pokewalker")
local PokewalkerSources = require("romdump.src.config.PokewalkerSources")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local UiAssetHelpers = require("romdump.src.digest.ui.UiAssetHelpers")

-- Shape of one PokewalkerSources entry (the config directory is outside
-- the LuaLS workspace, so the class is declared with its consumer).
---@class PokewalkerSourceEntry
---@field overlayCpu string
---@field overlayId integer
---@field courseTableAddress integer overlay RAM address of the first course record
---@field courseRecordStride integer bytes per course record
---@field courseRecordCount integer total records including event rows
---@field routeImageTableAddress integer overlay RAM address of the first route image pointer
---@field routeImageCount integer
---@field routeImageBytes integer bytes per route image payload
---@field routeImageWidth integer
---@field routeImageHeight integer
---@field walkerIconSymbol string
---@field walkerIconMemberCount integer
---@field walkerIconWidth integer
---@field walkerIconHeight integer
---@field walkerIconFrames integer
---@field walkerIconFrameBytes integer bytes per icon frame after decompression
---@field walkerIconPayloadBytes integer bytes per icon member after decompression
---@field messageArchiveAlias string
---@field messageBank integer zero-based message member id
---@field courseNameMessageBase integer first ordinary course name message id
---@field courseDescriptionMessageBase integer first ordinary course description message id
---@field walkerIconFrameTicks integer nominal ticks per compiled walker icon frame; the payload carries no timing
---@field lcdRasters { key: string, address: integer, width: integer, height: integer }[] fixed LCD raster sources
---@field lcdMasks { key: string, address: integer?, zeroColumns: boolean? }[] fixed LCD mask sources
---@field walkerFontSymbol string
---@field walkerFontMemberId integer
---@field scorePointerTableAddress integer
---@field scoreSizeTableAddress integer
---@field scoreCount integer

---@class PokewalkerAssets
local PokewalkerAssets = {}

PokewalkerAssets.ERROR = {
  SOURCE_INVALID = "POKEWALKER_SOURCE_INVALID",
  SOURCE_UNSUPPORTED = "POKEWALKER_SOURCE_UNSUPPORTED",
  BUNDLE_INVALID = "POKEWALKER_CACHE_BUNDLE_INVALID",
}

-- Walker LCD shades for the four 2bpp color indices, darkest first in
-- source terms: index 0 is the light LCD ground, 3 the darkest ink.
local OPAQUE_SHADES = { 255, 190, 118, 36 }
local ICON_SHADES = { 0, 190, 118, 36 }

---@param message string
---@param context Errors.Context?
local function sourceError(message, context)
  error(Errors.new(PokewalkerAssets.ERROR.SOURCE_INVALID, "walker " .. message, context or {}), 0)
end

-- Decompresses one NARC member when it carries Nintendo LZ framing;
-- already-plain members pass through unchanged.
---@param bytes string
---@param label string
---@return string decompressed member bytes
local function decompressMember(bytes, label)
  assert(type(bytes) == "string", "walker member decompression requires bytes")
  local kind = Narc.detectCompression(bytes)
  if kind == "lz10" then
    local decoded, err = Lz10.decode(bytes)
    if decoded == nil then
      sourceError("member " .. label .. " does not decompress: " .. tostring(err and err.message or err), {})
    end
    return assert(decoded)
  end
  if kind == "lz11" then
    local decoded, err = Lz11.decode(bytes)
    if decoded == nil then
      sourceError("member " .. label .. " does not decompress: " .. tostring(err and err.message or err), {})
    end
    return assert(decoded)
  end
  return bytes
end

-- Decodes one walker 2bpp column frame: bytes are stored per 8-pixel row
-- band, two bytes per column (high plane ahead of low plane, the
-- layout the pinned decomp picture reader uses), so the byte offset of
-- pixel (x, y) is band * width * 2 + x * 2 with the row bit selecting
-- inside both plane bytes.
---@param bytes string
---@param offset integer zero-based frame offset
---@param width integer
---@param height integer
---@param shades integer[] four gray shades by color index; index 0 shade 0 means transparent
---@param label string
---@return { width: integer, height: integer, pixels: string }
local function decodeColumnFrame(bytes, offset, width, height, shades, label)
  local indices = PokewalkerLcdCompiler.decodeColumnIndices(bytes, offset, width, height, label, sourceError)
  local out = {}
  for index = 1, #indices do
    local color = string.byte(indices, index)
    local shade = shades[color + 1]
    assert(shade ~= nil, label .. " color index is in range")
    local alpha = 255
    if color == 0 and shade == 0 then
      alpha = 0
    end
    out[#out + 1] = string.char(shade, shade, shade, alpha)
  end
  return { width = width, height = height, pixels = table.concat(out) }
end

-- Decodes one decompressed walker icon member into its animation frames.
---@param payload string
---@param sources PokewalkerSourceEntry
---@param label string
---@return table[] frames with width, height, and RGBA pixels
local function decodeWalkerIcon(payload, sources, label)
  if #payload ~= sources.walkerIconPayloadBytes then
    sourceError(label .. " payload length is not the walker icon size", { size = #payload })
  end
  local frames = {}
  for frame = 0, sources.walkerIconFrames - 1 do
    frames[frame + 1] = decodeColumnFrame(
      payload,
      frame * sources.walkerIconFrameBytes,
      sources.walkerIconWidth,
      sources.walkerIconHeight,
      ICON_SHADES,
      label
    )
  end
  return frames
end

-- Decodes one route motif payload into an opaque scene raster.
---@param payload string exactly one route image payload
---@param sources PokewalkerSourceEntry
---@param label string
---@return { width: integer, height: integer, pixels: string }
local function decodeRouteImage(payload, sources, label)
  if #payload ~= sources.routeImageBytes then
    sourceError(label .. " payload length is not the route image size", { size = #payload })
  end
  return decodeColumnFrame(payload, 0, sources.routeImageWidth, sources.routeImageHeight, OPAQUE_SHADES, label)
end

---@param bytes string
---@param offset integer zero-based byte offset
---@return integer unsigned 32-bit little-endian word
local function readU32(bytes, offset)
  local b1, b2, b3, b4 = string.byte(bytes, offset + 1, offset + 4)
  return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

---@param bytes string
---@param offset integer zero-based byte offset
---@return integer unsigned 16-bit little-endian word
local function readU16(bytes, offset)
  local low, high = string.byte(bytes, offset + 1, offset + 2)
  return low + high * 256
end

-- Reads the overlay course records in full: watt threshold, route motif
-- index, six encounter rows, ten item rows, and three advantage type
-- ids per 192-byte record, rejecting tables that run outside the
-- loaded overlay image. Encounter row layout is species u16, level u16,
-- held item u16, form u8, gender u8, four move u16s, steps u16, chance
-- u16; item rows are item u16, steps u16, chance u16.
---@param overlayBytes string decompressed overlay image
---@param ramAddress integer load address the cartridge overlay table reports
---@param sources PokewalkerSourceEntry
---@return table[] rows with raw course fields
local function decodeCourseTable(overlayBytes, ramAddress, sources)
  local base = sources.courseTableAddress - ramAddress
  local span = sources.courseRecordStride * sources.courseRecordCount
  if base < 0 or base + span > #overlayBytes then
    sourceError("course table lies outside the overlay image", { offset = base, span = span })
  end
  local rows = {}
  for index = 0, sources.courseRecordCount - 1 do
    local record = base + index * sources.courseRecordStride
    local encounters = {}
    for encounterIndex = 0, 5 do
      local row = record + 8 + 20 * encounterIndex
      local moves = {}
      for moveIndex = 0, 3 do
        moves[moveIndex + 1] = readU16(overlayBytes, row + 8 + 2 * moveIndex)
      end
      encounters[encounterIndex + 1] = {
        speciesId = readU16(overlayBytes, row),
        level = readU16(overlayBytes, row + 2),
        heldItemId = readU16(overlayBytes, row + 4),
        form = string.byte(overlayBytes, row + 7),
        genderByte = string.byte(overlayBytes, row + 8),
        moveIds = moves,
        minimumSteps = readU16(overlayBytes, row + 16),
        chance = readU16(overlayBytes, row + 18),
      }
    end
    local items = {}
    for itemIndex = 0, 9 do
      local row = record + 128 + 6 * itemIndex
      items[itemIndex + 1] = {
        itemId = readU16(overlayBytes, row),
        minimumSteps = readU16(overlayBytes, row + 2),
        chance = readU16(overlayBytes, row + 4),
      }
    end
    rows[index + 1] = {
      wattsRequired = readU32(overlayBytes, record),
      routeImageId = readU32(overlayBytes, record + 4),
      encounters = encounters,
      items = items,
      advantageTypeIds = {
        string.byte(overlayBytes, record + 189),
        string.byte(overlayBytes, record + 190),
        string.byte(overlayBytes, record + 191),
      },
    }
  end
  return rows
end

-- Resolves the route motif payloads through the overlay pointer table,
-- rejecting pointers that leave the loaded overlay image.
---@param overlayBytes string decompressed overlay image
---@param ramAddress integer load address the cartridge overlay table reports
---@param sources PokewalkerSourceEntry
---@return string[] payloads in route image order
local function decodeRouteImages(overlayBytes, ramAddress, sources)
  local base = sources.routeImageTableAddress - ramAddress
  local payloads = {}
  for index = 0, sources.routeImageCount - 1 do
    local pointerOffset = base + index * 4
    if pointerOffset < 0 or pointerOffset + 4 > #overlayBytes then
      sourceError("route image pointer lies outside the overlay image", { index = index })
    end
    local target = readU32(overlayBytes, pointerOffset) - ramAddress
    if target < 0 or target + sources.routeImageBytes > #overlayBytes then
      sourceError("route image payload lies outside the overlay image", { index = index })
    end
    payloads[index + 1] = overlayBytes:sub(target + 1, target + sources.routeImageBytes)
  end
  return payloads
end

---@param text string rendered message text
---@return string single-line label text
local function labelText(text)
  local cleaned = (text:gsub("\r\n", "\n"):gsub("[\r\f]", "\n"))
  cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
  cleaned = cleaned:gsub("%s*\n%s*", " ")
  return cleaned
end

-- The route gender byte feeds the caught-mon personality builder as
-- MON_MALE (0) unless it is 1, which selects MON_FEMALE; byte 2 is the
-- genderless mon gender. Any other byte has no personal-data meaning
-- and fails the source.
local GENDER_KEYS = { [0] = "male", [1] = "female", [2] = "genderless" }

-- Opens the personal archive once and resolves the personal flip bit
-- (BASE_FLIP) per species/form member, the bit the upload assembler
-- copies into each picked route mon's canFlip slot. That bit is the
-- value the accessory battle renderer reads as its fixed-facing flag
-- and mirrors the opponent exactly when it is zero, so the published
-- boolean is the flip bit itself, never inverted.
---@param romFs RomFs
---@return fun(speciesId: integer, form: integer, where: string): boolean
local function flipLookup(romFs)
  local archive, archiveErr = romFs:openNarc("personal")
  if archive == nil then
    sourceError("personal archive is unreadable: " .. tostring(archiveErr), {})
  end
  assert(archive ~= nil)
  local cache = {}
  local function lookupFlip(speciesId, form, where)
    local memberId = MonSources.resolvePersonalMember(speciesId, form)
    local cached = cache[memberId]
    if cached ~= nil then
      return cached
    end
    local member, memberErr = archive:readMember(memberId)
    if member == nil then
      sourceError(where .. " personal member is unreadable: " .. tostring(memberErr), { memberId = memberId })
    end
    local personal, personalErr = MonCatalogCompiler.decodePersonal(assert(member), {
      archive = "personal",
      memberId = memberId,
    })
    if personal == nil then
      sourceError(
        where .. " personal member does not decode: " .. tostring(personalErr and personalErr.message or personalErr),
        { memberId = memberId }
      )
    end
    local flip = assert(personal).flip == true
    cache[memberId] = flip
    return flip
  end
  return lookupFlip
end

---@param romFs RomFs
---@return table<string, unknown>
local function compileBundle(romFs)
  local versionId = romFs:version()
  assert(type(versionId) == "string", "walker compilation requires a cartridge version")
  local sources, reason = PokewalkerSources.forVersion(versionId)
  if sources == nil then
    error(
      Errors.new(
        PokewalkerAssets.ERROR.SOURCE_UNSUPPORTED,
        "walker assets are unsupported for version " .. versionId .. ": " .. tostring(reason),
        { version = versionId }
      ),
      0
    )
  end
  assert(sources ~= nil)
  local metadata = romFs:metadata()
  assert(type(metadata) == "table" and type(metadata.sha1) == "string", "walker source metadata must carry sha1")

  local overlayBytes, overlayInfo = romFs:readOverlay(sources.overlayCpu, sources.overlayId)
  if overlayBytes == nil then
    sourceError("overlay " .. sources.overlayId .. " is unreadable: " .. tostring(overlayInfo), {})
  end
  assert(overlayInfo ~= nil)
  local ramAddress = overlayInfo.ramAddress
  local rows = decodeCourseTable(overlayBytes, ramAddress, sources)
  local routePayloads = decodeRouteImages(overlayBytes, ramAddress, sources)
  local lcd, scores, lcdProvenance =
    PokewalkerLcdCompiler.compile(overlayBytes, ramAddress, sources, romFs, sourceError)
  local personalFlip = flipLookup(romFs)

  local assets = {}
  local dependencies = {
    {
      name = "overlay:" .. sources.overlayId,
      role = "walker-course-table",
      sha1 = Hashing.sha1hex(
        overlayBytes:sub(
          sources.courseTableAddress - ramAddress + 1,
          sources.courseTableAddress - ramAddress + sources.courseRecordStride * sources.courseRecordCount
        )
      ),
    },
  }

  local executor = LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  local results = executor:run(PokewalkerRecipe.descriptors(versionId, sources))
  local tokensByMessageId = PokewalkerRecipe.assemble(results)

  local assetDir = PokewalkerCache.assetDir()
  local routeScenePaths = {}
  local courses = {}
  local previousWatts = -1
  for courseId = 0, sources.courseRecordCount - 1 do
    local row = rows[courseId + 1]
    assert(row ~= nil, "course row exists")
    if row.routeImageId < 1 or row.routeImageId > sources.routeImageCount then
      sourceError("course route image index is out of range", { courseId = courseId })
    end
    local nameTokens = tokensByMessageId[sources.courseNameMessageBase + courseId]
    local descriptionTokens = tokensByMessageId[sources.courseDescriptionMessageBase + courseId]
    assert(nameTokens ~= nil and descriptionTokens ~= nil, "course text resolves")
    local name = labelText(FieldMessageText.tokensToText(nameTokens))
    local description = labelText(FieldMessageText.tokensToText(descriptionTokens))
    if name == "" or description == "" then
      sourceError("course text is empty", { courseId = courseId })
    end
    if courseId < 20 then
      if row.wattsRequired < previousWatts then
        sourceError("ordinary course thresholds decrease", { courseId = courseId })
      end
      previousWatts = row.wattsRequired
    end
    -- Only eight motif payloads exist: compile each unique route image
    -- once and bind every course naming it to the one scene path.
    local scenePath = routeScenePaths[row.routeImageId]
    if scenePath == nil then
      local scene =
        decodeRouteImage(assert(routePayloads[row.routeImageId]), sources, "route image " .. row.routeImageId)
      scenePath = assetDir .. "/route-motif-" .. row.routeImageId .. "-scene.g4im"
      assets[scenePath] = RasterEncoder.encode(scene.width, scene.height, scene.pixels)
      routeScenePaths[row.routeImageId] = scenePath
    end
    local encounters = {}
    for encounterIndex, raw in ipairs(row.encounters) do
      local where = "course " .. courseId .. " encounter " .. encounterIndex
      local speciesKey = MonSources.speciesKeys[raw.speciesId]
      if raw.speciesId < 1 or speciesKey == nil or speciesKey == "NONE" then
        sourceError(where .. " species is not in the catalog", { speciesId = raw.speciesId })
      end
      if raw.level < 1 or raw.level > 100 then
        sourceError(where .. " level is out of range", { level = raw.level })
      end
      local formValid = false
      for _, runtimeForm in ipairs(MonSources.runtimeForms(raw.speciesId)) do
        if runtimeForm == raw.form then
          formValid = true
        end
      end
      if not formValid then
        sourceError(where .. " form does not exist for its species", { form = raw.form })
      end
      local gender = GENDER_KEYS[raw.genderByte]
      if gender == nil then
        sourceError(where .. " gender byte has no meaning", { gender = raw.genderByte })
      end
      local heldItem = false
      if raw.heldItemId ~= 0 then
        heldItem = ItemSources.itemKeys[raw.heldItemId]
        if heldItem == nil or heldItem == "NONE" then
          sourceError(where .. " held item is not in the catalog", { itemId = raw.heldItemId })
        end
      end
      local moves = {}
      for moveIndex, moveId in ipairs(raw.moveIds) do
        if moveId == 0 then
          moves[moveIndex] = false
        else
          local moveKey = MonSources.moveKeys[moveId]
          if moveKey == nil or moveKey == "NONE" then
            sourceError(where .. " move is not in the catalog", { moveId = moveId })
          end
          moves[moveIndex] = moveKey
        end
      end
      if raw.chance > 100 then
        sourceError(where .. " chance is out of range", { chance = raw.chance })
      end
      encounters[encounterIndex] = {
        species = speciesKey,
        level = raw.level,
        form = raw.form,
        gender = gender,
        heldItem = heldItem,
        moves = moves,
        minimumSteps = raw.minimumSteps,
        chance = raw.chance,
        fixedFacing = personalFlip(raw.speciesId, raw.form, where),
      }
    end
    local items = {}
    for itemIndex, raw in ipairs(row.items) do
      local where = "course " .. courseId .. " item " .. itemIndex
      local itemKey = ItemSources.itemKeys[raw.itemId]
      if raw.itemId < 1 or itemKey == nil or itemKey == "NONE" then
        sourceError(where .. " item is not in the catalog", { itemId = raw.itemId })
      end
      if raw.chance > 100 then
        sourceError(where .. " chance is out of range", { chance = raw.chance })
      end
      items[itemIndex] = { item = itemKey, minimumSteps = raw.minimumSteps, chance = raw.chance }
    end
    local advantageTypes = {}
    for typeIndex, typeId in ipairs(row.advantageTypeIds) do
      local typeKey = MonSources.typeKeys[typeId]
      if typeKey == nil then
        sourceError("course " .. courseId .. " advantage type is not in the catalog", { typeId = typeId })
      end
      advantageTypes[typeIndex] = typeKey
    end
    courses[courseId] = {
      id = courseId,
      name = name,
      description = description,
      requiredWatts = row.wattsRequired,
      scene = scenePath,
      encounters = encounters,
      items = items,
      advantageTypes = advantageTypes,
    }
  end

  local iconArchive, iconErr = romFs:openNarc(sources.walkerIconSymbol)
  if iconArchive == nil then
    sourceError("walker icon archive is unreadable: " .. tostring(iconErr), {})
  end
  assert(iconArchive ~= nil)
  if iconArchive:memberCount() ~= sources.walkerIconMemberCount then
    sourceError("walker icon archive member count does not match the census", {
      count = iconArchive:memberCount(),
    })
  end
  -- Every archive member is decoded and size-checked, but the manifest
  -- keys records by the canonical icon selector a mon resolves to, never
  -- by member position: selector -> retail icon NAIX (the shared mon
  -- icon catalog) -> walker member NAIX - 7. Selectors sharing one NAIX
  -- (every egg but Manaphy's, forms the retail icon does not separate)
  -- share that member's frame records and images.
  local WALKER_ICON_NAIX_OFFSET = 7
  -- Selector -> member resolution is pure catalog math, so the referenced
  -- set is known before the single decode pass: every member is decoded
  -- and size-validated once, and only referenced members encode again
  -- (never re-read or re-decompressed a second time).
  local selectorMembers = {}
  local referencedMembers = {}
  local function addSelectorMember(selector, memberId, naix, palette)
    selectorMembers[#selectorMembers + 1] = { selector = selector, memberId = memberId, naix = naix, palette = palette }
    referencedMembers[memberId] = true
  end
  for speciesId = 0, MonSources.MAX_SPECIES do
    local speciesKey = assert(MonSources.speciesKeys[speciesId], "walker icons name every catalog species")
    for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
      addSelectorMember(
        MonCache.iconSelector(speciesKey, form, false),
        MonSources.iconNaix(speciesId, false, form) - WALKER_ICON_NAIX_OFFSET,
        MonSources.iconNaix(speciesId, false, form),
        MonSources.iconPalette(speciesId, form, false)
      )
    end
    if speciesId >= 1 then
      addSelectorMember(
        MonCache.iconSelector(speciesKey, 0, true),
        MonSources.iconNaix(speciesId, true, 0) - WALKER_ICON_NAIX_OFFSET,
        MonSources.iconNaix(speciesId, true, 0),
        MonSources.iconPalette(speciesId, 0, true)
      )
    end
  end
  -- The retail baseline for mod-aware selection: the canonical hash of
  -- the ORIGINAL ordinary icon (same raster the effective icon provider
  -- decodes), keyed per selector. The runtime compares the effective
  -- icon against it; a mismatch takes the converted-icon path.
  local fingerprintSelections = {}
  local fingerprintSeen = {}
  for _, resolved in ipairs(selectorMembers) do
    local key = resolved.naix .. ":" .. resolved.palette
    if fingerprintSeen[key] ~= true then
      fingerprintSeen[key] = true
      fingerprintSelections[#fingerprintSelections + 1] = { naix = resolved.naix, palette = resolved.palette }
    end
  end
  local iconFingerprints, fingerprintErr = MonPresentationCompiler.iconFingerprints(romFs, fingerprintSelections)
  if iconFingerprints == nil then
    sourceError(
      "ordinary icon fingerprints are unreadable: "
        .. tostring(fingerprintErr and fingerprintErr.message or fingerprintErr),
      {}
    )
  end
  local frameRecordsByMember = {}
  for memberId = 0, sources.walkerIconMemberCount - 1 do
    local member, memberErr = iconArchive:readMember(memberId)
    if member == nil then
      sourceError("walker icon member is unreadable: " .. tostring(memberErr), { memberId = memberId })
    end
    local payload = decompressMember(assert(member), "icon member " .. memberId)
    local frames = decodeWalkerIcon(payload, sources, "walker icon member " .. memberId)
    if referencedMembers[memberId] == true then
      local frameRecords = {}
      for frameIndex, frame in ipairs(frames) do
        local encoded = RasterEncoder.encode(frame.width, frame.height, frame.pixels)
        local digest = Hashing.sha1hex(encoded):sub(1, 16)
        local path = assetDir .. "/walker-icon-" .. digest .. "-" .. (frameIndex - 1) .. ".g4im"
        assets[path] = encoded
        frameRecords[frameIndex] = {
          image = path,
          width = frame.width,
          height = frame.height,
          durationTicks = sources.walkerIconFrameTicks,
        }
      end
      frameRecordsByMember[memberId] = frameRecords
    end
  end
  local walkerIcons = {}
  local seenSelectors = {}
  for _, resolved in ipairs(selectorMembers) do
    local selector, memberId = resolved.selector, resolved.memberId
    assert(seenSelectors[selector] ~= true, "walker icon selector repeats: " .. selector)
    seenSelectors[selector] = true
    if memberId < 0 or memberId >= sources.walkerIconMemberCount then
      sourceError("walker icon selector resolves outside the archive", { selector = selector, memberId = memberId })
    end
    local fingerprintKey = resolved.naix .. ":" .. resolved.palette
    local fingerprints = assert(iconFingerprints, "ordinary icon fingerprints are available")
    walkerIcons[#walkerIcons + 1] = {
      selector = selector,
      iconFingerprint = assert(fingerprints[fingerprintKey], "ordinary icon fingerprint exists for " .. selector),
      frames = assert(frameRecordsByMember[memberId]),
    }
  end
  table.sort(walkerIcons, function(left, right)
    return left.selector < right.selector
  end)

  local manifest = {
    schema = PokewalkerCache.SCHEMA,
    courses = courses,
    walkerIcons = walkerIcons,
    lcd = lcd,
    scores = scores,
  }
  local ok, validation = pcall(PokewalkerCache.assertManifest, manifest)
  if not ok then
    sourceError("compiled walker manifest is invalid: " .. tostring(validation), {})
  end

  local provenance = {
    cacheFormat = PokewalkerCache.FORMAT,
    schema = PokewalkerCache.SCHEMA,
    versionRomSha1 = metadata.sha1,
    versionId = versionId,
    overlay = {
      cpu = sources.overlayCpu,
      overlayId = sources.overlayId,
      fileId = overlayInfo.fileId,
      path = overlayInfo.path,
      ramAddress = ramAddress,
    },
    courseTableAddress = sources.courseTableAddress,
    routeImageTableAddress = sources.routeImageTableAddress,
    walkerIconArchive = sources.walkerIconSymbol,
    walkerIconBaseline = "ordinary-icon-raster-v1",
    walkerIconMemberCount = sources.walkerIconMemberCount,
    walkerIconFrameTicks = sources.walkerIconFrameTicks,
    messageBank = sources.messageBank,
    lcd = lcdProvenance,
    dependencies = dependencies,
  }
  return {
    marker = PokewalkerCache.marker(metadata.sha1, Hashing.hashLua(provenance)),
    manifest = manifest,
    courses = courses,
    assets = assets,
    dependencies = provenance,
    provenance = provenance,
  }
end

---@param romFs RomFs
---@return table<string, unknown>? bundle
---@return Errors.Error?
function PokewalkerAssets.compile(romFs)
  return UiAssetHelpers.compileWithGuard(compileBundle, romFs)
end

---@param marker unknown
---@return boolean
local function markerShapeValid(marker)
  if type(marker) ~= "string" then
    return false
  end
  local format, sha, depHash = marker:match("^([^:]+):([^:]+):([^:]+)$")
  return format == PokewalkerCache.FORMAT
    and type(sha) == "string"
    and sha ~= ""
    and type(depHash) == "string"
    and depHash ~= ""
end

---@param bundle table<string, unknown>
local function validateBundle(bundle)
  if type(bundle) ~= "table" or not markerShapeValid(bundle.marker) then
    error(Errors.new(PokewalkerAssets.ERROR.BUNDLE_INVALID, "walker bundle carries no valid marker", {}), 0)
  end
  if type(bundle.manifest) ~= "table" or type(bundle.assets) ~= "table" then
    error(Errors.new(PokewalkerAssets.ERROR.BUNDLE_INVALID, "walker bundle carries no manifest payload", {}), 0)
  end
  if type(bundle.dependencies) ~= "table" then
    error(Errors.new(PokewalkerAssets.ERROR.BUNDLE_INVALID, "walker bundle carries no dependency record", {}), 0)
  end
  if
    bundle.dependencies.cacheFormat ~= PokewalkerCache.FORMAT
    or bundle.dependencies.schema ~= PokewalkerCache.SCHEMA
  then
    error(
      Errors.new(PokewalkerAssets.ERROR.BUNDLE_INVALID, "walker bundle dependencies identify the wrong cache", {}),
      0
    )
  end
  local ok, err = pcall(PokewalkerCache.assertManifest, bundle.manifest)
  if not ok then
    error(Errors.new(PokewalkerAssets.ERROR.BUNDLE_INVALID, "walker manifest is invalid: " .. tostring(err), {}), 0)
  end
  for _, path in ipairs(PokewalkerCache.referencedPaths(bundle.manifest)) do
    if bundle.assets[path] == nil then
      error(
        Errors.new(
          PokewalkerAssets.ERROR.BUNDLE_INVALID,
          "walker bundle is missing referenced asset " .. path,
          { path = path }
        ),
        0
      )
    end
  end
end

---@param stage table<string, unknown>
---@param bundle table<string, unknown>
local function stageBundle(stage, bundle)
  for _, path in ipairs(PokewalkerCache.referencedPaths(bundle.manifest)) do
    stage:write(path, bundle.assets[path])
  end
  stage:writeLua(PokewalkerCache.provenancePath(), bundle.dependencies)
  stage:writeLua(PokewalkerCache.manifestPath(), bundle.manifest)
  local dependencies = stage:loadLua(PokewalkerCache.provenancePath())
  if
    type(dependencies) ~= "table"
    or dependencies.cacheFormat ~= PokewalkerCache.FORMAT
    or dependencies.schema ~= PokewalkerCache.SCHEMA
  then
    error(Errors.new(PokewalkerAssets.ERROR.BUNDLE_INVALID, "walker dependencies readback is invalid", {}), 0)
  end
  local manifest = stage:loadLua(PokewalkerCache.manifestPath())
  local ok, err = pcall(PokewalkerCache.assertManifest, manifest)
  if not ok then
    error(
      Errors.new(PokewalkerAssets.ERROR.BUNDLE_INVALID, "walker manifest readback is invalid: " .. tostring(err), {}),
      0
    )
  end
  stage:write(PokewalkerCache.markerPath(), bundle.marker)
end

---@param artifact table<string, unknown>
---@param bundle table<string, unknown>
---@return string
function PokewalkerAssets.stage(artifact, bundle)
  assert(artifact and artifact.write, "walker staging requires a PreparedArtifact")
  validateBundle(bundle)
  artifact:addOwnedRoot(PokewalkerCache.assetDir())
  artifact:addOwnedRoot(PokewalkerCache.dir())
  stageBundle(artifact, bundle)
  return bundle.marker
end

return PokewalkerAssets
