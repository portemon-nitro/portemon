-- Pokewalker catalog recipe: Lua-owned composition over generic
-- operations. Overlay tables and LCD/score spans arrive as bounded
-- overlay-word reads, route motifs and walker icons as generic
-- column-frame extractions, course text as message entries, and the
-- walker font glyphs as a values fact decoded by the shared field
-- font decoder. Finalize interprets the course records, LCD column
-- indices, note scores, and icon selectors into the semantic catalog
-- (the former specialized walker compiler's composition, now seated
-- at the recipe boundary).

local PokewalkerSources = require("romdump.src.config.PokewalkerSources")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local HgssArchives = require("romdump.src.config.HgssArchives")
local MonSources = require("romdump.src.config.MonSources")
local ItemSources = require("romdump.src.config.ItemSources")
local MonCache = require("libs.assets.src.MonCache")
local FieldMessages = require("romdump.src.config.FieldMessages")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local FieldFontDecoder = require("romdump.src.build.recipes.support.FieldFontDecoder")
local Hashing = require("romdump.src.build.Hashing")
local charmap = require("romdump.src.catalog.hgss.charmap")

local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap

local Pokewalker = {}

local OPAQUE_SHADES = { 255, 190, 118, 36 }
local ICON_SHADES = { 0, 190, 118, 36 }
local FLIP_CHUNK = 90

local function sourceEntry(version)
  local sources, reason = PokewalkerSources.forVersion(version.id)
  assert(sources ~= nil, "walker assets are unsupported for version " .. version.id .. ": " .. tostring(reason))
  return sources
end

