-- Synthetic source-shaped archives for the pokedex producer acceptance:
-- the byte-backed mon fixture tree plus the seven dex data archives at
-- retail member counts (builders adapted from the catalog compiler
-- oracle tests), the 123-member application graphics archive with
-- kinds at the ids PokedexSources references, the footprints archive,
-- and the font archive, so the native leaves and the Pokedex oracle
-- compilers run over identical bytes.

local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local PokedexSources = require("romdump.src.config.PokedexSources")

local PokedexSourceFixture = {}

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function s16(value)
  return u16(value % 65536)
end

local function u16List(values)
  local parts = {}
  for _, value in ipairs(values) do
    parts[#parts + 1] = u16(value)
  end
  return table.concat(parts)
end

local function u32List(values)
  local parts = {}
  for _, value in ipairs(values) do
    parts[#parts + 1] = u32(value)
  end
  return table.concat(parts)
end

local function container(magic, blockMagic, payload)
  local block = blockMagic:reverse() .. u32(8 + #payload) .. payload
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #block) .. u16(0x10) .. u16(1) .. block
end

local function charMember(tileCount, seed)
  local tiles = {}
  for tile = 0, tileCount - 1 do
    local base = (tile * 7 + seed) % 250 + 1
    local bytes = {}
    for index = 0, 31 do
      bytes[#bytes + 1] = string.char((base + index * 3) % 256)
    end
    tiles[#tiles + 1] = table.concat(bytes)
  end
  local tileBytes = table.concat(tiles)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0)
    .. u32(#tileBytes) .. u32(0x18) .. tileBytes
  return container("RGCN", "CHAR", payload)
end

local function countFontMember()
  -- Count digits carry only nibble classes 0/1/2.
  local pool = { 0x00, 0x11, 0x22, 0x21, 0x12, 0x01, 0x02, 0x10, 0x20 }
  local tiles = {}
  for tile = 0, 15 do
    local bytes = {}
    for index = 0, 31 do
      bytes[#bytes + 1] = string.char(pool[((tile * 31 + index * 7) % #pool) + 1])
    end
    tiles[#tiles + 1] = table.concat(bytes)
  end
  local tileBytes = table.concat(tiles)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0)
    .. u32(#tileBytes) .. u32(0x18) .. tileBytes
  return container("RGCN", "CHAR", payload)
end

local function paletteMember(colorCount, seed)
  local colors = {}
  for color = 0, colorCount - 1 do
    colors[#colors + 1] = u16((((color + 1) * (131 + seed) * 7) % 0x7FFF) + 1)
  end
  local paletteBytes = table.concat(colors)
  local ttlp = "TTLP" .. u32(0x18 + #paletteBytes) .. u32(3) .. u32(0)
    .. u32(#paletteBytes) .. u32(0x10) .. paletteBytes
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #ttlp) .. u16(0x10) .. u16(1) .. ttlp
end

local function screenMember(width, height, seed)
  local entries = {}
  for index = 0, (width / 8) * (height / 8) - 1 do
    local tile = (index * 3 + seed) % 4
    local palette = (index + seed) % 4
    local flips = index % 11 == 0 and 0x0400 or 0
    if index % 13 == 0 then
      flips = flips + 0x0800
    end
    entries[#entries + 1] = u16(tile + flips + palette * 4096)
  end
  local entryBytes = table.concat(entries)
  local payload = u16(width) .. u16(height) .. u32(0) .. u32(#entryBytes) .. entryBytes
  return container("RCSN", "SCRN", payload)
end

local function lz10encode(plain)
  local out = {
    string.char(0x10, #plain % 256, math.floor(#plain / 256) % 256, math.floor(#plain / 65536) % 256),
  }
  local index = 1
  while index <= #plain do
    out[#out + 1] = string.char(0)
    out[#out + 1] = plain:sub(index, index + 7)
    index = index + 8
  end
  return table.concat(out)
end

local function narc(members)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

-- Config-derived graphics inventory: kinds at the member ids
-- PokedexSources references. Cover chars (objPalettes keys) carry 64
-- tiles; other chars carry 4, so the oracle cover rule (greatest char
-- below the cell member covering its max tile) lands on the same
-- covers the recipe derives from objPalettes keys.
local function graphicsInventory()
  local chars, palettes, screens, cells, anims = {}, {}, {}, {}, {}
  local cellOnlyScreens = {}
  local function markScreen(memberId, cellOnly)
    if memberId == nil then
      return
    end
    screens[memberId] = true
    if cellOnly then
      cellOnlyScreens[memberId] = true
    end
  end
  local function markCells(list)
    for _, cell in ipairs(list or {}) do
      markScreen(cell.screen, true)
    end
  end
  for _, role in ipairs(PokedexSources.requiredPages) do
    for _, entry in ipairs(PokedexSources.pageLayers[role]) do
      if entry.char ~= nil then chars[entry.char] = true end
      if entry.charSummary ~= nil then chars[entry.charSummary] = true end
      if entry.palette ~= nil then palettes[entry.palette] = true end
      if entry.paletteSummary ~= nil then palettes[entry.paletteSummary] = true end
      markScreen(entry.screen, false)
      markScreen(entry.screenJapanese, false)
      markScreen(entry.screenEmpty, false)
      markScreen(entry.screenSummary, false)
      markScreen(entry.screenNational, false)
      markScreen(entry.screenPatch, true)
      markCells(entry.cells)
      markCells(entry.unknownCells)
    end
    for _, flash in ipairs(PokedexSources.pageFlashes[role] or {}) do
      chars[flash.char] = true
      palettes[flash.palette] = true
      markScreen(flash.screen, false)
      markCells(flash.cells)
    end
    for _, pair in ipairs(PokedexSources.pageObjs[role]) do
      cells[pair.cells] = true
      anims[pair.anims] = true
    end
  end
  for _, subjects in pairs(PokedexSources.nativeSpriteSubjects) do
    for _, choices in pairs(subjects) do
      for _, entry in pairs(choices) do
        if entry.cells ~= nil then cells[entry.cells] = true end
        if entry.anims ~= nil then anims[entry.anims] = true end
      end
    end
  end
  for key, palette in pairs(PokedexSources.objPalettes) do
    chars[key] = true
    palettes[palette] = true
  end
  for _, art in pairs(PokedexSources.typeIconArt) do
    chars[art.char] = true
  end
  for _, art in pairs(PokedexSources.trainerArt) do
    chars[art.char] = true
    chars[art.standingChar] = true
    palettes[art.palette] = true
    cells[art.standingCells] = true
  end
  palettes[PokedexSources.subjectGeometry.type.palette] = true
  cells[PokedexSources.subjectGeometry.type.cells] = true
  anims[PokedexSources.subjectGeometry.type.anims] = true
  cells[PokedexSources.subjectGeometry.trainer.cells] = true
  anims[PokedexSources.subjectGeometry.trainer.anims] = true
  anims[PokedexSources.subjectGeometry.standingAnims] = true
  chars[PokedexSources.numberAtlas.char] = true
  palettes[PokedexSources.numberAtlas.palette] = true
  chars[PokedexSources.countAtlas.char] = nil -- font archive member, not graphics
  palettes[PokedexSources.countAtlas.palette] = true
  chars[PokedexSources.countBacking.char] = true
  palettes[PokedexSources.countBacking.palette] = true
  chars[PokedexSources.dexModeLabel.johto.char] = true
  chars[PokedexSources.dexModeLabel.national.char] = true
  chars[PokedexSources.dexModeLabel.locked.char] = true
  palettes[PokedexSources.dexModeLabel.johto.palette] = true
  palettes[PokedexSources.dexModeLabel.national.palette] = true
  palettes[PokedexSources.dexModeLabel.locked.palette] = true
  markScreen(PokedexSources.dexModeLabel.johto.screen, false)
  markScreen(PokedexSources.dexModeLabel.national.screen, false)
  markScreen(PokedexSources.dexModeLabel.locked.screen, false)
  for _, window in pairs(PokedexSources.windows) do
    palettes[window.ink.member] = true
  end
  -- Kinds must be disjoint at every referenced id.
  local kindOf = {}
  local function claim(set, kind)
    for memberId in pairs(set) do
      assert(kindOf[memberId] == nil or kindOf[memberId] == kind,
        "pokedex fixture member " .. memberId .. " claimed as both " .. tostring(kindOf[memberId]) .. " and " .. kind)
      kindOf[memberId] = kind
    end
  end
  claim(chars, "character")
  claim(palettes, "palette")
  claim(screens, "screen")
  claim(cells, "cell")
  claim(anims, "animation")
  return kindOf, cellOnlyScreens
end

local function maxSequenceFor(memberId)
  local maximum = 2
  local geometry = PokedexSources.subjectGeometry
  if memberId == geometry.type.anims or memberId == geometry.trainer.anims
    or memberId == geometry.standingAnims then
    return 1
  end
  for _, role in ipairs(PokedexSources.requiredPages) do
    local spec = (PokedexSources.spriteBanks[role] or {})[memberId]
    if type(spec) == "table" then
      for key in pairs(spec) do
        if type(key) == "number" then
          maximum = math.max(maximum, key)
        end
      end
    end
  end
  for _, subjects in pairs(PokedexSources.nativeSpriteSubjects) do
    for _, choices in pairs(subjects) do
      for _, entry in pairs(choices) do
        if entry.anims == memberId and type(entry.seq) == "number" then
          maximum = math.max(maximum, entry.seq)
        end
      end
    end
  end
  return maximum
end

local function cellObjsFor(memberId)
  local geometry = PokedexSources.subjectGeometry
  local small = memberId == geometry.type.cells or memberId == geometry.trainer.cells
  for _, art in pairs(PokedexSources.trainerArt) do
    if memberId == art.standingCells then
      small = true
    end
  end
  if small then
    return {
      { { x = 0, y = 0, tile = 0, pal = 0, size = 0 }, { x = 8, y = 0, tile = 1, pal = 1, size = 0 } },
      { { x = 2, y = 3, tile = 2, pal = 0, size = 0 } },
      { { x = 0, y = 0, tile = 3, pal = 2, size = 0 } },
    }
  end
  return {
    { { x = 0, y = 0, tile = 0, pal = 0, size = 1 }, { x = 8, y = 8, tile = 2, pal = 1, size = 0 } },
    { { x = 2, y = 3, tile = 1, pal = 2, size = 1 } },
    { { x = 4, y = 4, tile = 3, pal = 0, size = 0 }, { x = 0, y = 8, tile = 0, pal = 3, size = 0 } },
  }
end

local function animBankFor(memberId)
  local count = maxSequenceFor(memberId)
  local anims = {}
  for sequence = 1, count do
    local frames
    if sequence % 7 == 0 then
      frames = {
        { cell = 0, duration = 3 + sequence % 5, rot = 64, scaleW = 2048, scaleH = 4096, tx = sequence % 9 - 4, ty = 2 },
        { cell = 1, duration = 4, rot = 0, scaleW = 4096, scaleH = 4096, tx = 1, ty = -2 },
      }
      anims[#anims + 1] = { animType = 1, frames = frames, playMode = sequence % 5 == 0 and 2 or 1 }
    else
      frames = {
        { cell = sequence % 3, duration = 3 + sequence % 5 },
        { cell = (sequence + 1) % 3, duration = 4 },
      }
      anims[#anims + 1] = { frames = frames, playMode = sequence % 5 == 0 and 2 or 1 }
    end
  end
  return G2dBankFixture.animBank(anims)
end

local function graphicsArchive()
  local kindOf, cellOnlyScreens = graphicsInventory()
  local members = {}
  for memberId = 0, PokedexSources.archives.graphics.memberCount - 1 do
    local kind = kindOf[memberId] or "palette"
    local bytes
    if kind == "character" then
      local tileCount = PokedexSources.objPalettes[memberId] ~= nil and 64 or 4
      if memberId == PokedexSources.countBacking.char
        or memberId == PokedexSources.numberAtlas.char then
        tileCount = 32
      end
      bytes = charMember(tileCount, memberId + 1)
    elseif kind == "cell" then
      bytes = G2dBankFixture.cellBank(cellObjsFor(memberId))
    elseif kind == "animation" then
      bytes = animBankFor(memberId)
    elseif kind == "screen" then
      if cellOnlyScreens[memberId] and kindOf[memberId] == "screen" then
        -- Referenced only as a cell patch: keep the smaller patch size
        -- unless a page also binds it as a full layer screen (then it
        -- is not cell-only in the inventory walk).
        bytes = screenMember(128, 32, memberId + 1)
      else
        bytes = screenMember(256, 192, memberId + 1)
      end
    else
      bytes = paletteMember(256, memberId + 1)
    end
    members[memberId + 1] = bytes
  end
  -- Members referenced both as cells and as full screens keep the full
  -- size: rebuild any such screen at 256x192.
  for memberId in pairs(kindOf) do
    if kindOf[memberId] == "screen" and cellOnlyScreens[memberId] then
      local usedFull = false
      for _, role in ipairs(PokedexSources.requiredPages) do
        for _, entry in ipairs(PokedexSources.pageLayers[role]) do
          if entry.screen == memberId or entry.screenJapanese == memberId
            or entry.screenEmpty == memberId or entry.screenSummary == memberId
            or entry.screenNational == memberId then
            usedFull = true
          end
        end
      end
      if usedFull then
        members[memberId + 1] = screenMember(256, 192, memberId + 1)
      end
    end
  end
  for memberId = 0, #members - 1 do
    if memberId % 3 == 0 then
      members[memberId + 1] = lz10encode(members[memberId + 1])
    end
  end
  return narc(members)
end

local function footprintsArchive()
  local members = {}
  for memberId = 0, PokedexSources.archives.footprints.memberCount - 1 do
    if memberId == 0 then
      members[memberId + 1] = paletteMember(16, 99)
    elseif memberId >= 4 then
      local wrapped = charMember(8, memberId + 1)
      members[memberId + 1] = memberId % 2 == 0 and lz10encode(wrapped) or wrapped
    else
      members[memberId + 1] = paletteMember(16, memberId + 1)
    end
  end
  return narc(members)
end

local function fontArchive()
  local members = {}
  for memberId = 0, PokedexSources.archives.font.memberCount - 1 do
    if memberId == PokedexSources.countAtlas.char then
      members[memberId + 1] = lz10encode(countFontMember())
    else
      members[memberId + 1] = paletteMember(16, memberId + 1)
    end
  end
  return narc(members)
end

local function allSpeciesIds()
  local ids = {}
  for id = 1, 493 do
    ids[#ids + 1] = id
  end
  return ids
end

local function measurementValues(profile)
  local heights, weights = {}, {}
  for id = 1, 493 do
    heights[id] = 1000 + id
    weights[id] = 1000 + id * 10
  end
  if profile == "base" then
    heights[1], weights[1] = 41, 320
    heights[487], weights[487] = 45, 7500
  else
    heights[1], weights[1] = 42, 330
    heights[487], weights[487] = 69, 6500
  end
  heights[25], weights[25] = 4, 60
  return heights, weights
end

local function sortedByValue(ids, values, descending)
  local ordered = {}
  for _, id in ipairs(ids) do
    ordered[#ordered + 1] = id
  end
  table.sort(ordered, function(a, b)
    if values[a] ~= values[b] then
      if descending then
        return values[a] > values[b]
      end
      return values[a] < values[b]
    end
    return a < b
  end)
  return ordered
end

local function measuresArchive(profile)
  local heightsBySpecies, weightsBySpecies = measurementValues(profile)
  local heights, weights = { 0 }, { 0 }
  for id = 1, 493 do
    heights[id + 1] = heightsBySpecies[id]
    weights[id + 1] = weightsBySpecies[id]
  end
  local members = {}
  members[1] = u32List(heights)
  members[2] = u32List(weights)
  local shapes = {}
  for _ = 1, 494 do
    shapes[#shapes + 1] = string.char(0)
  end
  members[3] = table.concat(shapes)
  for member = 4, 11 do
    local scales = {}
    for _ = 1, 494 do
      scales[#scales + 1] = s16(0)
    end
    members[member] = table.concat(scales)
  end
  local national = allSpeciesIds()
  national[1], national[2] = national[2], national[1]
  members[12] = u16List(national)
  local johto = {}
  for id = 1, 256 do
    johto[#johto + 1] = id
  end
  members[13] = u16List(johto)
  local alphabetical = allSpeciesIds()
  table.sort(alphabetical, function(a, b)
    return require("romdump.src.config.MonSources").speciesKeys[a]
      < require("romdump.src.config.MonSources").speciesKeys[b]
  end)
  members[14] = u16List(alphabetical)
  members[15] = u16List(sortedByValue(allSpeciesIds(), weightsBySpecies, true))
  members[16] = u16List(sortedByValue(allSpeciesIds(), weightsBySpecies, false))
  members[17] = u16List(sortedByValue(allSpeciesIds(), heightsBySpecies, true))
  members[18] = u16List(sortedByValue(allSpeciesIds(), heightsBySpecies, false))
  for letter = 1, 26 do
    members[18 + letter] = ""
  end
  members[18 + 2] = u16List({ 1, 25 })
  for member = 45, 62 do
    members[member] = ""
  end
  for member = 62, 79 do
    members[member] = ""
  end
  members[66] = u16List({ 1 })
  members[73] = u16List({ 1 })
  members[74] = u16List({ 1 })
  members[75] = u16List({ 1, 25 })
  members[80] = u16List(allSpeciesIds())
  for member = 81, 93 do
    members[member] = ""
  end
  for member = 94, 102 do
    members[member] = ""
  end
  local ordered = {}
  for member = 1, 102 do
    ordered[member] = members[member]
  end
  return narc(ordered)
end

local function sliderArchive()
  local rows = {}
  for step = 1, 152 do
    rows[#rows + 1] = u16(step) .. u16(step * 10)
  end
  local anchors = {
    [1] = { 0, 0 },
    [2] = { 1, 2 },
    [11] = { 3, 20 },
    [41] = { 10, 125 },
    [81] = { 20, 325 },
    [101] = { 30, 425 },
    [121] = { 40, 1000 },
    [141] = { 50, 3000 },
    [152] = { 100, 9000 },
  }
  for row, values in pairs(anchors) do
    rows[row] = u16(values[1]) .. u16(values[2])
  end
  rows[153] = u16(999) .. u16(9999)
  local masks = {}
  for _ = 1, 494 do
    masks[#masks + 1] = string.char(0)
  end
  for id, bits in pairs({ [1] = 0x02, [25] = 0x04, [151] = 0x01, [2] = 0x08 }) do
    masks[id + 1] = string.char(bits)
  end
  return narc({ table.concat(rows), table.concat(masks) })
end

local function habitatArchive()
  local members = {}
  local dungeons = {}
  for index = 0, 25 do
    dungeons[#dungeons + 1] = string.char(index, index + 1, 0, 0)
  end
  members[1] = table.concat(dungeons)
  local outdoor = {}
  for index = 0, 69 do
    outdoor[#outdoor + 1] = string.char(index, index, 2, 2) .. string.rep("\0", 32)
  end
  members[2] = table.concat(outdoor)
  local function row(values)
    local parts = {}
    for _, area in ipairs(values) do
      parts[#parts + 1] = u32(area)
    end
    parts[#parts + 1] = u32(0)
    return table.concat(parts)
  end
  local bases = PokedexSources.habitatBases
  for group = 0, 7 do
    for slot = 0, 494 do
      local values = {}
      if slot == 1 and group == 0 then
        values = { 3, 5 }
      elseif slot == 1 and group == 3 then
        values = { 5 }
      elseif slot == 0 and group == 3 then
        values = { 7 }
      elseif slot >= 1 and slot <= 493 then
        if group == 0 or group == 1 or group == 2 or group == 6 then
          values = { (slot % 26) + 1 }
        else
          values = { (slot % 70) + 1 }
        end
      end
      members[bases[group + 1] + slot + 1] = row(values)
    end
  end
  local ordered = {}
  for member = 1, 3962 do
    ordered[member] = members[member]
  end
  return narc(ordered)
end

local function johtoInverseArchive()
  local entries = { 0 }
  for id = 1, 493 do
    entries[id + 1] = 0
  end
  for position = 1, 256 do
    entries[position + 1] = position
  end
  return narc({ u16List(entries) })
end

local function portraitYArchive()
  -- The synthetic mon catalog carries gender ratio 0 for every species
  -- (zeroed personal records), so female slots stay empty and male
  -- back/front slots are initialized.
  local members = {}
  for slot = 0, 1975 do
    local speciesId = math.floor(slot / 4)
    local remainder = slot % 4
    if speciesId >= 1 and speciesId <= 493 and (remainder == 1 or remainder == 3) then
      members[slot + 1] = string.char((slot % 250) + 1)
    else
      members[slot + 1] = ""
    end
  end
  return narc(members)
end

local function portraitYAltArchive()
  local members = {}
  for slot = 1, PokedexSources.archives.portraitYAlt.memberCount do
    members[slot] = string.char((slot % 250) + 1)
  end
  return narc(members)
end

local function treeNode(tree, path)
  local node = tree
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  for index = 1, #segments - 1 do
    local child
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segments[index] then
        child = candidate
        break
      end
    end
    if child == nil then
      child = { name = segments[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = child
    end
    node = child
  end
  return node, segments[#segments]
end

local function putFile(tree, path, content)
  local node, name = treeNode(tree, path)
  for _, file in ipairs(node.files) do
    if file.name == name then
      file.content = content
      return
    end
  end
  node.files[#node.files + 1] = { name = name, content = content }
end

function PokedexSourceFixture.build()
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local tree = MonJobFixture.tests.syntheticCatalogTree()
  local archives = PokedexSources.archives
  putFile(tree, archives.measuresBase.path, measuresArchive("base"))
  putFile(tree, archives.measuresOrigin.path, measuresArchive("origin"))
  putFile(tree, archives.slider.path, sliderArchive())
  putFile(tree, archives.habitat.path, habitatArchive())
  putFile(tree, archives.johtoInverse.path, johtoInverseArchive())
  putFile(tree, archives.portraitY.path, portraitYArchive())
  putFile(tree, archives.portraitYAlt.path, portraitYAltArchive())
  putFile(tree, archives.graphics.path, graphicsArchive())
  putFile(tree, archives.footprints.path, footprintsArchive())
  putFile(tree, archives.font.path, fontArchive())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

return PokedexSourceFixture