local function wordsBytes(words)
  local parts = {}
  for _, word in ipairs(words) do
    parts[#parts + 1] = string.char(word % 256, math.floor(word / 256) % 256)
  end
  return table.concat(parts)
end

-- Selector -> walker icon member resolution (pure catalog math): the
-- retail icon NAIX minus seven, per the decomp icon selections.
local WALKER_ICON_NAIX_OFFSET = 7

local function referencedPersonalMembers()
  local seen = {}
  for speciesId = 0, MonSources.MAX_SPECIES do
    for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
      seen[MonSources.resolvePersonalMember(speciesId, form)] = true
    end
  end
  local members = {}
  for memberId in pairs(seen) do
    members[#members + 1] = memberId
  end
  table.sort(members)
  return members
end

local function selectorMembers()
  local selectors = {}
  local referenced = {}
  local function add(selector, memberId, naix, palette)
    selectors[#selectors + 1] = { selector = selector, memberId = memberId, naix = naix, palette = palette }
    referenced[memberId] = true
  end
  for speciesId = 0, MonSources.MAX_SPECIES do
    local speciesKey = assert(MonSources.speciesKeys[speciesId], "walker icons name every catalog species")
    for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
      add(
        MonCache.iconSelector(speciesKey, form, false),
        MonSources.iconNaix(speciesId, false, form) - WALKER_ICON_NAIX_OFFSET,
        MonSources.iconNaix(speciesId, false, form),
        MonSources.iconPalette(speciesId, form, false)
      )
    end
    if speciesId >= 1 then
      add(
        MonCache.iconSelector(speciesKey, 0, true),
        MonSources.iconNaix(speciesId, true, 0) - WALKER_ICON_NAIX_OFFSET,
        MonSources.iconNaix(speciesId, true, 0),
        MonSources.iconPalette(speciesId, 0, true)
      )
    end
  end
  return selectors, referenced
end

function Pokewalker.families(version)
  local sources = sourceEntry(version)
  local assetDir = PokewalkerCache.assetDir()
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function overlayWords(name, address, count, pointer)
    local parameters = { cpu = sources.overlayCpu, overlayId = sources.overlayId, count = count }
    if pointer then
      parameters.pointerTableAddress = pointer.address
      parameters.pointerIndex = pointer.index
    else
      parameters.address = address
    end
    add({
      name = name,
      operation = "hgss.overlay_words",
      sources = {},
      parameters = parameters,
      outputs = {},
      size = "normal",
    })
  end
  local function member(archiveSymbol, memberId)
    return {
      kind = "narc_member",
      path = HgssArchives.resolve(archiveSymbol, version.id).path,
      memberId = memberId,
      lz10 = "auto",
    }
  end

  overlayWords(
    "pokewalker.course-words",
    sources.courseTableAddress,
    sources.courseRecordStride * sources.courseRecordCount / 2
  )
  overlayWords("pokewalker.route-pointers", sources.routeImageTableAddress, sources.routeImageCount * 2)
  for routeIndex = 0, sources.routeImageCount - 1 do
    add({
      name = "pokewalker.route-" .. routeIndex,
      operation = "nitro.g2d.column_frames",
      sources = {
        character = {
          kind = "overlay_span",
          cpu = sources.overlayCpu,
          overlayId = sources.overlayId,
          length = sources.routeImageBytes,
          pointerTableAddress = sources.routeImageTableAddress,
          pointerIndex = routeIndex,
        },
      },
      parameters = {
        width = sources.routeImageWidth,
        height = sources.routeImageHeight,
        shades = OPAQUE_SHADES,
      },
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/route-motif-" .. (routeIndex + 1) .. "-scene",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  for _, raster in ipairs(sources.lcdRasters) do
    local span = raster.width * raster.height / 4
    overlayWords("pokewalker.lcd-" .. raster.key, raster.address, span / 2)
  end
  for _, mask in ipairs(sources.lcdMasks) do
    if not mask.zeroColumns then
      overlayWords("pokewalker.lcd-mask-" .. mask.key, mask.address, 4)
    end
  end
  overlayWords("pokewalker.score-pointers", sources.scorePointerTableAddress, sources.scoreCount * 2)
  overlayWords("pokewalker.score-sizes", sources.scoreSizeTableAddress, math.ceil(sources.scoreCount / 2))
  for scoreId = 0, sources.scoreCount - 1 do
    overlayWords("pokewalker.score-body-" .. scoreId, nil, 128, {
      address = sources.scorePointerTableAddress,
      index = scoreId,
    })
  end
  add({
    name = "pokewalker.font-bytes",
    operation = "hgss.source_facts",
    sources = {},
    parameters = {
      facts = {
        {
          role = "walker-font",
          source = member(sources.walkerFontSymbol, sources.walkerFontMemberId),
          values = true,
        },
      },
      maxValueBytes = 65536,
      valueKind = "large-values",
    },
    outputs = {},
    size = "normal",
  })
  local personalPath = HgssArchives.resolve("personal", version.id).path
  local personalMembers = referencedPersonalMembers()
  -- Personal flip bits ride values facts over the personal archive:
  -- bounded chunks of ninety referenced members each (44 decompressed
  -- bytes apiece inside the standard value cap).
  for chunk = 0, math.ceil(#personalMembers / FLIP_CHUNK) - 1 do
    local facts = {}
    for position = chunk * FLIP_CHUNK + 1, math.min(#personalMembers, (chunk + 1) * FLIP_CHUNK) do
      local memberId = personalMembers[position]
      facts[#facts + 1] = {
        role = "flip-" .. memberId,
        source = { kind = "narc_member", path = personalPath, memberId = memberId, lz10 = "auto" },
        values = true,
      }
    end
    add({
      name = "pokewalker.flip-" .. chunk,
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = facts, maxValueBytes = 4096 },
      outputs = {},
      size = "normal",
    })
  end
  local messageIds = {}
  for courseId = 0, sources.courseRecordCount - 1 do
    messageIds[#messageIds + 1] = sources.courseNameMessageBase + courseId
    messageIds[#messageIds + 1] = sources.courseDescriptionMessageBase + courseId
  end
  add({
    name = "pokewalker.course-text",
    operation = "hgss.message_entries",
    sources = {
      archive = member("messages", sources.messageBank),
    },
    parameters = {
      messageIds = messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  local _, referenced = selectorMembers()
  local referencedSorted = {}
  for memberId in pairs(referenced) do
    referencedSorted[#referencedSorted + 1] = memberId
  end
  table.sort(referencedSorted)
  for _, memberId in ipairs(referencedSorted) do
    add({
      name = "pokewalker.icon-" .. memberId,
      operation = "nitro.g2d.column_frames",
      sources = { character = member(sources.walkerIconSymbol, memberId) },
      parameters = {
        width = sources.walkerIconWidth,
        height = sources.walkerIconHeight,
        frameBytes = sources.walkerIconFrameBytes,
        frameCount = sources.walkerIconFrames,
        shades = ICON_SHADES,
      },
      outputs = {
        frames = {
          kind = "id",
          directory = assetDir .. "/walker-icon-" .. memberId .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  add({
    name = "pokewalker.icon-fingerprint",
    operation = "hgss.mon_icon_visual",
    sources = { pokemonIcons = { kind = "rom_file", path = HgssArchives.resolve("pokemon_icons", version.id).path } },
    parameters = { pixels = true },
    outputs = {
      frames = { kind = "id", directory = assetDir .. "/icon-fingerprints/", suffix = ".g4im" },
    },
    size = "normal",
  })
  add({
    name = "pokewalker",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = PokewalkerCache.manifestPath() },
      provenance = { kind = "file", path = PokewalkerCache.provenancePath() },
      marker = { kind = "file", path = PokewalkerCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- LCD column layout: bytes per 8-pixel row band, two bytes per column
-- (high plane ahead of low plane, LSB top), projected to 0..3 indices.
local function decodeColumnIndices(bytes, offset, width, height)
  local out = {}
  for y = 0, height - 1 do
    local band = math.floor(y / 8) * width * 2
    local bit = 2 ^ (y % 8)
    for x = 0, width - 1 do
      local base = offset + band + x * 2
      local planeHigh = string.byte(bytes, base + 1)
      local planeLow = string.byte(bytes, base + 2)
      local color = (planeHigh % (bit * 2) >= bit and 2 or 0) + (planeLow % (bit * 2) >= bit and 1 or 0)
      out[#out + 1] = string.char(color)
    end
  end
  return table.concat(out)
end

local PITCH_COMPARE = {
  0xF4,
  0xE6,
  0xD9,
  0xCD,
  0xC2,
  0xB7,
  0xAC,
  0xA3,
  0x9A,
  0x91,
  0x89,
  0x81,
  0x7A,
  0x73,
  0x6C,
  0x66,
  0x61,
  0x5B,
  0x56,
  0x51,
  0x4D,
  0x48,
  0x44,
  0x40,
  0x3D,
  0x39,
  0x36,
  0x33,
  0x30,
  0x2D,
  0x2B,
  0x28,
  0x26,
  0x24,
  0x22,
  0x20,
  0x1E,
  0x1C,
  0x1A,
  0x19,
  0x17,
  0x16,
}
local WATCH_CLOCK_HZ = 32768
local DURATION_CLOCK_SCALE = 0x14000
local SEPARATOR_COMPARE = 0x140
local REST_DIVISOR = 2
local INITIAL_TEMPO_DIVISOR = 0x78
local PITCH_LEGATO = 0x80
local PITCH_MASK = 0x7F
local COMMAND_TEMPO = 0x7B
local COMMAND_REST = 0x7D
local COMMAND_REPEAT = 0x7E
local COMMAND_END = 0x7F

local function normalizeScore(body, label)
  local events = {}
  local divisor = INITIAL_TEMPO_DIVISOR
  local tempoWitnessed = false
  ---@type boolean|integer
  local repeatFrom = false
  local ended = false
  local retainedCompare = nil
  local previousLegato = false
  local atFirstRecord = true
  local function rawBudget(duration)
    return math.floor(DURATION_CLOCK_SCALE * duration / divisor)
  end
  local function narrowedBudget(duration)
    return rawBudget(duration) % 65536
  end
  local function requireTempo(record)
    assert(tempoWitnessed, label .. " sounds before any tempo command sets the divisor (record " .. record .. ")")
  end
  local function budgetedPeriods(duration, compare, legato)
    if legato then
      return math.floor(narrowedBudget(duration) / compare)
    end
    return math.floor(((rawBudget(duration) - SEPARATOR_COMPARE) % 65536) / compare)
  end
  for record = 0, (#body / 2) - 1 do
    local duration = string.byte(body, record * 2 + 1)
    local pitchByte = string.byte(body, record * 2 + 2)
    local masked = pitchByte % (PITCH_MASK + 1)
    local legato = pitchByte >= PITCH_LEGATO
    if masked == COMMAND_END then
      ended = true
      break
    elseif masked == COMMAND_TEMPO then
      assert(duration >= 1, label .. " tempo divisor is zero (record " .. record .. ")")
      divisor = duration
      tempoWitnessed = true
    elseif masked == COMMAND_REPEAT then
      assert(#events >= 1, label .. " repeats before any event sounds (record " .. record .. ")")
      repeatFrom = 1
      ended = true
      break
    elseif masked == COMMAND_REST then
      requireTempo(record)
      assert(duration >= 1, label .. " rest duration is zero (record " .. record .. ")")
      local periods = math.floor(narrowedBudget(duration) / REST_DIVISOR)
      assert(periods >= 1, label .. " rest duration underflows the clock budget (record " .. record .. ")")
      retainedCompare = 0
      events[#events + 1] = {
        durationNumerator = periods,
        durationDenominator = WATCH_CLOCK_HZ,
        periodTicks = 1,
        frequency = 0,
        legato = legato,
      }
    else
      requireTempo(record)
      local compare = PITCH_COMPARE[masked + 1]
      assert(compare ~= nil, label .. " pitch index has no timer compare (record " .. record .. ")")
      assert(duration >= 1, label .. " note duration is zero (record " .. record .. ")")
      local periods = budgetedPeriods(duration, compare, legato)
      assert(periods >= 1, label .. " note duration underflows the clock budget (record " .. record .. ")")
      if atFirstRecord or not previousLegato then
        retainedCompare = compare
      end
      events[#events + 1] = {
        durationNumerator = periods * (retainedCompare + 1),
        durationDenominator = WATCH_CLOCK_HZ,
        periodTicks = retainedCompare + 1,
        frequency = WATCH_CLOCK_HZ / (retainedCompare + 1),
        legato = legato,
      }
      if not legato then
        events[#events + 1] = {
          durationNumerator = SEPARATOR_COMPARE + 1,
          durationDenominator = WATCH_CLOCK_HZ,
          periodTicks = SEPARATOR_COMPARE + 1,
          frequency = 0,
          legato = false,
        }
      end
    end
    previousLegato = legato
    atFirstRecord = false
  end
  assert(ended, label .. " carries no terminal command")
  assert(#events >= 1, label .. " carries no sounding events")
  return { events = events, repeatFrom = repeatFrom }
end

local function buildCharmap(glyphs)
  local function isSingleCharacter(text)
    local sequences = 0
    for i = 1, #text do
      local byte = text:byte(i)
      if byte < 0x80 or byte >= 0xC0 then
        sequences = sequences + 1
      end
    end
    return sequences == 1
  end
  local textToCode = {}
  for code, text in pairs(charmap.glyphs) do
    if type(text) == "string" and isSingleCharacter(text) and glyphs[tostring(code)] ~= nil then
      assert(
        textToCode[text] == nil or textToCode[text] == code,
        "walker font charmap maps multiple codes to one character (code " .. code .. ")"
      )
      textToCode[text] = code
    end
  end
  return textToCode
end

local function labelText(text)
  local cleaned = (text:gsub("\r\n", "\n"):gsub("[\r\f]", "\n"))
  cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
  cleaned = cleaned:gsub("%s*\n%s*", " ")
  return cleaned
end

local GENDER_KEYS = { [0] = "male", [1] = "female", [2] = "genderless" }

---@param results table<string, unknown>
---@param romSha1 string
---@param versionId string
---@param fingerprints table<string, string[]> naix:palette -> frame pixel strings
---@return table<string, unknown>
function Pokewalker.buildPokewalkerFinalize(results, romSha1, versionId, fingerprints)
  local sources = sourceEntry({ id = versionId })
  local function result(name)
    return assert(results[name], "pokewalker finalize needs adopted result for " .. name)
  end
  local function factBytes(leafName, role)
    for _, fact in ipairs(result(leafName).facts or {}) do
      if fact.role == role then
        local values = assert(fact.values, "pokewalker fact " .. role .. " carries its bytes")
        local parts = {}
        for index, byte in ipairs(values) do
          parts[index] = string.char(byte)
        end
        return table.concat(parts)
      end
    end
    error("pokewalker fact " .. role .. " is missing from " .. leafName)
  end

  local courseBytes = wordsBytes(result("pokewalker.course-words").words)
  local function readU16(bytes, offset)
    local low, high = string.byte(bytes, offset + 1, offset + 2)
    return low + high * 256
  end
  local function readU32(bytes, offset)
    local b1, b2, b3, b4 = string.byte(bytes, offset + 1, offset + 4)
    return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
  end
  local rows = {}
  for index = 0, sources.courseRecordCount - 1 do
    local record = index * sources.courseRecordStride
    local encounters = {}
    for encounterIndex = 0, 5 do
      local row = record + 8 + 20 * encounterIndex
      local moves = {}
      for moveIndex = 0, 3 do
        moves[moveIndex + 1] = readU16(courseBytes, row + 8 + 2 * moveIndex)
      end
      encounters[encounterIndex + 1] = {
        speciesId = readU16(courseBytes, row),
        level = readU16(courseBytes, row + 2),
        heldItemId = readU16(courseBytes, row + 4),
        form = string.byte(courseBytes, row + 7),
        genderByte = string.byte(courseBytes, row + 8),
        moveIds = moves,
        minimumSteps = readU16(courseBytes, row + 16),
        chance = readU16(courseBytes, row + 18),
      }
    end
    local items = {}
    for itemIndex = 0, 9 do
      local row = record + 128 + 6 * itemIndex
      items[itemIndex + 1] = {
        itemId = readU16(courseBytes, row),
        minimumSteps = readU16(courseBytes, row + 2),
        chance = readU16(courseBytes, row + 4),
      }
    end
    rows[index + 1] = {
      wattsRequired = readU32(courseBytes, record),
      routeImageId = readU32(courseBytes, record + 4),
      encounters = encounters,
      items = items,
      advantageTypeIds = {
        string.byte(courseBytes, record + 189),
        string.byte(courseBytes, record + 190),
        string.byte(courseBytes, record + 191),
      },
    }
  end

  local flipByMember = {}
  local personalMembers = referencedPersonalMembers()
  for chunk = 0, math.ceil(#personalMembers / FLIP_CHUNK) - 1 do
    for position = chunk * FLIP_CHUNK + 1, math.min(#personalMembers, (chunk + 1) * FLIP_CHUNK) do
      local memberId = personalMembers[position]
      local personal = factBytes("pokewalker.flip-" .. chunk, "flip-" .. memberId)
      assert(#personal == 44, "personal member " .. memberId .. " carries its 44-byte record")
      flipByMember[memberId] = string.byte(personal, 26) >= 0x80
    end
  end
  local function personalFlip(speciesId, form)
    local memberId = MonSources.resolvePersonalMember(speciesId, form)
    local flip = flipByMember[memberId]
    assert(flip ~= nil, "personal flip is missing for species " .. speciesId .. " form " .. form)
    return flip
  end

  local tokensByMessageId = {}
  for _, entry in ipairs(result("pokewalker.course-text").entries or {}) do
    tokensByMessageId[entry.id] = martTokenize(entry.tokens)
  end

  local courses = {}
  local previousWatts = -1
  for courseId = 0, sources.courseRecordCount - 1 do
    local row = rows[courseId + 1]
    assert(
      row.routeImageId >= 1 and row.routeImageId <= sources.routeImageCount,
      "course route image index is out of range (course " .. courseId .. ")"
    )
    local nameTokens = tokensByMessageId[sources.courseNameMessageBase + courseId]
    local descriptionTokens = tokensByMessageId[sources.courseDescriptionMessageBase + courseId]
    assert(nameTokens ~= nil and descriptionTokens ~= nil, "course text resolves")
    local name = labelText(FieldMessageText.tokensToText(nameTokens))
    local description = labelText(FieldMessageText.tokensToText(descriptionTokens))
    assert(name ~= "" and description ~= "", "course text is empty (course " .. courseId .. ")")
    if courseId < 20 then
      assert(row.wattsRequired >= previousWatts, "ordinary course thresholds decrease (course " .. courseId .. ")")
      previousWatts = row.wattsRequired
    end
    local sceneFrame =
      assert(result("pokewalker.route-" .. (row.routeImageId - 1)).frames[1], "route motif stages its frame")
    local encounters = {}
    for encounterIndex, raw in ipairs(row.encounters) do
      local where = "course " .. courseId .. " encounter " .. encounterIndex
      local speciesKey = MonSources.speciesKeys[raw.speciesId]
      assert(
        raw.speciesId >= 1 and speciesKey ~= nil and speciesKey ~= "NONE",
        where .. " species is not in the catalog"
      )
      assert(raw.level >= 1 and raw.level <= 100, where .. " level is out of range")
      local formValid = false
      for _, runtimeForm in ipairs(MonSources.runtimeForms(raw.speciesId)) do
        if runtimeForm == raw.form then
          formValid = true
        end
      end
      assert(formValid, where .. " form does not exist for its species")
      local gender = GENDER_KEYS[raw.genderByte]
      assert(gender ~= nil, where .. " gender byte has no meaning")
      local heldItem = false
      if raw.heldItemId ~= 0 then
        heldItem = ItemSources.itemKeys[raw.heldItemId]
        assert(heldItem ~= nil and heldItem ~= "NONE", where .. " held item is not in the catalog")
      end
      local moves = {}
      for moveIndex, moveId in ipairs(raw.moveIds) do
        if moveId == 0 then
          moves[moveIndex] = false
        else
          local moveKey = MonSources.moveKeys[moveId]
          assert(moveKey ~= nil and moveKey ~= "NONE", where .. " move is not in the catalog")
          moves[moveIndex] = moveKey
        end
      end
      assert(raw.chance <= 100, where .. " chance is out of range")
      encounters[encounterIndex] = {
        species = speciesKey,
        level = raw.level,
        form = raw.form,
        gender = gender,
        heldItem = heldItem,
        moves = moves,
        minimumSteps = raw.minimumSteps,
        chance = raw.chance,
        fixedFacing = personalFlip(raw.speciesId, raw.form),
      }
    end
    local items = {}
    for itemIndex, raw in ipairs(row.items) do
      local where = "course " .. courseId .. " item " .. itemIndex
      local itemKey = ItemSources.itemKeys[raw.itemId]
      assert(raw.itemId >= 1 and itemKey ~= nil and itemKey ~= "NONE", where .. " item is not in the catalog")
      assert(raw.chance <= 100, where .. " chance is out of range")
      items[itemIndex] = { item = itemKey, minimumSteps = raw.minimumSteps, chance = raw.chance }
    end
    local advantageTypes = {}
    for typeIndex, typeId in ipairs(row.advantageTypeIds) do
      local typeKey = MonSources.typeKeys[typeId]
      assert(typeKey ~= nil, "course advantage type is not in the catalog")
      advantageTypes[typeIndex] = typeKey
    end
    courses[courseId] = {
      id = courseId,
      name = name,
      description = description,
      requiredWatts = row.wattsRequired,
      scene = sceneFrame.path,
      encounters = encounters,
      items = items,
      advantageTypes = advantageTypes,
    }
  end

  local selectors = selectorMembers()
  local walkerIcons = {}
  local seenSelectors = {}
  for _, resolved in ipairs(selectors) do
    local selector, memberId = resolved.selector, resolved.memberId
    assert(not seenSelectors[selector], "walker icon selector repeats: " .. selector)
    seenSelectors[selector] = true
    assert(
      memberId >= 0 and memberId < sources.walkerIconMemberCount,
      "walker icon selector resolves outside the archive (" .. selector .. ")"
    )
    local iconResult = result("pokewalker.icon-" .. memberId)
    local frames = {}
    for frameIndex, frame in ipairs(iconResult.frames) do
      frames[frameIndex] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        durationTicks = sources.walkerIconFrameTicks,
      }
    end
    local fingerprintKey = resolved.naix .. ":" .. resolved.palette
    local fingerprintPixels = assert(fingerprints[fingerprintKey], "ordinary icon fingerprint exists for " .. selector)
    walkerIcons[#walkerIcons + 1] = {
      selector = selector,
      iconFingerprint = MonCache.iconAppearanceHash(fingerprintPixels),
      frames = frames,
    }
  end
  table.sort(walkerIcons, function(left, right)
    return left.selector < right.selector
  end)

  local rasters = {}
  for _, raster in ipairs(sources.lcdRasters) do
    local bytes = wordsBytes(result("pokewalker.lcd-" .. raster.key).words)
    rasters[raster.key] = {
      width = raster.width,
      height = raster.height,
      pixels = decodeColumnIndices(bytes, 0, raster.width, raster.height),
    }
  end
  local masks = {}
  for _, mask in ipairs(sources.lcdMasks) do
    if mask.zeroColumns then
      masks[mask.key] = string.rep(string.char(0), 8)
    else
      masks[mask.key] = wordsBytes(result("pokewalker.lcd-mask-" .. mask.key).words)
    end
  end
  local fontBytes = factBytes("pokewalker.font-bytes", "walker-font")
  local font, fontErr = FieldFontDecoder.decodeMember(fontBytes, { label = "walker-font-glyphs" })
  assert(font ~= nil, "walker font member does not decode: " .. tostring(fontErr and fontErr.message or fontErr))
  local glyphs = {}
  for code = 1, font.numGlyphs do
    local glyphIndex = font.glyphIndexForCode(code)
    local glyph = font.glyphPixels(glyphIndex)
    local flat = {}
    for y = 1, glyph.height do
      local row = glyph.values[y]
      for x = 1, glyph.width do
        flat[#flat + 1] = string.char(row[x])
      end
    end
    glyphs[tostring(code)] = {
      width = glyph.width,
      height = glyph.height,
      advance = font.glyphWidth(glyphIndex),
      pixels = table.concat(flat),
    }
  end
  local glyphCount = 0
  for _ in pairs(glyphs) do
    glyphCount = glyphCount + 1
  end
  local scores = {}
  local checksums = {}
  local sizeBytes = wordsBytes(result("pokewalker.score-sizes").words)
  for scoreId = 0, sources.scoreCount - 1 do
    local label = "walker score " .. scoreId
    local size = string.byte(sizeBytes, scoreId + 1)
    assert(size ~= nil and size >= 2 and size % 2 == 0, label .. " size is not an even note-record length")
    local body = wordsBytes(result("pokewalker.score-body-" .. scoreId).words):sub(1, size)
    local checksum = 0
    for i = 1, #body do
      checksum = (checksum + string.byte(body, i)) % 256
    end
    checksums[scoreId + 1] = checksum
    local terminal = string.byte(body, #body) % (PITCH_MASK + 1)
    assert(terminal >= COMMAND_REPEAT, label .. " terminal command is neither repeat nor end")
    scores[scoreId] = normalizeScore(body, label)
  end

  local manifest = {
    schema = PokewalkerCache.SCHEMA,
    courses = courses,
    walkerIcons = walkerIcons,
    lcd = {
      rasters = rasters,
      masks = masks,
      font = {
        glyphs = glyphs,
        charmap = buildCharmap(glyphs),
        letterSpacing = 0,
        lineHeight = font.tileRows * 8,
      },
    },
    scores = scores,
  }
  local ok, validation = pcall(PokewalkerCache.assertManifest, manifest)
  assert(ok, "compiled walker manifest is invalid: " .. tostring(validation))

  local dependencies = {
    {
      name = "assetContract",
      sha1 = PokewalkerCache.FORMAT .. ":" .. PokewalkerCache.SCHEMA,
    },
    { name = "pokewalkerSources", sha1 = Hashing.hashLua(sources) },
    {
      name = "overlay:" .. sources.overlayId,
      role = "walker-course-table",
      sha1 = Hashing.sha1hex(courseBytes),
    },
  }
  local provenance = {
    cacheFormat = PokewalkerCache.FORMAT,
    schema = PokewalkerCache.SCHEMA,
    versionRomSha1 = romSha1,
    versionId = versionId,
    overlay = { cpu = sources.overlayCpu, overlayId = sources.overlayId },
    courseTableAddress = sources.courseTableAddress,
    routeImageTableAddress = sources.routeImageTableAddress,
    walkerIconArchive = sources.walkerIconSymbol,
    walkerIconBaseline = "ordinary-icon-raster-v1",
    walkerIconMemberCount = sources.walkerIconMemberCount,
    walkerIconFrameTicks = sources.walkerIconFrameTicks,
    messageBank = sources.messageBank,
    lcd = {
      rasterCount = #sources.lcdRasters,
      glyphCount = glyphCount,
      scoreChecksums = checksums,
    },
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = PokewalkerCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = (function()
      local paths = PokewalkerCache.referencedPaths(manifest)
      table.sort(paths)
      return paths
    end)(),
  }
end

-- Distinct ordinary-icon fingerprint combos the catalog stamps, in
-- canonical order, for the plan prerequisite refs.
function Pokewalker.fingerprintSelections()
  local selectors = selectorMembers()
  local seen = {}
  local combos = {}
  for _, resolved in ipairs(selectors) do
    local key = resolved.naix .. ":" .. resolved.palette
    if not seen[key] then
      seen[key] = true
      combos[#combos + 1] = { naix = resolved.naix, palette = resolved.palette }
    end
  end
  table.sort(combos, function(left, right)
    if left.naix ~= right.naix then
      return left.naix < right.naix
    end
    return left.palette < right.palette
  end)
  return combos
end

function Pokewalker.referencedIconMembers()
  local _, referenced = selectorMembers()
  local members = {}
  for memberId in pairs(referenced) do
    members[#members + 1] = memberId
  end
  table.sort(members)
  return members
end

return Pokewalker
